# Compatibility

How to change an existing plugin without breaking the services already deployed on it, for whoever fixes, extends or reviews a released plugin. What breaks is listed in [src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#compatibility); this guide says why, how to avoid it, and what to do when it cannot be avoided. Terms: [glossary](../glossary.md).

## Rules

### What depends on a plugin

- A deployed service runs a command built by its Plugin Pack: plugin, mode, options and thresholds, often through macros. A Plugin Pack command that passes an option the plugin no longer knows fails with `Unknown option`.
- Graphs are stored by perfdata name: a new name starts a new graph and the old history stops.
- Discovered services were created from the discovery attributes and target their object through a filter on one of them.
- The user documentation describes the modes, options and metrics.

### Changing without breaking

- New option: its default keeps the current behaviour. A new filter defaults to empty.
- Renamed option: the old name stays as an alias, `'filter-name:s' => { redirect => 'include_name' }`; the POD documents the new name only ([options and filters](options-and-filters.md#declaration)).
- New counter in an existing mode: no default threshold that could change the status of running services, unless that is the purpose of the change.
- Existing metrics, `nlabel`, labels and instance names stay, typos included. An existing mode without `force_new_perfdata` keeps its legacy names ([metrics](metrics.md#new-format)).
- A wrong value (a unit, a computation) is a fix even if it changes the graph: describe the before and after in the PR.
- Output wording may change: the Robot tests expecting the old text are updated in the same PR ([tests/ARCHITECTURE.md](../../../tests/ARCHITECTURE.md)).
- A statefile name built with `md5_hex` changes when it becomes `sha256_hex` (required by the pre-commit hook on any touched file): the cache is reset once. Deltas restart with `Buffer creation`; say it in the PR.

### Shared code

Code under `src/centreon/common/` and `src/snmp_standard/` runs in every plugin that uses it. Before changing it, list them: search the module name in `src/**/plugin.pm` and in the `files` of `packaging/**/pkg.json` ([packaging/ARCHITECTURE.md](../../../packaging/ARCHITECTURE.md)). A behaviour change applies to all of them, and each needs its tests to pass.

### When a break cannot be avoided

- Tick "Breaking change" in the PR template, list what changes for a running service (option, metric, status, discovery) and what the user must do.
- The Plugin Pack and the documentation live in other repositories: the PR says which commands, macros or pages need an update, so they follow the plugin release.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| Services fail with `Unknown option` after an update | An option renamed or removed without alias | Restore it with `redirect`. |
| Graphs restart from zero after an update | A `nlabel`, label or instance renamed, or `force_new_perfdata` added to an existing mode | Keep the old names. |
| Running services turn WARNING or CRITICAL with no change on the monitored side | A default threshold added or changed | Keep the old default; document the new possibility in the POD. |
| One delta missing after an update | Statefile renamed by a hash change | Expected once; mention it in the PR. |
| Another plugin breaks after a fix in shared code | Its consumers were not listed and tested | Search `plugin.pm` and `pkg.json`, run their tests. |
| Discovered services stop matching their object | The discovery attribute or the instance name changed | Keep the attribute and the name format. |
