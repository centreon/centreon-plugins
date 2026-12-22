# src/centreon/plugins architecture

The framework shared by every plugin: option parsing, output, thresholds, protocol clients, cache, and the base classes that plugins and modes inherit from. Read it before changing a file of this folder or before relying on a framework behaviour in a plugin. Terms: [glossary](../../../doc/perl/glossary.md).

## Execution flow

`src/centreon_plugins.pl` → `script.pm` (`run`: loads the `--plugin` module) → the plugin's base class (`script_custom.pm`, `script_snmp.pm`, `script_simple.pm`, `script_sql.pm`, `script_wsman.pm`) → the mode.

| Step | Where | What happens |
|---|---|---|
| 1 | `script.pm` `run` | Parses `--plugin`, loads it, calls `init` then `run` on the plugin object. |
| 2 | `script_*.pm` `init` | Instantiates the mode from the plugin's `modes` table, and for `script_custom` the custom mode from `custom_modes`. Calls `check_options` on the custom mode, then on the mode. |
| 3 | `script_*.pm` `run` | `--disco-format` → `disco_format`; `--disco-show` → `disco_show`; otherwise `run` on the mode, with the custom object or the SNMP object. |
| 4 | `templates/counter.pm` `run` | Calls the mode's `manage_selection`, then evaluates each counter block and writes the output. |

Sequence diagram of a full run: [doc/en/developer/sequence_diagram.mmd](../../../doc/en/developer/sequence_diagram.mmd).

## Files

| File | Role |
|---|---|
| `script.pm`, `script_custom.pm`, `script_snmp.pm`, `script_simple.pm`, `script_sql.pm`, `script_wsman.pm`, `script_mqtt.pm` | Plugin base classes: one per access method. `script_custom` calls `set_options`/`set_defaults` of a custom mode only when they exist. |
| `mode.pm` | Base class of every mode; empty `disco_format`/`disco_show` to override. |
| `templates/counter.pm` | Base class of modern modes: counter blocks, generated threshold options, output. |
| `templates/hardware.pm` | Base class of multi-component hardware checks (one file per component). |
| `templates/catalog_functions.pm` | Status expression evaluation (`catalog_status_threshold_ng`). |
| `values.pm` | One counter: calculation (`diff`, `per_second`), `output_template` placeholders, perfdata, threshold check, `closure_custom_*` callbacks. |
| `options.pm` | Option parsing and declarative validation in `add_options` (`not_empty`, `type => 'port'`, `redirect`...). Documented in the file's POD. |
| `output.pm` | Exit code, short and long output, perfdata, `option_exit`. |
| `perfdata.pm` | Threshold syntax and evaluation. |
| `misc.pm` | Helpers (`is_excluded`, `is_empty`, `json_decode`, `change_seconds`...). `@EXPORT_OK` lists the importable ones. |
| `constants.pm` | Counter types and kinds, `NO_VALUE()`, `BUFFER_CREATION()`... |
| `http.pm`, `backend/http/` | HTTP client; backends `lwp` (default) and `curl`. |
| `snmp.pm` | SNMP client (`get_table`, `get_leef`, `load`...). `--snmp-version` defaults to `1`. |
| `ssh.pm`, `backend/ssh/` | SSH client; backends `sshcli`, `plink`, `libssh`. |
| `dbi.pm`, `wsman.pm`, `mqtt.pm`, `nrpe.pm` | Other protocol clients. |
| `statefile.pm` | Cache between runs (deltas, tokens, index caches). |
| `passwordmgr/` | Password managers (`--pass-manager`). |
| `alternative/` | Option parser used inside fatpacked scripts. |

## Guides

- [Counter template](../../../doc/perl/guide/counter-template.md): how `templates/counter.pm` and `values.pm` evaluate a mode.
- [Hardware template](../../../doc/perl/guide/hardware-template.md): how `templates/hardware.pm` runs the components.
- [Metrics](../../../doc/perl/guide/metrics.md): how `output.pm` names the perfdata.
- [Discovery](../../../doc/perl/guide/discovery.md): how the base classes call `disco_format` and `disco_show`.
- [Options and filters](../../../doc/perl/guide/options-and-filters.md): how `options.pm` validates and `is_excluded` filters.
- [SNMP](../../../doc/perl/guide/snmp.md): how a mode reads data with `snmp.pm`.
- [HTTP API](../../../doc/perl/guide/http-api.md): how a custom mode uses `http.pm` and its backends.
- [Command line](../../../doc/perl/guide/command-line.md): how a custom mode uses `misc::execute`, `ssh.pm` and its backends.

## Rules

- Every plugin package embeds a fixed list of these files by default; any other file used must be listed in the package's `files` (see [packaging](../../../packaging/ARCHITECTURE.md)).
- A change here affects every plugin: add a unit test under `tests/centreon/plugins/`.
- `templates/counter.pm` does not validate counter keys: a misspelled key is ignored without error. Enforced in review only.

## Diagnostics

- `--list-counters --verbose`: prints the counters of a `templates::counter` mode as JSON and exits before connecting. Mandatory options of the custom mode must still be set (any value).
- `--debug`, `--verbose`: protocol traces and long output.

## Tests

| Suite | Path |
|---|---|
| Unit (`yath`) | `tests/centreon/plugins/` |

Command: [Verification](../../../AGENTS.md#verification).
