# Changelog

## 1.0.0 - 2026-12-25

Rewrite of the script. Old calls with `-u`, `-h HOST` and `-m` still work, apart
from the changes marked **Breaking**.

### Security

- **Breaking:** Xephyr no longer runs with `-ac`, which let every local user
  connect to the nested display. Access now needs a random cookie.
  *Migration:* nothing to do for programs started through the script. Other
  local programs can no longer open windows in the nested display; start them
  with `-m` instead.
- Xephyr is always started with `-nolisten tcp`, whatever its built-in default is.
- User, host, screen size and port are validated, so a value such as a host name
  starting with `-` cannot be taken for an ssh option.

### Changed

- **Breaking:** ssh stays in the foreground (it was started with `ssh -f`), and
  the script returns ssh's exit status when the session ends.
  *Migration:* to get your shell back, run the script with `</dev/null &` at the end.
  Use an SSH key or agent then, because ssh cannot ask for a password there.
- **Breaking:** the local `$USER` is no longer forced as the ssh user, so a
  `User` entry in `~/.ssh/config` now applies.
  *Migration:* pass `-u "$USER"` to get the old behaviour.
- **Breaking:** `-h` without a host shows the help. `-h HOST` still works.
  *Migration:* prefer `-H HOST` or `--host HOST` in scripts.
- **Breaking:** unknown options, invalid values and positional arguments are
  errors (exit code 2). They used to be ignored or passed on
  unchecked.
  *Migration:* remove them from your calls.
- **Breaking:** short options need a space before their value.
  *Migration:* write `-u alice` instead of `-ualice`.
- bash 4.4 or newer and xauth are required.

### Added

- Options `--host`/`-H`, `--screen`/`-s`, `--port`/`-p`, `--ssh-option`/`-o`,
  `--trusted`/`-Y`, `--dry-run`/`-n`, `--help` and `--version`, and long forms
  of `-u` and `-m`.
- Defined exit codes for usage errors, missing dependencies and a failed
  Xephyr start.
- Xephyr and all temporary files are cleaned up when the script ends or is
  interrupted.
- README, man page, tests, Makefile and CI.

### Fixed

- The help could not be reached, because `-h` was used for both host and help.
- The display number was guessed from the `pgrep` output and could already be
  in use. Xephyr now picks a free one itself.
- Debug output (option letters and the display number) is gone.

## Initial version - 2019-05-13

- Opens a remote X program over ssh in a Xephyr window, with the options `-u`,
  `-h` and `-m`.
