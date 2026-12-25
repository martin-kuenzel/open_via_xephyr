#!/usr/bin/env bats
# Real Xephyr inside Xvfb, with a fake ssh, plus end-to-end runs against a
# private sshd. REQUIRE_X11=1 turns a missing X server into a failure.
# shellcheck disable=SC2154 # status, output are set by run

bats_require_minimum_version 1.5.0
load helpers

setup_file() {
    # without the servers, setup skips or fails every test
    type -P Xvfb >/dev/null || return 0
    unset XAUTHORITY
    local num=$BATS_FILE_TMPDIR/xvfb.display
    Xvfb -screen 0 1600x1200x24 -nolisten tcp -displayfd 5 \
        5>"$num" >"$BATS_FILE_TMPDIR/xvfb.log" 2>&1 3>&- 4>&- &
    echo $! >"$BATS_FILE_TMPDIR/xvfb.pid"
    poll 15 test -s "$num" || fail "$(<"$BATS_FILE_TMPDIR/xvfb.log")"
    DISPLAY=:$(<"$num")
    export DISPLAY
}

teardown_file() {
    [[ ! -s $BATS_FILE_TMPDIR/xvfb.pid ]] || kill "$(<"$BATS_FILE_TMPDIR/xvfb.pid")" || :
}

setup() {
    require_x11
    mkdir "$BATS_TEST_TMPDIR/bin"
    ln -s "$STUBS/ssh" "$BATS_TEST_TMPDIR/bin/ssh"
}

teardown() {
    local f
    if [[ -z ${BATS_TEST_COMPLETED:-} ]]; then
        for f in "$BATS_TEST_TMPDIR"/*/err "$BATS_TEST_TMPDIR"/sshd/log; do
            [[ ! -s $f ]] || { echo "--- $f"; cat "$f"; } >&2
        done
    fi
    # sshd overwrites its environment, so kill_own_pids does not see it
    if [[ -n ${SSHD_PID:-} ]] && running "$SSHD_PID"; then
        kill "$SSHD_PID"
        poll 5 stopped "$SSHD_PID"
    fi
    kill_own_pids
}

log_argv_of() { # TOOL...
    local tool
    for tool in "$@"; do
        if type -P "$tool" >/dev/null; then
            ln -s "$STUBS/argv-log" "$BATS_TEST_TMPDIR/bin/$tool"
        fi
    done
}

release() { : >"$1/release"; }

# --- what ssh and Xephyr are given ------------------------------------------

@test "ssh gets exactly the documented arguments" {
    local argv cmd
    cmd=$'xterm -T "a  b" \'$(touch '"$BATS_TEST_TMPDIR"$'/pwned)\'; echo *\n#'
    run_instance a -u bob -H example.org -p 2222 -o A=1 -o 'B=2 3' -m "$cmd"
    assert_eq "$EXIT_STATUS" 0
    mapfile -d '' argv <"$DIR/ssh.argv"
    assert_eq "$(quoted "${argv[@]}")" "$(quoted -X -C -l bob -p 2222 -o A=1 -o 'B=2 3' \
        -o ExitOnForwardFailure=yes -- example.org "$cmd")"
    [[ ! -e $BATS_TEST_TMPDIR/pwned ]]
}

@test "ssh gets the default arguments, -Y when trusted" {
    local argv
    run_instance a
    mapfile -d '' argv <"$DIR/ssh.argv"
    assert_eq "${argv[*]}" "-X -C -o ExitOnForwardFailure=yes -- localhost xterm"
    run_instance b --trusted
    mapfile -d '' argv <"$DIR/ssh.argv"
    assert_eq "${argv[*]}" "-Y -C -o ExitOnForwardFailure=yes -- localhost xterm"
}

@test "Xephyr gets exactly the documented arguments and window size" {
    local pid argv info
    launch_held a -s 640x480
    pid=$(own_xephyrs)
    mapfile -d '' argv <"/proc/$pid/cmdline"
    [[ ${argv[*]:1} =~ ^"-screen 640x480 -br -noreset -nolisten tcp -auth "[^\ ]+" -displayfd "[0-9]+$ ]] ||
        fail "argv: ${argv[*]}"
    info=$(can_connect "$DPY" "$AUTH")
    [[ $info =~ dimensions:\ +640x480 ]]
}

@test "ssh runs in the foreground and keeps stdin and stdout" {
    echo "through the pipe" >"$BATS_TEST_TMPDIR/in"
    LAUNCH_STDIN=$BATS_TEST_TMPDIR/in SSH_STUB_MODE=stdin run_instance a
    assert_eq "$EXIT_STATUS" 0
    assert_eq "$(<"$DIR/out")" "through the pipe"
}

@test "dry run starts nothing" {
    run_instance a -n
    assert_eq "$EXIT_STATUS" 0
    assert_eq "$(wc -l <"$DIR/out")" 2
    [[ ! -e $DIR/ssh.ready ]]
    assert_clean "$DIR"
}

# --- access control ---------------------------------------------------------

@test "only clients with the cookie may connect" {
    launch_held a
    [[ $DPY =~ ^:[0-9]+$ ]] || fail "DISPLAY=$DPY"
    can_connect "$DPY" "$AUTH"
    : >"$BATS_TEST_TMPDIR/empty"
    run can_connect "$DPY" "$BATS_TEST_TMPDIR/empty"
    [[ $status != 0 && $status != 124 ]] || fail "status $status" "$output"
}

@test "auth files are private" {
    launch_held a
    local dir
    dir=$(dirname "$AUTH")
    assert_eq "$(stat -c %a "$dir")" 700
    assert_eq "$(dirname "$dir")" "$DIR/tmp"
    # no group or other permissions on anything inside
    assert_eq "$(find "$dir" -type f -perm /077)" ""
}

@test "the cookie never shows up in a process argv" {
    log_argv_of Xephyr xauth env timeout cat tee printf echo sed awk tr cut head grep od xxd \
        hexdump openssl mcookie mktemp chmod install rm
    launch_held a
    local cookie file argv log
    cookie=$(xauth -f "$AUTH" list | awk '{print $NF}')
    [[ $cookie =~ ^[0-9a-f]{32}$ ]] || fail "cookie: $cookie"
    for file in /proc/[0-9]*/cmdline; do
        # builtins only: a grep would have the cookie in its own argv
        { mapfile -d '' argv <"$file"; } 2>/dev/null || continue
        [[ ${argv[*]} != *"$cookie"* ]] || fail "in $file: ${argv[*]}"
    done
    release "$DIR"
    await_exit "$PID"
    log=$(<"$DIR/argv.log")
    assert_contains "$log" "xauth "
    [[ $log != *"$cookie"* ]] || fail "$log"
}

