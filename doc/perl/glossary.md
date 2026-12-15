# Glossary

The terms of the Perl plugins, for anyone reading or writing the code and its documentation. Use them when naming code and when writing docs. One line per term, with the file where it lives or the document that details it.

## Execution

| Term | Definition | Source |
|---|---|---|
| Plugin | A `plugin.pm` that declares the modes available for one product on one access method (`network::waystream::snmp::plugin`). Packaged alone as one script. | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#layout) |
| Mode | One check of a plugin, selected with `--mode`; one `.pm` under `mode/`. | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#a-new-mode) |
| Base class | The `script_*` class a plugin inherits; it sets how the mode reaches the monitored system (`script_custom`, `script_snmp`, `script_simple`, `script_sql`, `script_wsman`). | [framework](../../src/centreon/plugins/ARCHITECTURE.md#files) |
| Custom mode | Access backend of a `script_custom` plugin (`custom/api.pm`, `custom/cli.pm`), selected with `--custommode`, passed to the mode as `custom`. | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#a-custom-mode-http-api) |
| Shared code | Code used by several plugins: `src/centreon/common/` (by vendor or technology) and `src/snmp_standard/mode/` (generic SNMP modes). | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#layout) |
| POD | The documentation block at the end of each `.pm`, printed by `--help`. | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#code-rules) |
| Password manager | Module that resolves credentials at run time (`--pass-manager`): environment, file, KeePass, HashiCorp Vault, Centreon Vault, TeamPass. | [`passwordmgr/`](../../src/centreon/plugins/passwordmgr/) |

## Counters and output

| Term | Definition | Source |
|---|---|---|
| Counter template | `centreon::plugins::templates::counter`, base class of modern modes: blocks of counters filled by `manage_selection`. | [`templates/counter.pm`](../../src/centreon/plugins/templates/counter.pm) |
| Hardware template | `centreon::plugins::templates::hardware`, base class of checks over several hardware components (fans, power supplies, sensors). | [`templates/hardware.pm`](../../src/centreon/plugins/templates/hardware.pm) |
| Component | One kind of hardware element checked by a hardware template mode; one file under `mode/components/`. | [`templates/hardware.pm`](../../src/centreon/plugins/templates/hardware.pm) |
| Status table | `thresholds` of a hardware template mode: per label, an ordered list of regexps mapping a component state to a status; `--threshold-overload` overrides it. | [hardware template](guide/hardware-template.md#status-tables) |
| Block | A group of counters in `maps_counters_type`: global (`COUNTER_TYPE_GLOBAL`), per instance (`COUNTER_TYPE_INSTANCE`), or instances with sub-blocks (`COUNTER_TYPE_MULTIPLE`). | [`constants.pm`](../../src/centreon/plugins/constants.pm) |
| Instance | One monitored object of a block (a disk, a job, an interface), named in the output and in its perfdata. | [`templates/counter.pm`](../../src/centreon/plugins/templates/counter.pm) |
| Counter | One value of a block, with its output template, thresholds and perfdata. | [`values.pm`](../../src/centreon/plugins/values.pm) |
| Status counter | Counter of kind `COUNTER_KIND_TEXT` evaluated by an expression (`%{status} eq "failed"`); no perfdata. | [`templates/catalog_functions.pm`](../../src/centreon/plugins/templates/catalog_functions.pm) |
| Label | Kebab-case name of a counter, used in its threshold options (`--warning-<label>`) and in `--filter-counters`. | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#a-new-mode) |
| nlabel | Dotted lowercase metric name ending with the unit (`disk.space.usage.bytes`), published when `force_new_perfdata` is set. | [src/ARCHITECTURE.md](../../src/ARCHITECTURE.md#a-new-mode) |
| Sub-instance | Second level of an instance, for an object with counters under a parent: `<instance>~<sub-instance>#<nlabel>`. | [metrics](guide/metrics.md#instances) |
| New perfdata format | Perfdata named by `nlabel`, switched on by `force_new_perfdata => 1` in the mode's `new`; without it, the legacy `label` plus `_<instance>`. | [metrics](guide/metrics.md#new-format) |
| Perfdata | Performance data appended to the output: `'<instance>#<nlabel>'=<value><unit>;<warning>;<critical>;<min>;<max>`. | [`output.pm`](../../src/centreon/plugins/output.pm) |
| Threshold | Range that turns a value into WARNING or CRITICAL (`10`, `10:`, `~:10`, `@10:20`); a default threshold is set in the counter (`critical_default`). | [`perfdata.pm`](../../src/centreon/plugins/perfdata.pm) |
| `diff`, `per_second` | Counter computed from the previous run: the difference, or the difference divided by the elapsed time. Needs a statefile. | [`values.pm`](../../src/centreon/plugins/values.pm) |
| Statefile | File (or Redis key) that keeps data between two runs: previous values, API tokens, index caches. | [`statefile.pm`](../../src/centreon/plugins/statefile.pm) |
| Index cache | Statefile that keeps the list of SNMP instances (index to name), reloaded after `--reload-cache-time` minutes. | [SNMP](guide/snmp.md#index-cache) |
| Mapping | Hash of a mode that names the columns of an SNMP table (`name => { oid => ..., map => ... }`), decoded per instance by `map_instance`. | [SNMP](guide/snmp.md#reading) |

## Discovery

| Term | Definition | Source |
|---|---|---|
| Host discovery | A `discovery` mode that lists the hosts reachable through one access point (a cloud account, a cluster, a network range), as JSON, for creating them in the monitoring. | [`cloud/kubernetes/mode/discovery.pm`](../../src/cloud/kubernetes/mode/discovery.pm) |
| Service discovery | `--disco-format` / `--disco-show` of a mode: lists its instances and their attributes, for creating one service per instance. | [`mode.pm`](../../src/centreon/plugins/mode.pm) |

## Tests

| Term | Definition | Source |
|---|---|---|
| Robot suite | A `.robot` file under `tests/` that runs a mode and compares its exact output. | [tests/ARCHITECTURE.md](../../tests/ARCHITECTURE.md#robot-files) |
| Mock | Simulated system answering a test: snmpsim serving a `.snmpwalk` file, or Mockoon serving a `.mockoon.json` file. | [tests/ARCHITECTURE.md](../../tests/ARCHITECTURE.md#mocks) |
| Walk | Dump of an SNMP agent (`.snmpwalk`), reduced and anonymized for tests. | [tests/ARCHITECTURE.md](../../tests/ARCHITECTURE.md#mocks) |
| Stopwords | `tests/resources/spellcheck/stopwords.txt`: words the POD spellcheck accepts besides the English dictionary (product names, acronyms). | [help (POD)](guide/help-pod.md#spellcheck) |
| `notauto` | Robot tag of a test that needs real infrastructure; excluded by the CI. | [tests/ARCHITECTURE.md](../../tests/ARCHITECTURE.md#robot-files) |
| Centreon Connector | Persistent process that runs many plugin calls without reloading Perl; used by the tests against a packaged plugin. Not the product connector. | [`tests/resources/connector.py`](../../tests/resources/connector.py) |

## Packaging

| Term | Definition | Source |
|---|---|---|
| Connector | A monitored product as delivered to users: the plugin package, its Plugin Pack and their documentation, named after the packaging folder. Not the Centreon Connector process. | [packaging/ARCHITECTURE.md](../../packaging/ARCHITECTURE.md#a-package-folder) |
| Packaging folder | `packaging/centreon-plugin-<Category>-<Vendor>-<Product>-<Protocol>/`: the definition of one package. | [packaging/ARCHITECTURE.md](../../packaging/ARCHITECTURE.md#naming) |
| `files` | List in `pkg.json` of the `src/` paths embedded in the package; also selects the tests the CI runs. | [packaging/ARCHITECTURE.md](../../packaging/ARCHITECTURE.md#files-is-the-only-source-of-truth) |
| Fatpack | The single packaged script built from `files` and the framework's common files. | [packaging/ARCHITECTURE.md](../../packaging/ARCHITECTURE.md#build) |
| Breaking change | A change that alters a deployed service: a renamed option, metric or instance, a new default. Ticked in the PR template. | [compatibility](guide/compatibility.md) |
| Plugin Pack | Monitoring configuration (commands, service and host templates, discovery rules) built on a plugin, maintained outside this repository. | [packaging/ARCHITECTURE.md](../../packaging/ARCHITECTURE.md#a-package-folder) |
