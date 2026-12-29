# Metrics

How a plugin names and publishes its metrics, for whoever adds or reviews one: the `nlabel` grammar, the units, the instances, and what breaks a graph. The perfdata line is built by `perfdata_add` in [`output.pm`](../../../src/centreon/plugins/output.pm), from the counters by [`values.pm`](../../../src/centreon/plugins/values.pm); which counters carry a `nlabel` is in [src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#a-new-mode). Terms: [glossary](../glossary.md).

## Rules

### Name

- `<object>[.<sub-object>...].<metric>[.<qualifier>].<unit>`: lowercase tokens separated by dots, no underscore, no uppercase, the unit token last (`count` for a number of things). Examples: `disk.space.usage.bytes`, `interface.traffic.in.bitspersecond`, `jobs.detected.count`.
- A compound word stays in one token: `poweredon`, `notrunning`, `signalstrength`.
- The instance is never in the `nlabel`: the framework adds it (see Instances).
- Object in the plural for a global count over a set (`vms.running.count`, `disks.failed.count`), singular for a per-instance metric (`disk.space.usage.bytes`). The number of instances kept by the filters: `<objects>.detected.count`.
- A `nlabel` is fixed text. The only computed part allowed is a unit chosen by an option, appended last: an expiration counter named `certificate.expires` publishes `certificate.expires.days` with `--unit=d` (ref [fortigate certificates](../../../src/network/fortinet/fortigate/restapi/mode/certificates.pm)).
- A typo is frozen once released: renaming a metric breaks its graphs ([compatibility](../../../src/ARCHITECTURE.md#compatibility)).

### Units

| Measure | Last token | `unit` | Bounds |
|---|---|---|---|
| Number of things | `count` | none | `min => 0` |
| Percentage | `percentage` | `%` | `min => 0, max => 100` |
| Storage, memory | `bytes` | `B` | `min => 0`, `max` = total when known |
| Network throughput | `bitspersecond` | `b/s` | `min => 0`, `max` = speed when known |
| Disk throughput | `bytespersecond` | `B/s` | `min => 0` |
| Events per second | `persecond` | none, or `/s` | `min => 0` |
| I/O operations | `iops` | `iops` | `min => 0` |
| Duration | `seconds`, `milliseconds`, `microseconds` | `s`, `ms`, `us` | `min => 0` |
| Temperature | `celsius` | `C` | |
| Electricity | `volt`, `ampere`, `watt` (and `milli...`) | `V`, `A`, `W` (`mV`...) | |
| Fan speed | `rpm` | `rpm` | `min => 0` |
| Signal | `dbm`, `db` | `dBm`, `dB` | |
| Frequency | `hertz` | `Hz` | `min => 0` |

- Publish the base unit: bytes, not the KB or MB returned by the API; bits for network throughput. The human-readable form belongs to the output (`output_change_bytes`, `change_bytes`, `change_seconds`), never to the value.
- `min => 0` whenever the value cannot be negative. In a counter, `max` (and `min`) may name a key of `key_values` (`max => 'total'`), read per instance.
- Forms not to use, though present in old modes: `percent`, `bitpersecond`, `bitsperseconds`, a unit abbreviation as token (`ms`, `sec`).

### Instances

- A metric per instance gets `label_extra_instance => 1` in its counter perfdata; `instance_use => '<key>'` takes the instance from another key than the block key.
- The perfdata label becomes `<instance>#<nlabel>`; a sub-instance `<instance>~<sub-instance>#<nlabel>`, produced by `instances => [$parent, $child]` in `perfdata_add`.
- `~` is only for a real sub-instance (a parent with counters of its own). Otherwise, one flat instance name.
- An instance is unique within the mode output: two instances with the same name give two perfdata with the same label, and the graphs mix them.

### New format

- `force_new_perfdata => 1` in `new` switches the whole output to the `nlabel` names: without it, `perfdata_add` publishes the legacy `label` with `_<instance>` appended, and `--use-new-perfdata` switches at run time. Legacy names in existing modes are expected and kept ([compatibility](../../../src/ARCHITECTURE.md#compatibility)).
- A direct `perfdata_add` call (hardware components, custom perfdata closures) passes `nlabel` and `instances`, never a name built by hand: the format switch then applies to it too.

## Checking

- `--list-counters --verbose` prints label, `nlabel`, unit and bounds of each counter without connecting (counter template only).
- A real run with `--verbose` shows each perfdata as published; compare it with the POD and the Plugin Pack.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| Instance perfdata all share one name | `label_extra_instance => 1` missing | Add it to the counter perfdata. |
| Legacy names (`used_sda1`) in a new mode | `force_new_perfdata => 1` missing in `new` | Add it (new mode only: on an existing mode it renames every metric). |
| A graph jumps by a factor of 1024 or 8 | Value published in KB, MB or bytes per second for a network rate | Convert to the base unit before publishing. |
| A percentage threshold applied to bytes | The threshold option belongs to the bytes counter | One counter per unit: `usage`, `usage-free`, `usage-prct`. |
| Two hardware sensors merged in one graph | Instance unique only within its parent | Prefix it with the parent, or use `instances => [$parent, $child]`. |