@test "parallel instances have their own display and cookie" {
    local pid_a dir_a dpy_a auth_a
    SSH_STUB_MODE=hold launch a
    pid_a=$PID dir_a=$DIR
    SSH_STUB_MODE=hold launch b
    await_ssh
    poll 15 test -e "$dir_a/ssh.ready"
    dpy_a=$(<"$dir_a/ssh.display") auth_a=$(<"$dir_a/ssh.xauthority")
    [[ $dpy_a != "$DPY" ]] || fail "both use $DPY"
    can_connect "$dpy_a" "$auth_a"
    # the cookie of a, relabelled for the display of b, must not open b
    xauth -f "$auth_a" list | awk -v d="$DPY" '{print "add", d, $(NF-1), $NF}' |
        xauth -f "$BATS_TEST_TMPDIR/cross" source -
    run ! can_connect "$DPY" "$BATS_TEST_TMPDIR/cross"
    # the end of a must not disturb b
    release "$dir_a"
    await_exit "$pid_a"
    assert_eq "$(ls -A "$dir_a/tmp")" ""
    can_connect "$DPY" "$AUTH"
}

# --- exit status and cleanup ------------------------------------------------

@test "success leaves nothing behind" {
    launch_held a
    [[ -n $(own_xephyrs) && -n $(ls -A "$DIR/tmp") ]]
    release "$DIR"
    await_exit "$PID"
    assert_eq "$EXIT_STATUS" 0
    assert_clean "$DIR"
}

@test "ssh failure is passed through and leaves nothing behind" {
    local want
    for want in 42 255; do
        SSH_STUB_STATUS=$want run_instance "s$want"
        [[ -e $DIR/ssh.ready ]]
        assert_eq "$EXIT_STATUS" "$want"
        assert_clean "$DIR"
    done
}

@test "SIGTERM to the script cleans up while ssh is running" {
    launch_held a
    kill -TERM "$PID"
    await_exit "$PID" 10
    assert_clean "$DIR"
}

@test "SIGHUP to the script cleans up while ssh is running" {
    launch_held a
    kill -HUP "$PID"
    await_exit "$PID" 10
    assert_clean "$DIR"
}

@test "Ctrl-C cleans up" {
    launch_held a
    kill -INT -- "-$PID" # a terminal signals the whole process group
    await_exit "$PID" 10
    assert_clean "$DIR"
}

@test "Xephyr that dies at startup: exit 4 with its log" {
    ln -s "$STUBS/Xephyr-fail" "$BATS_TEST_TMPDIR/bin/Xephyr"
    run_instance a
    assert_eq "$EXIT_STATUS" 4
    assert_contains "$(<"$DIR/err")" stub-xephyr-says-no
    [[ ! -e $DIR/ssh.ready ]]
    assert_clean "$DIR"
}

