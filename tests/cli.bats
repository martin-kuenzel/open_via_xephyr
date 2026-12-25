#!/usr/bin/env bats
# Command line interface. Needs no X server, no Xephyr, no xauth.
# shellcheck disable=SC2154 # status, output, stderr, lines are set by run

bats_require_minimum_version 1.5.0
load helpers

setup() {
    export STUB_DIR=$BATS_TEST_TMPDIR/stub
    mkdir "$STUB_DIR" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/tmp"
    local tool
    for tool in Xephyr xauth ssh; do
        ln -s "$STUBS/must-not-run" "$BATS_TEST_TMPDIR/bin/$tool"
    done
    cd "$BATS_TEST_TMPDIR" || return
    export DISPLAY=:987654 # never contacted
}

# Nothing here may start a program, leave temp files or evaluate its input.
teardown() {
    assert_eq "$(ls -A "$STUB_DIR")" ""
    assert_eq "$(ls -A "$BATS_TEST_TMPDIR/tmp")" ""
    [[ ! -e $BATS_TEST_TMPDIR/pwned ]] || fail "input was evaluated"
}

xeph() {
    TMPDIR=$BATS_TEST_TMPDIR/tmp PATH="${TEST_PATH:-$BATS_TEST_TMPDIR/bin:$PATH}" \
        run --separate-stderr timeout -k 2 15 "$XEPH_OPEN" "$@"
}

assert_usage_error() { # ARG...
    xeph "$@"
    [[ $status == 2 ]] || fail "expected 2, got $status for: $(quoted "$@")" "$output" "$stderr"
    [[ $stderr == "xeph_open.sh: "* ]] || fail "bad message for $(quoted "$@"): $stderr"
    [[ -z $output ]] || fail "usage error on stdout: $output"
}

assert_help() { # ARG...
    xeph "$@"
    assert_eq "$status" 0
    assert_eq "$stderr" ""
    local opt
    for opt in user host help command screen port ssh-option trusted dry-run version; do
        assert_contains "$output" "--$opt"
    done
}

assert_line() { # ACTUAL EXPECTED : a separator at the end of the line is fine
    [[ $1 == "$2 " ]] || assert_eq "$1" "$2"
}

# assert_ssh_line ARG... : the second line of the last dry run is exactly ssh ARG...
assert_ssh_line() {
    assert_eq "$status" 0
    assert_eq "$stderr" ""
    assert_eq "${#lines[@]}" 2
    assert_line "${lines[1]}" "$(quoted ssh "$@")"
}

assert_xephyr_line() { # WxH
    assert_line "${lines[0]}" \
        "Xephyr -screen $1 -br -noreset -nolisten tcp -auth AUTHFILE -displayfd 3"
}

FWD=(-o ExitOnForwardFailure=yes)

# --- help, version ----------------------------------------------------------

@test "--help prints usage on stdout" {
    assert_help --help
}

@test "legacy -h without a value shows help" {
    assert_help -h
    assert_help -u bob -h
    assert_help -h -n
    assert_help -h -oProxyCommand=x
}

@test "legacy -h HOST is an alias of --host" {
    xeph -n -h example.org
    assert_ssh_line -X -C "${FWD[@]}" -- example.org xterm
    xeph -h example.org -u bob -n
    assert_ssh_line -X -C -l bob "${FWD[@]}" -- example.org xterm
}

@test "--version" {
    xeph --version
    assert_eq "$status" 0
    assert_eq "$output" "xeph_open.sh 1.0.0"
    assert_eq "$stderr" ""
}

@test "sourcing the script runs nothing" {
    # shellcheck disable=SC2016
    run --separate-stderr bash -c 'source "$1"; echo sourced' _ "$XEPH_OPEN"
    assert_eq "$status" 0
    assert_eq "$output" sourced
    assert_eq "$stderr" ""
}

# --- dry run ----------------------------------------------------------------

@test "dry run with defaults" {
    USER=somebody xeph --dry-run
    assert_ssh_line -X -C "${FWD[@]}" -- localhost xterm
    assert_xephyr_line 1200x600
}

@test "dry run with every short option" {
    xeph -u bob -H example.org -m xclock -s 800x600 -p 2222 \
        -o Compression=no -o 'ProxyCommand=nc %h %p' -Y -n
    assert_ssh_line -Y -C -l bob -p 2222 -o Compression=no -o 'ProxyCommand=nc %h %p' \
        "${FWD[@]}" -- example.org xclock
    assert_xephyr_line 800x600
}

@test "dry run with every long option" {
    xeph --user bob --host example.org --command xclock --screen 800x600 --port 2222 \
        --ssh-option A=1 --ssh-option B=2 --trusted --dry-run
    assert_ssh_line -Y -C -l bob -p 2222 -o A=1 -o B=2 "${FWD[@]}" -- example.org xclock
    assert_xephyr_line 800x600
}

@test "dry run with --option=value" {
    xeph --user=bob --host=example.org --command='a=b c' --screen=800x600 --port=2222 \
        --ssh-option=A=1 --dry-run
    assert_ssh_line -X -C -l bob -p 2222 -o A=1 "${FWD[@]}" -- example.org 'a=b c'
    assert_xephyr_line 800x600
}

