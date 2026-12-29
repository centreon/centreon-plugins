# Counter template

How a mode built on `centreon::plugins::templates::counter` works, for whoever writes or reviews one: the order of the calls, the blocks and counters, the generated threshold options, deltas, and what fails without an error. The keys are defined in [`templates/counter.pm`](../../../src/centreon/plugins/templates/counter.pm) and [`values.pm`](../../../src/centreon/plugins/values.pm); the rules every new mode follows are in [src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#a-new-mode). Terms: [glossary](../glossary.md). Metric names and units: [metrics](metrics.md).

## Rules

### Order of the calls

- `new` → `SUPER::new` creates the statefile when `statefile => 1`, calls `set_counters`, then generates the threshold options. Options are not parsed yet: the structure of the counters cannot depend on an option.
- A `check_options` override calls `$self->SUPER::check_options(%options)`. An old threshold option kept for compatibility is copied to the new one before that call.
- `run` calls `manage_selection`, reads the statefile when `$self->{cache_name}` is set, evaluates the blocks in the order of `maps_counters_type`, writes the statefile, then the output.
- With `--disco-format` or `--disco-show`, `run` is not called: `disco_show` calls `manage_selection` itself.

### Blocks and counters

- Block types and counter kinds come from `use centreon::plugins::constants qw(:counters :values);`, never as numbers.
- The `name` of a block is also the attribute that `manage_selection` fills: a hash for `COUNTER_TYPE_GLOBAL`, a hash of instances keyed by a stable id for `COUNTER_TYPE_INSTANCE`. In `COUNTER_TYPE_MULTIPLE`, each group of a parent sees only its own hash: repeat `name` in each.
- The block name never reuses an attribute of the mode (`output`, `perfdata`, `option_results`, `mode`).
- The first entry of `key_values` is the value that is displayed, checked and published; the next ones are context (placeholders, `max`, status variables). Every key exists in the instance hash.
- A key whose value is `undef` skips the whole counter (`NO_VALUE`), metric included: set a nullable context field to `''` in `manage_selection`.
- Placeholders are `%{snake_case}`; a literal `%` in `output_template` is written `%%`.
- `prefix_output` placeholders are replaced for instance blocks and `COUNTER_TYPE_MULTIPLE` only; a global block uses `cb_prefix_output` for a dynamic prefix.
- `closure_custom_calc` returns `0`. Compute in `manage_selection` and expose the result as a key when possible.
- In a closure, `$self` is the counter object: the mode's options are in `$self->{instance_mode}->{option_results}`.

### Threshold options

- With `force_new_perfdata => 1` and a `nlabel`, the real option is built on the `nlabel` (dots become dashes), prefixed by `instance-` in an instance block or `COUNTER_MULTIPLE_INSTANCE`, `subinstance-` in `COUNTER_MULTIPLE_SUBINSTANCE`. `--<threshold>-<label>` is an alias of it, and is the name documented in the POD.
- `*_default` values apply to the real option. Two counters never share a `label`: their aliases would collide.
- A status counter reads its options by `label` (`catalog_status_threshold_ng`). With a `nlabel`, the value is stored under the real name and the status is never evaluated: hence no `nlabel` on a status counter.
- Numeric syntax ([`misc.pm`](../../../src/centreon/plugins/misc.pm) `parse_threshold`): `N` alerts outside `0..N`, `N:` below `N`, `~:N` above `N`, `M:N` outside `M..N`, `@M:N` inside it. A bound may carry a byte or bit multiple (`10GB`, `100Mb`). Critical is checked first, then warning, then unknown.
- Default thresholds: a status counter gets a `critical_default` (`%{status} =~ /failed/i`), and a `warning_default` when the product has a degraded state. A metric gets none, unless the product documents a limit. `-detected` gets `unknown_default => '@0'` (see Empty selection).
- Status values come from the product reference (API documentation, MIB), not only from sample data. A missing, empty or undocumented value is shown as `unknown`, with `unknown_default => '%{status} =~ /unknown/'`.

### Deltas: `diff`, `per_second`

- Need `statefile => 1` in `SUPER::new` and `$self->{cache_name}` set in `manage_selection`.
- The statefile is rewritten with the instances of the current run only: `cache_name` includes a hash of the filter options, so that changing a filter keeps the history of each selection. Pattern: [`os/f5os/snmp/mode/disks.pm`](../../../src/os/f5os/snmp/mode/disks.pm).
- Values are stored under `<instance key>_<name>`: the instance key is stable (id, index), not a label that can change.
- First run: no previous value, the counter returns `BUFFER_CREATION`. A value lower than the previous one (reboot, wrap) restarts from 0.

### Empty selection

One of:
- `option_exit(short_msg => 'No <objects> found.')` in `manage_selection`, guarded by `!$self->{output}->is_disco_show()` so that an empty discovery is not UNKNOWN;
- a global counter `<objects>-detected` with `display_ok => 0` and `unknown_default => '@0'`: [`apps/backup/veeam/vone/restapi/mode/jobs.pm`](../../../src/apps/backup/veeam/vone/restapi/mode/jobs.pm).

Otherwise the template prints `No data!` with the `--no-data-status` (UNKNOWN).

## Output

- Short output groups the counters in alert by severity; OK counters show only when everything is OK.
- Instance block: one long-output line per instance. All OK: `message_multiple` when several instances, the instance line when only one. Without `message_multiple`, the OK output is empty.
- The context of an instance goes after its quoted name, in brackets: `Component 'API' [group: Europe]` ([rubrik jobs](../../../src/apps/backup/rubrik/graphql/mode/jobs.pm)). The name keeps the product's value, so that filters match what the product shows, unless discovery needs a flat name ([discovery](discovery.md#rules)).
- Long output shows with `--verbose`. Instances are sorted by hash key as text (`1, 10, 2`) unless `sort_attribute` is set.
- `--list-counters --verbose` prints each counter (label, `nlabel`, unit, bounds) without connecting.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| A key has no effect, no error | Misspelled key (`keys_values`, `perfdata`, `warningd_default`): the template does not validate keys | Robot test of every counter |
| Status never alerts | `nlabel` on the status counter, or no `closure_custom_threshold_check` | See [src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#a-new-mode) |
| `Wrong critical-status threshold` | Status counter without `type => COUNTER_KIND_TEXT` | Set the kind |
| `%{name}` printed as is | `prefix_output` on a global block, or a dash in the placeholder | `cb_prefix_output`; snake_case keys |
| `Buffer creation` on every run | `cache_name` not set, or set after `manage_selection` reads | Set it in `manage_selection` |
| Delta history lost | `cache_name` without the filter options | Hash them into `cache_name` |
| Counter missing from output and perfdata | One of its `key_values` is `undef` | Default it in `manage_selection` |
| Instance perfdata all share one name | `label_extra_instance => 1` missing | See [metrics](metrics.md) |
| Robot case reuses the previous delta | Thresholds are not part of the statefile | Put thresholds in the case that produces the delta |

## Reference implementations

| Pattern | File |
|---|---|
| Global block | [`cloud/zscaler/ztb/restapi/mode/gatewaycpu.pm`](../../../src/cloud/zscaler/ztb/restapi/mode/gatewaycpu.pm) |
| Instances with status, metrics, `-detected` counter | [`apps/backup/veeam/vone/restapi/mode/jobs.pm`](../../../src/apps/backup/veeam/vone/restapi/mode/jobs.pm) |
| `per_second` with statefile and filter hash | [`os/f5os/snmp/mode/disks.pm`](../../../src/os/f5os/snmp/mode/disks.pm) |
| `COUNTER_TYPE_MULTIPLE` with sub-instances, `closure_custom_calc` | [`cloud/zscaler/ztb/restapi/mode/gatewayinterfaces.pm`](../../../src/cloud/zscaler/ztb/restapi/mode/gatewayinterfaces.pm) |
