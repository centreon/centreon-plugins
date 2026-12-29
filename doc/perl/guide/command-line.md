# Command line

How a plugin runs a command, on the poller or on a remote host over SSH, and reads its output, for whoever writes or reviews a `local` or `ssh` plugin. The local runner is `execute` in [`misc.pm`](../../../src/centreon/plugins/misc.pm); the SSH client is [`ssh.pm`](../../../src/centreon/plugins/ssh.pm) with its backends in [`backend/ssh/`](../../../src/centreon/plugins/backend/ssh/); the custom mode is loaded by [`script_custom.pm`](../../../src/centreon/plugins/script_custom.pm). Terms: [glossary](../glossary.md).

## Rules

### Custom mode

- `plugin.pm` inherits `centreon::plugins::script_custom` and lists `custom/cli.pm` in `custom_modes`. Modes never run a command themselves: they call `$options{custom}->execute_command(command => ..., command_options => ...)` and give the default command and arguments.
- The custom declares `--command`, `--command-path` and `--command-options`, which overload the mode's defaults, and `--timeout` with an explicit default. It reads `$self->{option_results}` directly, like an [HTTP custom](http-api.md#custom-mode).
- One custom covers both places: `--hostname` set runs the command over SSH, empty runs it on the poller with `misc::execute`. [`script_custom/cli.pm`](../../../src/centreon/plugins/script_custom/cli.pm) does exactly that, with `--sudo`, for a plugin that needs nothing more.
- `check_options` passes the user's `--command`, `--command-path` and `--command-options` to `misc::check_security_command`, which refuses them when `/etc/centreon-plugins/security.json` sets `block_command_overload`. It gets the user's values, never the mode's defaults.

### Running

- `misc::execute` runs the string through the shell, with stderr merged into stdout, and exits UNKNOWN on a timeout (`Command too long to execute (timeout)...`) or on a non-zero exit code (`Command error: <output>`).
- A command whose non-zero exit code is a result (a `grep` that finds nothing) passes `no_quit => 1` and tests the code itself, or `no_errors => { 1 => 1 }` for the accepted codes.
- `no_shell_interpretation => 1` executes the command without a shell, split on spaces: no pipe, redirection or quoted argument.

### SSH

| Backend | Runs with | Use it when |
|---|---|---|
| `sshcli` (default) | the `ssh` binary, key only (`--ssh-password` refused) | the poller has a key for the host |
| `plink` | the `plink` binary, key or password | a password is needed; the host key is accepted once by hand |
| `libssh` | the Perl module `Libssh::Session`, key or password | the device has interactive menus (`execute_scenario`, `libssh` only) or a password is needed |

- `centreon::plugins::ssh->new(%options, default_backend => ...)` declares `--ssh-backend`, `--ssh-username`, `--ssh-password`, `--ssh-port`, `--ssh-priv-key` and the options of each backend. The custom declares only `--hostname`.
- A custom that changes `default_backend` says so, and why, in its POD: the `ssh.pm` help names `sshcli` as the default.
- A device that refuses a command as argument (no pseudo terminal) gets it on stdin with `ssh_pipe => 1`.

### Parsing

- The output is parsed in `manage_selection`, line by line, header lines skipped. `misc::execute` removes `\r`; output read with `libssh`, and menus, also need `\r`, backspaces and ANSI sequences removed.
- An output with nothing to parse ends with `option_exit` and a message naming what was expected, not an empty OK.

### Tests

A Robot test never needs the real host: `--command=cat --command-options=<fixture>` replays a saved output, and `--command-path=${CURDIR}/bin` runs mock scripts named like the real commands. Fixtures and mocks live next to the `.robot` file ([tests](../../../tests/ARCHITECTURE.md)).

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| The exit code is `undef` | Without `no_quit`, `misc::execute` returns only the output | Pass `no_quit => 1` to get `($stdout, $exit_code)`. |
| `Cannot overload command (security)` on a locked poller though no option is given | `check_security_command` gets the mode's default command | Pass it the user options only. |
| `sshcli backend cannot use ssh password` | `sshcli` runs `ssh` in batch mode | `--ssh-backend=plink` or `libssh`, or a key. |
| `Unsupported method for sshcli backend: execute_scenario` | Only `libssh` drives interactive menus | `default_backend => 'libssh'`, stated in the POD. |
| `please connect with plink command to your host and accept the server host key` | `plink` never saw the host | Connect once with `plink` from the poller, as the user that runs the plugins. |
| Credentials in a pasted `--debug` output | The full command line is printed | Mask them before sharing. |

## Reference implementations

- SSH or local, `libssh` by default, `execute_scenario`, `cat` fixtures: [`storage/veritas/nba/ssh/custom/cli.pm`](../../../src/storage/veritas/nba/ssh/custom/cli.pm), tests in [`tests/storage/veritas/nba/ssh/`](../../../tests/storage/veritas/nba/ssh/).
- Local commands without shell, mock binaries: [`storage/hitachi/eseries/local/custom/cli.pm`](../../../src/storage/hitachi/eseries/local/custom/cli.pm), tests in [`tests/storage/hitachi/eseries/local/`](../../../tests/storage/hitachi/eseries/local/).
- Plugin using the generic custom: [`apps/antivirus/clamav/local/plugin.pm`](../../../src/apps/antivirus/clamav/local/plugin.pm).
