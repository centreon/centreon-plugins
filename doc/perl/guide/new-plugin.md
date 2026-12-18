# New plugin

The path from a monitored product to a merged plugin, for whoever creates one: the order of the steps, the choices to make, and the guide for each step. Each step links to its rules instead of repeating them. Terms: [glossary](../glossary.md).

## Steps

1. **Collect real data**: SNMP walk, API responses, command output, from the product itself. They show what the code must parse, and become the test data once anonymized ([tests](../../../tests/ARCHITECTURE.md#mocks)).
2. **Look for what exists**: a plugin for the same product (on another protocol, add a sibling plugin; never extra modes in the existing one), shared code under `src/centreon/common/`, a generic mode of `src/snmp_standard/mode/` ([layout](../../../src/ARCHITECTURE.md#layout)).
3. **Choose the path and the base class** (below), then the modes (below).
4. **Write `plugin.pm` and its custom mode**, if any: [HTTP API](http-api.md), [SNMP](snmp.md), [command line](command-line.md).
5. **Write each mode**: [counter template](counter-template.md) or [hardware template](hardware-template.md), [metrics](metrics.md), [options and filters](options-and-filters.md), [discovery](discovery.md), [help (POD)](help-pod.md).
6. **Test each mode** with Robot and a mock built from step 1 ([tests](../../../tests/ARCHITECTURE.md)).
7. **Package the plugin**: folder, name and `files` ([packaging](../../../packaging/ARCHITECTURE.md)).
8. **Commit and open the pull request**: a first commit with `plugin.pm` and its custom mode, then one commit per mode or group of tightly linked modes ([AGENTS.md](../../../AGENTS.md#branches-and-commits)). Before pushing, the [review idioms](review-idioms.md) check.

## Base class

| The product exposes... | `plugin.pm` inherits | The mode receives |
|---|---|---|
| an HTTP API | `script_custom`, with `custom/api.pm` | `$options{custom}` |
| a command, local or over SSH | `script_custom`, with `custom/cli.pm` | `$options{custom}` |
| several access methods (API and CLI) | `script_custom`, one custom per access, same methods and signatures | `$options{custom}` |
| SNMP only | `script_snmp` | `$options{snmp}` |
| a database | `script_sql` | `$options{sql}` |
| none of these (local computation) | `script_simple` | nothing |

`plugin.pm` declares the `modes` table (CLI name in kebab-case to package), `custom_modes` for `script_custom`, and a one-sentence `PLUGIN DESCRIPTION` ([help (POD)](help-pod.md)). Reference: [`cloud/zscaler/ztb/restapi/plugin.pm`](../../../src/cloud/zscaler/ztb/restapi/plugin.pm).

## Modes

| The product has... | Modes |
|---|---|
| a type of monitored object (disks, jobs, pools, interfaces) | One mode per type, named after the object in the plural (`disks`, `storage-pools`): it carries the statuses, the metrics and the discovery of that object. |
| global indicators (CPU, memory, sessions) | One mode per domain (`cpu`, `memory`), or one summary mode (`health`) when the product returns them together. |
| managed cloud resources, one host per resource | Modes that target one resource through an identifier option (`--resource`), without instance filters; a host discovery lists the resources (ref [azure sql database](../../../src/cloud/azure/database/sqldatabase/plugin.pm)). |
| a standard MIB (HOST-RESOURCES, IF-MIB, UCD) | The `snmp_standard` modes in the `modes` table ([SNMP](snmp.md#plugin)). |
| sensors, power supplies, fans, disks of a chassis | One `hardware` mode ([hardware template](hardware-template.md)). |

No `list-*` mode: discovery lives in the mode of the object ([discovery](discovery.md)).

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| `Cannot load module --plugin.` | `--plugin` is not the path of `plugin.pm` under `src/` with `::`, or the file does not compile | Same name in `--plugin`, the `package` line and the path; `perl -c` the file. |
| `mode '<x>' doesn't exist` | The CLI name is not a key of the `modes` table | `--list-mode`, then fix the table. |
| A mode works from `src/` and fails once packaged | A module it loads is missing from `files` | [`files` is the only source of truth](../../../packaging/ARCHITECTURE.md#files-is-the-only-source-of-truth). |
| The review asks to restructure the modes | One mode per metric, or a `list-*` mode | Split by object (above), discovery in the object mode. |

## Reference implementations

- HTTP API plugin: [`cloud/zscaler/ztb/restapi/`](../../../src/cloud/zscaler/ztb/restapi/), packaged in [`centreon-plugin-Cloud-Zscaler-Ztb-Restapi`](../../../packaging/centreon-plugin-Cloud-Zscaler-Ztb-Restapi/), tests in [`tests/cloud/zscaler/ztb/restapi/`](../../../tests/cloud/zscaler/ztb/restapi/).
- SNMP plugin reusing standard modes: [`network/waystream/snmp/`](../../../src/network/waystream/snmp/), packaged in [`centreon-plugin-Network-Waystream-Snmp`](../../../packaging/centreon-plugin-Network-Waystream-Snmp/).