@test "real Xephyr without a usable host display: exit 4" {
    DISPLAY=:987654 run_instance a
    assert_eq "$EXIT_STATUS" 4
    [[ ! -e $DIR/ssh.ready ]]
    assert_clean "$DIR"
}

@test "Xephyr that never gets ready: exit 4 after the timeout" {
    ln -s "$STUBS/Xephyr-hang" "$BATS_TEST_TMPDIR/bin/Xephyr"
    local start=$SECONDS
    launch a
    await_exit "$PID" 25
    assert_eq "$EXIT_STATUS" 4
    ((SECONDS - start >= 9)) || fail "gave up after $((SECONDS - start)) s"
    assert_contains "$(<"$DIR/err")" stub-xephyr-is-stuck
    assert_clean "$DIR"
}

# --- end to end -------------------------------------------------------------

sshd_up_or_dead() {
    grep -q '^Server listening' "$SSHD/log" 2>/dev/null || stopped "$SSHD_PID"
}

# Private sshd on 127.0.0.1. Sets SSH_OPTS, the script options to reach it.
start_sshd() {
    local sshd try port opt
    sshd=$(PATH=$PATH:/usr/sbin:/usr/local/sbin type -P sshd) || skip "sshd is not installed"
    # compiled-in requirement of a sshd run by root
    ((EUID != 0)) || mkdir -p /run/sshd
    SSHD=$BATS_TEST_TMPDIR/sshd
    mkdir "$SSHD"
    ssh-keygen -q -t ed25519 -N '' -f "$SSHD/host_key"
    ssh-keygen -q -t ed25519 -N '' -f "$SSHD/user_key"
    # SetEnv keeps the remote xauth away from ~/.Xauthority
    cat >"$SSHD/config" <<-EOF
		ListenAddress 127.0.0.1
		HostKey $SSHD/host_key
		AuthorizedKeysFile $SSHD/user_key.pub
		PidFile none
		StrictModes no
		UsePAM no
		PermitRootLogin yes
		PermitUserRC no
		PasswordAuthentication no
		KbdInteractiveAuthentication no
		X11Forwarding yes
		SetEnv XAUTHORITY=$SSHD/remote.Xauthority
	EOF
    for try in {1..10}; do
        port=$((20000 + RANDOM % 12000))
        : >"$SSHD/log"
        XEPH_TEST_ID=$BATS_TEST_TMPDIR "$sshd" -D -f "$SSHD/config" -p "$port" \
            -E "$SSHD/log" 3>&- 4>&- &
        SSHD_PID=$!
        poll 10 sshd_up_or_dead
        if running "$SSHD_PID"; then break; fi
        ((try < 10)) || fail "sshd does not start"
    done
    printf '[127.0.0.1]:%s %s\n' "$port" "$(<"$SSHD/host_key.pub")" >"$SSHD/known_hosts"
    SSH_OPTS=(-H 127.0.0.1 -p "$port" -u "$(id -un)")
    for opt in "IdentityFile=$SSHD/user_key" IdentitiesOnly=yes IdentityAgent=none \
        "UserKnownHostsFile=$SSHD/known_hosts" GlobalKnownHostsFile=/dev/null \
        StrictHostKeyChecking=yes BatchMode=yes ControlPath=none ProxyCommand=none; do
        SSH_OPTS+=(-o "$opt")
    done
}

@test "end to end: remote xdpyinfo through ssh -X and -Y" {
    start_sshd
    ln -sf "$(type -P ssh)" "$BATS_TEST_TMPDIR/bin/ssh" # the real one
    # Debian and Ubuntu set ForwardX11Trusted=yes in ssh_config, which makes
    # -X behave like -Y; the option gives the upstream meaning back.
    run_instance untrusted "${SSH_OPTS[@]}" -o ForwardX11Trusted=no -s 640x480 -m xdpyinfo
    assert_eq "$EXIT_STATUS" 0
    [[ $(<"$DIR/out") =~ dimensions:\ +640x480 ]]
    [[ $(<"$DIR/out") != *"    XTEST"* ]] || fail "untrusted client sees XTEST"

    run_instance trusted "${SSH_OPTS[@]}" -Y -s 640x480 -m 'xdpyinfo; exit 7'
    assert_eq "$EXIT_STATUS" 7
    [[ $(<"$DIR/out") =~ dimensions:\ +640x480 ]]
    assert_contains "$(<"$DIR/out")" "    XTEST"
    assert_clean "$DIR"
}
