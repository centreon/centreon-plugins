# src architecture (plugins)

How a plugin is laid out, what a new mode must look like, and the code rules reviewers apply. Read it before planning or changing a plugin, a mode, a custom mode or shared vendor code. The framework itself is described in [src/centreon/plugins/ARCHITECTURE.md](centreon/plugins/ARCHITECTURE.md). Terms: [glossary](../doc/perl/glossary.md).

## Layout

| Path | Content |
|---|---|
| `src/<domain>/<vendor>/<product>/<protocol>/plugin.pm` | Plugin entry point. Domains: `apps`, `cloud`, `database`, `hardware`, `network`, `notification`, `os`, `storage`... Protocol: `snmp`, `restapi`, `api`, `local`, `ssh`, `wsman`, `jmx`... The product level is omitted when the vendor has a single monitored product. |
| `.../mode/<mode>.pm` | One file per mode. CLI name in kebab-case (`storage-pools`), file name without dash (`storagepools.pm`). |
| `.../custom/<access>.pm` | Access backend (`api.pm`, `cli.pm`...) of a `script_custom` plugin. |
| `src/centreon/common/<vendor or technology>/` | Code shared by several plugins. Look here before writing vendor code; create a folder only for two real consumers. |
| `src/snmp_standard/mode/` | Generic SNMP modes (cpu, memory, storage, interfaces, uptime...), reused through the `modes` table of a plugin. |

The same product on another protocol is a sibling plugin (`.../snmp/` next to `.../restapi/`), never extra modes in the existing one. Shared code is used by every plugin that lists it: search the module in `src/**/plugin.pm` to find all of them.

## A new mode

- Inherits `centreon::plugins::templates::counter`, with a `nlabel` on every metric counter.
- `force_new_perfdata => 1` in `new`, whatever the base class (hardware template included).
- Status counters: `type => COUNTER_KIND_TEXT`, `closure_custom_threshold_check => \&catalog_status_threshold_ng`, no `nlabel`, no perfdata.
- Service discovery lives in the mode of the object (`disco_format`, `disco_show` reusing `manage_selection`), never in a separate `list-*` mode. The mode is named after the object (`jobs`, `disks`).
- Instance filters: `--include-<attribute>` / `--exclude-<attribute>` through `is_excluded`. `--filter-counters` comes from the template: do not declare or document it.
- Mandatory options and formats are validated in `add_options` (`not_empty`, `type => 'port'`, `type => 'protocol_http'`...), not in `check_options`.
- Errors exit through `$self->{output}->option_exit(short_msg => '...')`, in one call. `add_option_msg` followed by `option_exit()` only for a `long_msg`.

## A custom mode (HTTP API)

- Structure, HTTP client, authentication and pagination: [HTTP API](../doc/perl/guide/http-api.md).
- Several custom modes of one plugin (`api.pm`, `cli.pm`) expose the same methods with the same signatures, so one mode supports each `--custommode`.

## Code rules

- License header on every created or modified `.pm`: `Copyright <current year>-Present Centreon (http://www.centreon.com/)`. Enforced by the pre-commit hook, on the whole file: touching an old file brings it to the current checks (header, constants, `md5_hex`, POD spelling).
- `use strict; use warnings;` in every file. Spaces only, indentation of 4. `else` / `elsif` on the line of the closing brace.
- Multi-line `&&`, `||` and `.` start the next line, on new and touched lines only; do not reformat a whole file.
- Constants from `constants.pm` instead of numbers (partly enforced by the hook). `sha256_hex` instead of `md5_hex` (enforced).
- Helpers from `centreon::plugins::misc` imported by name (`use centreon::plugins::misc qw(is_excluded is_empty);`) and called without prefix; `is_empty` / `is_not_empty` instead of hand-written `defined($x) && $x ne ''`.
- In `set_counters`: `=>` not aligned, counters opened inline (`{ label => ..., nlabel => ..., set => {`), one perfdata per line. Elsewhere (`add_options`, OID mappings, multi-key calls): `=>` aligned. Enforced in review only.
- Code taken from another PR, a colleague or an existing mode follows the same rules as new code.
- Comments in English, only for non-obvious parts. A MIB object name as end-of-line comment of a SNMP mapping key is expected when the key differs from it.
- Every option, mode and threshold is documented in the POD (`--help`), in English. Thresholds are listed one by one (`--warning-<label>`, `--critical-<label>`); `--warning-*` is refused by the hook.

