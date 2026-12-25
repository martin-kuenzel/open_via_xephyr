#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Open a remote X program (ssh X11 forwarding) inside a nested Xephyr window.

PROG=xeph_open.sh
VERSION=1.0.0
STARTUP_TIMEOUT=10

usage() {
  cat <<EOT
Usage: $PROG [options]

Open a remote X program (ssh X11 forwarding) inside a nested Xephyr window.

  -u, --user USER       ssh user (default: chosen by ssh)
  -H, --host HOST       ssh host (default: localhost)
  -h HOST               same as --host; without a value, show this help
  -m, --command CMD     remote X command (default: xterm)
  -s, --screen WxH      window size (default: 1200x600)
  -p, --port PORT       ssh port (default: chosen by ssh)
  -o, --ssh-option OPT  extra ssh -o option, repeatable
  -Y, --trusted         trusted X11 forwarding (ssh -Y instead of ssh -X)
  -n, --dry-run         print the command lines without starting anything
      --help            show this help
      --version         show the version

Exit status: 0 ok, 2 usage error, 3 missing dependency or no \$DISPLAY,
4 Xephyr failed to start, otherwise the exit status of ssh.
EOT
}

die() {
  local status=$1
  shift
  printf '%s: %s\n' "$PROG" "$*" >&2
  exit "$status"
}

check_nonempty() { # LABEL VALUE
  [[ -n $2 ]] || die 2 "$1 must not be empty"
}

check_name() { # LABEL VALUE
  check_nonempty "$@"
  [[ $2 != -* && $2 != *[[:space:][:cntrl:]]* ]] ||
    die 2 "invalid $1: $(printf '%q' "$2")"
}

parse_args() {
  user='' host=localhost command=xterm screen=1200x600 port=''
  forward=-X dry_run=0 ssh_options=()

  local opt value inline
  while (($#)); do
    opt=$1 value='' inline=0
    shift
    if [[ $opt == --?*=* ]]; then
      inline=1
      set -- "${opt#*=}" "$@"
      opt=${opt%%=*}
    fi

    if [[ $opt == -h && ($# -eq 0 || ${1-} == -*) ]]; then
      opt=--help
    fi

    case $opt in
      -u | --user | -H | --host | -h | -m | --command | -s | --screen | \
        -p | --port | -o | --ssh-option)
        (($#)) || die 2 "option $opt requires an argument"
        value=$1
        shift
        ;;
      -Y | --trusted | -n | --dry-run | --help | --version)
        ((!inline)) || die 2 "option $opt does not take an argument"
        ;;
      -*) die 2 "unknown option: $opt (see --help)" ;;
      *) die 2 "unexpected argument: $opt (see --help)" ;;
    esac

    case $opt in
      -u | --user)
        check_name user "$value"
        user=$value
        ;;
      -H | --host | -h)
        check_name host "$value"
        host=$value
        ;;
      -m | --command)
        check_nonempty command "$value"
        command=$value
        ;;
      -s | --screen)
        [[ $value =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]] ||
          die 2 "invalid screen size (expected WxH): $value"
        screen=$value
        ;;
      -p | --port)
        if ! [[ $value =~ ^[1-9][0-9]{0,4}$ ]] || ((value > 65535)); then
          die 2 "invalid port (expected 1-65535): $value"
        fi
        port=$value
        ;;
      -o | --ssh-option)
        check_nonempty 'ssh option' "$value"
        ssh_options+=(-o "$value")
        ;;
      -Y | --trusted) forward=-Y ;;
      -n | --dry-run) dry_run=1 ;;
      --help)
        usage
        exit 0
        ;;
      --version)
        printf '%s %s\n' "$PROG" "$VERSION"
        exit 0
        ;;
    esac
  done
}

