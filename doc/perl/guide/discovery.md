# Discovery

How a plugin lists what can be monitored, for whoever adds or reviews a discovery: service discovery inside a mode (`--disco-format`, `--disco-show`), and host discovery in a `discovery` mode. The calls are made by the plugin base classes (`script_custom.pm`, `script_snmp.pm`...) and printed by [`output.pm`](../../../src/centreon/plugins/output.pm); where discovery lives is fixed in [src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#a-new-mode). Terms: [glossary](../glossary.md#discovery).

## Rules

### Service discovery

- A mode that checks objects a user wants as separate services (disks, jobs, interfaces) carries their discovery. A mode of global indicators has none.
- The base class calls the mode's `disco_format` or `disco_show` instead of `run`; `centreon::plugins::mode` defines both empty. `--disco-format` is answered before any connection; `--disco-show` gets the same `custom`, `snmp` or `sql` object as `run`, after `check_options`.
- `disco_format` declares the attributes, inline: `$self->{output}->add_disco_format(elements => ['name', 'type', 'status'])`.
- `disco_show` calls the mode's own `manage_selection` (the mode filters apply, no second collection), then one `add_disco_entry(name => ..., type => ..., status => ...)` per instance, every declared attribute present (`''` when unknown).
- One attribute identifies the service on its own: the discovery rule of the Plugin Pack builds the service command from attribute values only, passed to an anchored filter of the mode. It is `name` when names are unique and free of regexp metacharacters (`--include-name='^<name>$'`). Otherwise, a stable id given by the product (`--include-id='^<id>$'`), the context (parent, group) staying in separate attributes that the Plugin Pack uses in the service name only. Without a stable id, one flat name that includes the parent (`controller-1-nvme0n1`).
- An empty selection is not an error during discovery: guard the `option_exit` with `!$self->{output}->is_disco_show()` ([counter template](counter-template.md#empty-selection)). `manage_selection` may also widen its default selection when `is_disco_show()` (ref [veeam vone jobs](../../../src/apps/backup/veeam/vone/restapi/mode/jobs.pm)).
- The POD of the mode says it, right under the description line: `This mode also supports service discovery (C<--disco-format>, C<--disco-show>).`
- A hardware template mode delegates to an optional `disco_show` per component ([hardware template](hardware-template.md#the-mode)).

### Legacy `list-*` modes

Many plugins still expose discovery through separate `list-<objects>` modes. The Plugin Packs call them in their discovery rules, so they stay. They are not a model: a new object gets its discovery in its checking mode.

### Host discovery

- A mode named `discovery`, inheriting `centreon::plugins::mode`, with its own `run`.
- It prints one JSON document: `start_time`, `end_time`, `duration`, `discovered_items` and `results`, an array with one hash per host. Values are scalars, flat arrays, or arrays of hashes (tags).
- Every host carries the same keys, with stable names: the Plugin Pack maps them to host name, address and templates.
- Options: `--prettify`, plus what the request needs. No `--include-*`/`--exclude-*`: the host discovery job of Centreon filters the results.
- Output through `json_encode` from `misc.pm`, then `output_add(short_msg => $json)` and `display(nolabel => 1, force_ignore_perfdata => 1)`, so that only the JSON is printed (ref [zscaler ztb discovery](../../../src/cloud/zscaler/ztb/restapi/mode/discovery.pm)).

## Output

- `--disco-format`: XML by default (`--output-json` for JSON), one `<element>` per attribute.
- `--disco-show`: one `<label>` per entry, attributes sorted by name, control characters encoded. Exit code OK.
- Tests: discovery cases use the `... Without Connector ...` keywords, the expected XML written on one line ([tests/ARCHITECTURE.md](../../../tests/ARCHITECTURE.md)).

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| Discovery returns UNKNOWN on an empty selection | `option_exit` in `manage_selection` not guarded by `is_disco_show()` | Add the guard. |
| A discovered service checks nothing, or several objects | The attribute passed to the filter is not unique, or the filter is not anchored | Filter on a unique attribute (a stable id, or a flat name); anchor the rule's filter (`^...$`). |
| A discovered service lacks an attribute used by the rule | `add_disco_entry` called without that key | Pass every declared attribute. |
| Discovery and check disagree on the instances | `disco_show` collects the data itself | Call `manage_selection`. |
| Host discovery output starts with `OK: ` and carries perfdata | Output written with `display()` defaults | `display(nolabel => 1, force_ignore_perfdata => 1)`. |

## Reference implementations

- Service discovery: [veeam vbr jobs](../../../src/apps/backup/veeam/vbr/restapi/mode/jobs.pm) (API), [f5os disks](../../../src/os/f5os/snmp/mode/disks.pm) (SNMP, flat name of an object under a parent).
- Host discovery: [zscaler ztb discovery](../../../src/cloud/zscaler/ztb/restapi/mode/discovery.pm).
