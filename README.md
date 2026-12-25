# open_via_xephyr

`xeph_open.sh` runs a graphical program on another machine over SSH and shows it
in its own window on your desktop. The window is a nested X server (Xephyr), so
the remote program does not connect to your main X display.

The script starts Xephyr on a free display, runs `ssh` with X11 forwarding
against it, and stops Xephyr when `ssh` ends.

## Requirements

On your machine: bash 4.4 or newer, Xephyr, xauth, the OpenSSH client and a
running X display (`$DISPLAY` must be set).

| Distribution  | Packages                                                     |
| ------------- | ------------------------------------------------------------ |
| Debian/Ubuntu | `xserver-xephyr xauth openssh-client`                        |
| Fedora        | `xorg-x11-server-Xephyr xorg-x11-xauth openssh-clients`      |
| Arch          | `xorg-server-xephyr xorg-xauth openssh`                      |

On the remote host: an SSH server with `X11Forwarding yes` in `sshd_config`,
xauth, and the program you want to run (`xterm` by default).

## Install

```sh
sudo make install                    # to /usr/local
make install PREFIX="$HOME/.local"   # for your user only
```

This installs the script as `bin/xeph_open.sh` and the man page `xeph_open(1)`
below `PREFIX`. Remove them with `make uninstall` and the same `PREFIX`.
You can also run `./xeph_open.sh` straight from the repository.

## Usage

```sh
# xterm on a remote host
xeph_open.sh -H server.example.org

# another user, port, program and window size
xeph_open.sh -u alice -H server.example.org -p 2222 -m 'xterm -fa Monospace' -s 1600x900

# a full desktop session, with trusted forwarding
xeph_open.sh -H server.example.org -Y -m startxfce4

# extra ssh options
xeph_open.sh -H server.example.org -o ConnectTimeout=5 -o IdentitiesOnly=yes

# only show what would be run
xeph_open.sh -H server.example.org -n
```

The script stays in the foreground until the remote program ends. Closing the
Xephyr window ends the session too.

There is no window manager in the nested window unless you start one, for
example as part of a desktop session.

## Options

| Option                 | Meaning                                                    | Default             |
| ---------------------- | ---------------------------------------------------------- | ------------------- |
| `-u`, `--user USER`    | SSH user                                                   | chosen by ssh       |
| `-H`, `--host HOST`    | SSH host                                                   | `localhost`         |
| `-h HOST`              | old spelling of `--host`                                   |                     |
| `-m`, `--command CMD`  | program to run, as one string for the remote shell         | `xterm`             |
| `-s`, `--screen WxH`   | window size in pixels                                      | `1200x600`          |
| `-p`, `--port PORT`    | SSH port, 1-65535                                          | chosen by ssh       |
| `-o`, `--ssh-option OPT` | extra `ssh -o` option, can be repeated                   |                     |
| `-Y`, `--trusted`      | trusted X11 forwarding (`ssh -Y`)                          | off (`ssh -X`)      |
| `-n`, `--dry-run`      | print the Xephyr and ssh commands, start nothing           | off                 |
| `--help`               | show help                                                  |                     |
| `--version`            | show the version                                           |                     |

"Chosen by ssh" means that the option is not passed, so your `~/.ssh/config`
applies. Long options also accept `--option=value`. `-h` shows the help when it is
the last argument or is followed by an argument that starts with `-`.
Positional arguments are an error.

## Exit codes

| Code  | Meaning                                                         |
| ----- | --------------------------------------------------------------- |
| 0     | success                                                         |
| 2     | wrong usage or invalid value                                    |
| 3     | Xephyr, xauth or ssh is missing, or `$DISPLAY` is not set       |
| 4     | Xephyr did not start (its log is printed on stderr)             |
| other | exit status of ssh: that of the remote command, or 255 on error |

A remote command can itself return 2, 3 or 4. The script's own errors start
with `xeph_open.sh: ` on stderr.

## Security

**Access to the nested display.** Xephyr runs with a random cookie, not with
access control switched off (`-ac`), and does not listen on TCP. The cookie is
stored in a private temporary directory that is removed at the end. Your own
user and root can read it; other local users cannot.

**What the remote host can do.** X11 forwarding gives the remote host a way back
to the display. Root on that host can use it, not only the program you started.
Here that display is the nested one, so your main desktop is kept separate.
Xephyr is not a sandbox, though: treat whatever you type or paste into the
nested window as visible to the remote host.

**`-X` and `-Y`.** By default the script uses `ssh -X`. In OpenSSH's own default
configuration this forwarding is *untrusted*: the X server restricts what remote
programs can do. `-Y` lifts these restrictions. Some programs need that,
because they fail or crash in untrusted mode.

- On Debian and Ubuntu, `ForwardX11Trusted` defaults to `yes`, so `-X` behaves
  like `-Y`. To really get untrusted forwarding, add
  `-o ForwardX11Trusted=no` and do not use `-Y`.
- Untrusted forwarding has a time limit, 20 minutes by default. After that, new
  X connections are refused, so new programs cannot open windows. Change it with
  `-o ForwardX11Timeout=2h`; `0` means no limit.

`ssh -G -X HOST | grep -i forwardx11` shows which settings apply on your machine.

## Limitations

- Xephyr is an X11 program. On a Wayland desktop it needs XWayland.
- Xephyr is a legacy X11 tool. For new setups, look at the alternatives below.
- There is no reconnect. If the connection drops, the remote programs lose their
  display. [xpra](https://xpra.org/) can detach and reattach sessions.
- Only X11 programs work.
  [waypipe](https://gitlab.freedesktop.org/mstoeckl/waypipe) forwards Wayland
  programs over SSH.

## Development

```sh
make lint    # bash -n and shellcheck
make test    # bats tests
make check   # both
```

Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

GPL-3.0, see [LICENSE](LICENSE).