build_commands() { # AUTHFILE DISPLAYFD
  # No -terminate: "ssh -X" itself briefly connects via "xauth generate",
  # which would end the server before the remote program shows up.
  server_cmd=(Xephyr -screen "$screen" -br -noreset -nolisten tcp
    -auth "$1" -displayfd "$2")
  ssh_cmd=(ssh "$forward" -C ${user:+-l "$user"} ${port:+-p "$port"}
    "${ssh_options[@]}" -o ExitOnForwardFailure=yes -- "$host" "$command")
}

print_command() {
  local line
  printf -v line '%q ' "$@"
  printf '%s\n' "${line% }"
}

check_environment() {
  local tool
  for tool in Xephyr xauth ssh; do
    type -P "$tool" >/dev/null || die 3 "$tool not found in PATH"
  done
  [[ -n ${DISPLAY-} ]] || die 3 "\$DISPLAY is not set; Xephyr needs a running X server"
}

cleanup() {
  trap '' INT TERM HUP
  # Our only background jobs are Xephyr and ssh. Asking the job table instead
  # of saved PIDs also covers a signal arriving right after a fork.
  {
    local pid
    for pid in $(jobs -pr); do kill "$pid"; done
    for _ in {1..30}; do
      [[ -n $(jobs -pr) ]] || break
      sleep 0.1
    done
    for pid in $(jobs -pr); do kill -KILL "$pid"; done
    wait
  } 2>/dev/null || true
  [[ -z $tmpdir ]] || rm -rf -- "$tmpdir"
}

write_auth() { # FILE DISPLAY COOKIE
  : >"$1" # xauth complains about a missing file
  # The cookie goes through stdin so that it never shows up in ps.
  if ! xauth -f "$1" source - <<<"add $2 MIT-MAGIC-COOKIE-1 $3" || [[ ! -s $1 ]]; then
    die 4 "xauth could not write the authority file"
  fi
}

start_server() { # sets display
  local pid deadline=$((SECONDS + STARTUP_TIMEOUT))
  # A plain file instead of a pipe: polling it can neither block nor hang on
  # an inherited descriptor. "read" succeeds only once the line is complete.
  : >"$tmpdir/display"
  "${server_cmd[@]}" 3>"$tmpdir/display" </dev/null >"$tmpdir/log" 2>&1 &
  pid=$!

  until read -r display <"$tmpdir/display"; do
    if ! kill -0 "$pid" 2>/dev/null; then
      server_failed "Xephyr failed to start"
    elif ((SECONDS >= deadline)); then
      server_failed "Xephyr did not start within $STARTUP_TIMEOUT seconds"
    fi
    sleep 0.1
  done
  [[ $display =~ ^[0-9]+$ ]] || server_failed "Xephyr reported no display number"
}

server_failed() {
  cat "$tmpdir/log" >&2
  die 4 "$1"
}

run_ssh() {
  local status=0
  # bash runs traps only after a foreground child ends, but at once during
  # "wait". Without job control ssh keeps our process group and can still
  # prompt on the tty; <&0 stops bash from giving it /dev/null as stdin.
  DISPLAY=":$display" XAUTHORITY="$tmpdir/client.auth" "${ssh_cmd[@]}" <&0 &
  wait "$!" || status=$?
  return "$status"
}

main() {
  set -euo pipefail
  local user host command screen port forward dry_run ssh_options
  local server_cmd ssh_cmd display cookie
  parse_args "$@"

  if ((dry_run)); then
    build_commands AUTHFILE 3
    print_command "${server_cmd[@]}"
    print_command "${ssh_cmd[@]}"
    exit 0
  fi

  check_environment
  umask 077
  tmpdir='' # global: the EXIT trap may run outside of main
  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  tmpdir=$(mktemp -d -t xeph_open.XXXXXXXXXX)

  cookie=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  build_commands "$tmpdir/server.auth" 3
  write_auth "$tmpdir/server.auth" :0 "$cookie" # number is ignored by the server
  start_server
  write_auth "$tmpdir/client.auth" ":$display" "$cookie"
  run_ssh
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
