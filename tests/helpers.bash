# shellcheck shell=bash
# shellcheck disable=SC2034 # results are used by the test files
# Shared helpers. XEPH_OPEN overrides the script under test.
TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
STUBS=$TESTS_DIR/stubs
XEPH_OPEN=$(realpath -- "${XEPH_OPEN:-$TESTS_DIR/../xeph_open.sh}")

fail() {
    printf '%s\n' "$@" >&2
    return 1
}

assert_eq() { # ACTUAL EXPECTED
    [[ $1 == "$2" ]] || fail "expected: $2" "actual:   $1"
}

assert_contains() { # TEXT PART
    [[ $1 == *"$2"* ]] || fail "missing: $2" "in: $1"
}

# poll SECONDS CMD... : retry CMD until it succeeds or the time is up
poll() {
    local end=$((SECONDS + $1))
    shift
    until "$@"; do
        ((SECONDS < end)) || fail "timed out waiting for: $*" || return 1
        sleep 0.05
    done
}

quoted() { # ARG... : one line, printf %q, separated by single spaces
    local line
    printf -v line '%q ' "$@"
    printf '%s\n' "${line% }"
}

# --- integration: one "instance" is one run of the script -------------------

# launch NAME ARG... : start the script in the background with its own stub,
# temp and output files. Sets PID (also the process group id) and DIR.
# Optional: LAUNCH_STDIN, SSH_STUB_MODE, SSH_STUB_STATUS
launch() {
    DIR=$BATS_TEST_TMPDIR/$1
    shift
    mkdir -p "$DIR/tmp"
    # An async command has SIGINT ignored, which a script cannot undo by trap.
    setsid env --default-signal=INT,QUIT \
        XEPH_TEST_ID="$BATS_TEST_TMPDIR" STUB_DIR="$DIR" TMPDIR="$DIR/tmp" \
        REAL_PATH="$PATH" PATH="$BATS_TEST_TMPDIR/bin:$PATH" \
        "$XEPH_OPEN" "$@" \
        <"${LAUNCH_STDIN:-/dev/null}" >"$DIR/out" 2>"$DIR/err" 3>&- 4>&- &
    PID=$!
}

running() { kill -0 "$1" 2>/dev/null; }
stopped() { ! running "$1"; }

# await_exit PID [SECONDS] : sets EXIT_STATUS
await_exit() {
    poll "${2:-20}" stopped "$1" || return 1
    EXIT_STATUS=0
    wait "$1" || EXIT_STATUS=$?
}

run_instance() { # NAME ARG...
    launch "$@"
    await_exit "$PID"
}

ssh_ready_or_dead() { [[ -e $DIR/ssh.ready ]] || stopped "$PID"; }

# Wait until the ssh stub of the last instance runs. Sets DPY and AUTH.
await_ssh() {
    poll 15 ssh_ready_or_dead
    [[ -e $DIR/ssh.ready ]] || fail "script ended before ssh ran:" "$(<"$DIR/err")"
    DPY=$(<"$DIR/ssh.display")
    AUTH=$(<"$DIR/ssh.xauthority")
}

# launch with an ssh stub that stays connected
launch_held() { # NAME ARG...
    SSH_STUB_MODE=hold launch "$@"
    await_ssh
}

# Pids of everything started by this test: recognised by the environment, so
# processes of other tests or users are never matched.
own_pids() {
    local f
    for f in /proc/[0-9]*/environ; do
        if grep -qzxF "XEPH_TEST_ID=$BATS_TEST_TMPDIR" "$f" 2>/dev/null; then
            f=${f%/environ}
            echo "${f##*/}"
        fi
    done
}

own_xephyrs() {
    local pid comm
    for pid in $(own_pids); do
        comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
        # the fake servers count, too
        [[ $comm != Xephyr* ]] || echo "$pid"
    done
}

own_pids_gone() { [[ -z $(own_pids) ]]; }

kill_own_pids() {
    local sig pid
    for sig in TERM KILL; do
        for pid in $(own_pids); do
            kill -"$sig" "$pid" 2>/dev/null || :
        done
        if poll 3 own_pids_gone 2>/dev/null; then return 0; fi
    done
    fail "could not stop: $(own_pids)"
}

assert_clean() { # DIR : no server and no temp file of this instance is left
    assert_eq "$(own_xephyrs)" ""
    assert_eq "$(ls -A "$1/tmp")" ""
}

can_connect() { # DISPLAY AUTHFILE
    DISPLAY=$1 XAUTHORITY=$2 timeout 10 xdpyinfo
}

require_x11() {
    local cmd missing=()
    for cmd in Xvfb Xephyr xauth xdpyinfo; do
        type -P "$cmd" >/dev/null || missing+=("$cmd")
    done
    ((${#missing[@]})) || return 0
    [[ ${REQUIRE_X11:-} != 1 ]] || fail "missing (REQUIRE_X11=1): ${missing[*]}" || return 1
    skip "missing: ${missing[*]}"
}
