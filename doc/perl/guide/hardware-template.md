# Hardware template

How a mode built on `centreon::plugins::templates::hardware` works, for whoever writes or reviews one: the mode and its components, the status tables, the numeric thresholds, and what fails without an error. The keys are defined in [`templates/hardware.pm`](../../../src/centreon/plugins/templates/hardware.pm); the rules every new mode follows are in [src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#a-new-mode). Terms: [glossary](../glossary.md). Metric names and units: [metrics](metrics.md).

## Rules

### The mode

- The mode inherits `centreon::plugins::templates::hardware` and defines `set_system`, called by `new` before option parsing. It sets `components_path`, `components_module` (one name per component file), `thresholds`, and the hooks.
- `cb_hook2` names the method that collects the data, once for all components: it receives the run options (`snmp`, `custom`) and stores the result in `$self`. The other hooks run before the loads (`cb_hook1`), after the checks (`cb_hook3`) and after the output (`cb_hook4`).
- `run` order: `cb_hook1`, then `load` of each component matching `--component`, `cb_hook2`, `check` of each matching component, `cb_hook3`, the summary, `cb_hook4`. `--disco-show` stops after `cb_hook2` and calls the `disco_show` of the components that define one.
- `new` passes `force_new_perfdata => 1` to `SUPER::new`, as any new mode; older hardware modes without it publish legacy names on purpose. Other flags remove generic options: `no_absent => 1` when the device never reports a missing element (most modes), `no_performance => 1` when no component has a numeric value. `no_load_components => 1` only when all components are packages of the mode file itself.
- `regexp_threshold_numeric_check_section_option` lists the sections accepted by `--warning` and `--critical`, as an anchored regexp.

### Components

- One file per component in `components_path`, package `<components_path>::<name>`, with `load` and `check`. They are functions called with the mode as `$self`, not methods of their own object.
- `load` pushes the SNMP tables to fetch into `$self->{request}`, which the `cb_hook2` method reads. When the hook fetches everything by itself, `load` stays empty (`sub load {}`), or the mode sets `components_exec_load => 0`.
- `check` starts with `$self->{components}->{<name>} = { name => '<plural label>', total => 0, skip => 0 }`, keyed by the name listed in `components_module`, then `return if ($self->check_filter(section => '<name>'))`.
- Per instance: `next if ($self->check_filter(section => '<name>', instance => $instance))`, then `total++`, a `long_msg` with every value read, and a `short_msg` only when the status is not OK.
- The instance is stable and unique within the section (prefix it with the parent: shelf, enclosure, slot). Pass `name => $name` to `check_filter` and `get_severity` too, so `--add-name-instance` can filter on it.
- An element reported as not present: `next if ($state =~ /notPresent/i && $self->absent_problem(section => '<name>', instance => $instance))`. It counts as skipped, and as CRITICAL when listed in `--absent-problem`.

### Status tables

- `thresholds` maps a label to an ordered list of `[regexp, status]`. `get_severity(label => ..., section => ..., instance => ..., value => $state)` returns the status of the first matching regexp, case-insensitive; the label defaults to the section, so components sharing one vocabulary share one label (`default`).
- `--threshold-overload` (`section,[instance,]status,regexp`) is tried before the table.
- A state matching no regexp gives UNKNOWN: end the list with a catch-all (`['.*', 'CRITICAL']`) when the vendor list is open.

### Numeric values

- `get_severity_numeric(section => ..., instance => ..., value => ...)` applies `--warning` and `--critical` (`section,instance-regexp,threshold`) and returns `($exit, $warn, $crit, $checked)`.
- When `$checked` is 0 and the device publishes its own thresholds, use them (ref [raritan sensor](../../../src/hardware/pdu/raritan/snmp/mode/components/sensor.pm)).
- `perfdata_add` takes the `nlabel`, the `unit`, `instances` (a list for nested instances) and the `$warn`/`$crit` returned above.

### Help

The template POD has no option section: the mode POD documents each generic option it keeps, with the component names for `--component` and the sections for `--warning`/`--critical` (ref [waystream](../../../src/network/waystream/snmp/mode/hardware.pm)).

## Output

- All OK: `All <n> components are ok [<total>/<total+skip> <name>, ...].`, with one `hardware.<component>.count` metric per component.
- Otherwise each non-OK instance writes its own `short_msg`; `--warning-count-<component>` and `--critical-count-<component>` alert on the number of instances checked.
- Nothing checked: `No components are checked.`, with the status of `--no-component` (default `critical`).
- `--verbose` shows the `long_msg` lines, one per instance plus the header line written by each `check`.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| UNKNOWN on a state the device reports as normal | The state matches no regexp of the table. | Add the state, or end the table with a catch-all. |
| `notOk` reported OK | Unanchored `['ok', 'OK']` matches inside the word, first match wins. | Anchor (`'^ok$'`) or order the entries. |
| `Wrong warning option` on `--warning=fan,.*,3000` | `fan` is not in `regexp_threshold_numeric_check_section_option`. | Add the section to the regexp. |
| `Cannot find component` | `--component` matches no name of `components_module`. | Fix the value; list the names in the POD. |
| `Can't use an undefined value as a subroutine reference` | The file has no `load` and `components_exec_load` is 1. | Add `sub load {}`. |
| A component missing from the summary and from the count metrics | `check` returns before it sets `$self->{components}->{<name>}`. | Set the entry first, then call `check_filter`. |
| Two instances share one metric | The instance is the index within its parent only. | Prefix it with the parent. |
| `--add-name-instance` has no effect | The calls do not pass `name`. | Pass `name` to `check_filter` and `get_severity`. |

## Reference implementations

- [waystream](../../../src/network/waystream/snmp/mode/hardware.pm) and its `components/`: SNMP, `load` pushes the tables, numeric sections.
- [veritas nba](../../../src/storage/veritas/nba/ssh/mode/hardware.pm) and its `components/`: CLI output parsed by each component, `sub load {}`, nested `instances`.
- [paloalto api](../../../src/network/paloalto/api/mode/environment.pm): API, `components_exec_load => 0`, data structured by the hook.