## Compatibility

Renaming a metric, a `nlabel`, a label, an instance, an option or a mode, adding `force_new_perfdata` to an existing mode, or changing a default breaks deployed services (graph history, Plugin Pack macros). Avoid it; otherwise tick "Breaking change" in the PR and describe the impact. Existing modes without `force_new_perfdata` publish legacy names (`label` plus `_<instance>`) on purpose, for that reason: they are not a model for new code, and are not converted in passing. How to change without breaking: [compatibility](../doc/perl/guide/compatibility.md).

## Guides

- [Counter template](../doc/perl/guide/counter-template.md): blocks, counters, threshold options, deltas.
- [Hardware template](../doc/perl/guide/hardware-template.md): components, status tables, numeric thresholds.
- [Metrics](../doc/perl/guide/metrics.md): `nlabel` names, units, instances.
- [Discovery](../doc/perl/guide/discovery.md): service discovery in the mode, host discovery mode.
- [Options and filters](../doc/perl/guide/options-and-filters.md): declaration, declarative validation, `--include-*`/`--exclude-*`.
- [Help (POD)](../doc/perl/guide/help-pod.md): structure and wording of the help, spellcheck.
- [Compatibility](../doc/perl/guide/compatibility.md): changing a released plugin, shared code, breaking changes.
- [SNMP](../doc/perl/guide/snmp.md): standard modes, reading methods, index cache.
- [HTTP API](../doc/perl/guide/http-api.md): custom mode, authentication, pagination.
- [Command line](../doc/perl/guide/command-line.md): local or SSH custom mode, SSH backends, output parsing.
- [New plugin](../doc/perl/guide/new-plugin.md): steps, base class, split into modes.
- [Review idioms](../doc/perl/guide/review-idioms.md): historic forms to avoid in new code, check before pushing.

## Reference implementations

| Logic | File |
|---|---|
| HTTP API plugin | [`cloud/zscaler/ztb/restapi/plugin.pm`](cloud/zscaler/ztb/restapi/plugin.pm) |
| Custom API with declarative options, token cache, pagination | [`apps/backup/veeam/vbr/restapi/custom/api.pm`](apps/backup/veeam/vbr/restapi/custom/api.pm) |
| Simple global mode | [`cloud/zscaler/ztb/restapi/mode/gatewaycpu.pm`](cloud/zscaler/ztb/restapi/mode/gatewaycpu.pm) |
| Instances with status, metrics, filters, discovery | [`apps/backup/veeam/vbr/restapi/mode/jobs.pm`](apps/backup/veeam/vbr/restapi/mode/jobs.pm) |
| Rates computed from the previous run (`closure_custom_calc` on statefile data) | [`cloud/zscaler/ztb/restapi/mode/gatewayinterfaces.pm`](cloud/zscaler/ztb/restapi/mode/gatewayinterfaces.pm) |
| SNMP plugin reusing `snmp_standard` modes | [`network/waystream/snmp/plugin.pm`](network/waystream/snmp/plugin.pm) |
| SNMP table with index cache, discovery, `per_second` | [`os/f5os/snmp/mode/disks.pm`](os/f5os/snmp/mode/disks.pm) |
| Hardware template | [`network/waystream/snmp/mode/hardware.pm`](network/waystream/snmp/mode/hardware.pm) |
| Several custom modes, same interface | [`cloud/kubernetes/custom/api.pm`](cloud/kubernetes/custom/api.pm), [`cloud/kubernetes/custom/kubectl.pm`](cloud/kubernetes/custom/kubectl.pm) |

## Tests and packaging

- Every new or changed mode has a Robot test: [tests/ARCHITECTURE.md](../tests/ARCHITECTURE.md).
- A new plugin has a packaging folder; a plugin using shared code lists it in `files`: [packaging/ARCHITECTURE.md](../packaging/ARCHITECTURE.md).
