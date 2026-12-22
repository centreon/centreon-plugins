# SNMP

How a plugin reads SNMP data, for whoever writes or reviews an SNMP plugin or mode. The client is [`snmp.pm`](../../../src/centreon/plugins/snmp.pm), created and connected by [`script_snmp.pm`](../../../src/centreon/plugins/script_snmp.pm), which passes it to the mode as `$options{snmp}`. Terms: [glossary](../glossary.md).

## Rules

### Plugin

- `plugin.pm` inherits `centreon::plugins::script_snmp`, which provides every SNMP option (`--hostname`, `--snmp-version`, `--snmp-community`, v3 options, timeouts). A mode declares none of them.
- A device that implements a standard MIB (HOST-RESOURCES, IF-MIB, UCD) uses the modes of `snmp_standard::mode::*` in its `modes` table instead of new code. Each one used is listed in `files` of `pkg.json`.
- Those standard modes publish legacy perfdata. A new plugin passes `force_new_perfdata => 1` to each of them in `$self->{modes_options}`, keyed by the mode name of the `modes` table (`'cpu-detailed'`, not the file name).

### Reading

| The OIDs are... | Method |
|---|---|
| scalars (`.0`) | `get_leef(oids => [...], nothing_quit => 1)` |
| a table, all useful rows | `get_table(oid => ...)`, or `get_multiple_table(oids => [{ oid => ... }, ...])` for several columns or tables |
| a large table filtered by name | index cache, then `load(oids => [...], instances => [...])` and `get_leef()` on the kept instances only |

- Columns are read into a `$mapping` (`name => { oid => '...', map => $map_status }`) and decoded per instance with `map_instance(mapping => $mapping, results => $snmp_result, instance => $instance)`. A value missing from `map` becomes `unknown`.
- A key that does not repeat the MIB object name carries it in an end-of-line comment (`role => { oid => '...' }, # eipSdsMemberRole`): the one comment the repo expects on a mapping.
- `get_multiple_table` with `start` and `end` reads only the needed columns of an entry: from the first wanted column to the last.
- Counter or gauge is decided by the MIB, not the OID name: the `SYNTAX` (`Counter32`/`Counter64` cumulative, `Gauge32`/`Integer32` instantaneous) and its `DESCRIPTION`, which can contradict it. Cite it in the review. Cumulative values need `diff` or `per_second` ([counter template](counter-template.md#deltas-diff-per_second)).
- A mode that reads a `Counter64` refuses SNMPv1, which cannot carry it: `option_exit(short_msg => 'Need to use SNMP v2c or v3.')` when `$options{snmp}->is_snmpv1()`.

### Index cache

For a table of hundreds of rows that filters reduce a lot (interfaces, ports): a statefile keeps the instances (index to name), the filters apply to it, and only the kept instances are read.

- The mode declares `--reload-cache-time` (minutes, default `180`) and `--show-cache` itself: no parent class provides them.
- Statefile names have no `cache_` prefix in new code: `'<product>_' . $self->{mode} . '_index_' . $snmp->get_hostname() . '_' . $snmp->get_port()`. The counter `cache_name` follows the same scheme without `_index`.
- An empty selection ends with `No <objects> found. Please check filters or cache data using --show-cache`.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| Timeout or empty values on a v2c agent | `--snmp-version` defaults to `1` | Pass `--snmp-version=2c`; the pack sets it. |
| `No data!` with a composite index | `load(instances => ...)` keeps only the last number of each instance (`instance_regexp` defaults to `(\d+)$`) | `instance_regexp => '^(.*)$'`. |
| A value is `undef` without any error | `get_leef` returns every requested OID, absent ones with `undef` | Test `defined` before use. |
| A column is missing from `get_multiple_table` | Two entries with the same `oid` overwrite each other | One entry per OID. |
| `nothing_quit` has no effect | Passed to `load`, which ignores it | Pass it to `get_leef`. |
| `modes_options` has no effect | Keyed by the file name (`cpudetailed`) instead of the mode name | Use the key of the `modes` table. |
| `--show-cache` prints nothing | `option_exit(long_msg => ...)` drops `long_msg` | `add_option_msg(long_msg => ...)`, then `option_exit()`. |
| An instance gets the values of another one | Composite index (address, length-prefixed string) matched by a regexp with unescaped dots: `1.4.192.168.1.1` matches `1.4.192.168.111.1.5` | `/^\Q$instance\E\./`. |
| Works with `--snmp-cache-file`, not on a real agent, or the reverse | In cache mode, a `start`/`end` range returns only the subtree of `start`, the first column | Test with snmpsim ([tests](../../../tests/README.md)). |

## Reference implementations

- Plugin reusing standard modes with `modes_options`: [`network/waystream/snmp/plugin.pm`](../../../src/network/waystream/snmp/plugin.pm).
- Index cache, composite index, `per_second` on `Counter64`, SNMPv1 refused, discovery: [`os/f5os/snmp/mode/disks.pm`](../../../src/os/f5os/snmp/mode/disks.pm).
- Small table with `get_table`: [`network/waystream/snmp/mode/memory.pm`](../../../src/network/waystream/snmp/mode/memory.pm).