@test "dry run needs no Xephyr, xauth or DISPLAY" {
    path_without Xephyr xauth
    unset DISPLAY
    xeph -n
    assert_ssh_line -X -C "${FWD[@]}" -- localhost xterm
}

@test "odd commands stay one quoted argument and are not evaluated" {
    local cmd
    # shellcheck disable=SC2016
    for cmd in 'xterm -e "top -d 1"' "it's" '$(touch pwned)' '`touch pwned`' \
        '; touch pwned' 'a && touch pwned' 'xterm &' '$HOME/*' 'back\slash' ' lead trail ' \
        $'two\nlines' $'tab\there' '%s%n' 'grün' '*'; do
        xeph -n -m "$cmd"
        assert_ssh_line -X -C "${FWD[@]}" -- localhost "$cmd"
    done
}

@test "a command starting with a dash cannot become an ssh option" {
    xeph -n --command=-oProxyCommand=x
    assert_ssh_line -X -C "${FWD[@]}" -- localhost -oProxyCommand=x
}

@test "ssh options are quoted and not evaluated" {
    # shellcheck disable=SC2016
    local opt='ProxyCommand=$(touch pwned) "x"'
    xeph -n -o "$opt"
    assert_ssh_line -X -C -o "$opt" "${FWD[@]}" -- localhost xterm
}

@test "IPv6 and other unusual but valid hosts and users" {
    xeph -n -H ::1 -u 'DOM\user'
    assert_ssh_line -X -C -l 'DOM\user' "${FWD[@]}" -- ::1 xterm
}

# --- validation -------------------------------------------------------------

@test "unknown options and positional arguments" {
    assert_usage_error -x
    assert_usage_error --nonsense
    assert_usage_error --nonsense=1
    assert_usage_error example.org
    assert_usage_error -n example.org
    assert_usage_error -H example.org xterm
}

@test "options without their value" {
    local opt
    for opt in -u --user -H --host -m --command -s --screen -p --port -o --ssh-option; do
        assert_usage_error -n "$opt"
    done
}

@test "empty values" {
    local opt
    for opt in user host command screen port ssh-option; do
        assert_usage_error -n "--$opt" ''
        assert_usage_error -n "--$opt="
    done
    assert_usage_error -n -h ''
}

@test "host and user cannot inject options" {
    local opt
    for opt in host user; do
        assert_usage_error "--$opt" -oProxyCommand=x
        assert_usage_error "--$opt=-oProxyCommand=x"
        assert_usage_error "--$opt=-"
    done
    assert_usage_error -H -oProxyCommand=x
    assert_usage_error -u -oProxyCommand=x
}

@test "host and user without whitespace or control characters" {
    local opt bad
    for opt in host user; do
        for bad in 'a b' ' a' 'a ' $'a\tb' $'a\nb' $'a\n' $'a\rb' $'a\eb' $'a\x7f'; do
            assert_usage_error "--$opt=$bad"
        done
    done
}

@test "invalid screen sizes" {
    local bad
    for bad in 0x600 800x0 0800x600 800 800x x600 800X600 800x600x24 -800x600 8e2x600 \
        ' 800x600' '800x600 ' $'800x600\n' $'x\n800x600' '800x600;touch pwned'; do
        assert_usage_error -n "--screen=$bad"
    done
}

@test "port range" {
    local port
    for port in 1 22 65535; do
        xeph -n -p "$port"
        assert_ssh_line -X -C -p "$port" "${FWD[@]}" -- localhost xterm
    done
    # 18446744073709551638 is 2^64 + 22
    # shellcheck disable=SC2016
    for port in 0 65536 99999999999999999999 18446744073709551638 -1 +22 22x ssh 1+1 0x16 \
        ' 22' '22 ' $'22\n' 'a[$(touch pwned)]'; do
        assert_usage_error -n "--port=$port"
    done
}

# --- dependencies -----------------------------------------------------------

# path_without TOOL... : TEST_PATH holds every system tool except those
path_without() {
    TEST_PATH=$(mktemp -d "$BATS_TEST_TMPDIR/path.XXXXXX")
    local dir tool
    for tool in Xephyr xauth ssh; do
        ln -s "$STUBS/must-not-run" "$TEST_PATH/$tool"
    done
    for dir in /usr/local/bin /usr/bin /bin; do
        # existing names are kept
        cp -s -n "$dir"/* "$TEST_PATH" 2>/dev/null || :
    done
    for tool in "$@"; do
        rm -- "${TEST_PATH:?}/${tool:?}"
    done
}

@test "missing dependency" {
    local tool
    for tool in Xephyr xauth ssh; do
        path_without "$tool"
        xeph
        assert_eq "$status" 3
        assert_contains "$stderr" "xeph_open.sh: "
        assert_contains "$stderr" "$tool"
        assert_eq "$output" ""
    done
}

@test "no DISPLAY" {
    unset DISPLAY
    xeph
    assert_eq "$status" 3
    assert_contains "$stderr" DISPLAY
    export DISPLAY=
    xeph
    assert_eq "$status" 3
}
