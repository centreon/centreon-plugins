# packaging architecture

How a plugin becomes an installable package: one folder per package, what goes in it, how the package is named and built. Read it before creating a plugin or changing what a plugin uses. Terms: [glossary](../doc/perl/glossary.md).

## A package folder

`packaging/centreon-plugin-<Category>-<Vendor>-<Product>-<Protocol>/`, one per plugin, with three files:

| File | Content |
|---|---|
| `pkg.json` | `pkg_name` (the folder name), `pkg_summary`, `plugin_name` (`centreon_<words>.pl`, unique), `files` (paths under `src/` to embed). |
| `rpm.json` | `dependencies`: Perl modules not provided by default, as `perl(Module::Name)`. |
| `deb.json` | `dependencies`: the same modules as Debian packages (`libmodule-name-perl`). |

The folder name is the identifier of the plugin outside this repository (Plugin Pack, documentation): lowercased and without the `centreon-plugin-` prefix, it gives the pack name (`applications-veeam-vbr-restapi`).

A package that replaces another one (renamed plugin) declares it with `replaces`, `conflicts` and `provides` (arrays) in `rpm.json` and `deb.json`, read by [`prepare-package-plugins.sh`](../.github/scripts/prepare-package-plugins.sh).

## Naming

`<Category>` comes from the first folder of the plugin's `src/` path; the following words are the vendor, the product and the protocol, each capitalized, with grouping folders dropped (`apps/backup/veeam/vbr/restapi/` → `Applications-Veeam-Vbr-Restapi`).

| `src/` path | Category |
|---|---|
| `apps/` | `Applications`; some virtualization products use `Virtualization`: follow the existing packages of the same vendor |
| `cloud/` | `Cloud` |
| `database/` | `Applications-Databases` |
| `hardware/` | `Hardware` |
| `network/` | `Network` |
| `os/` | `Operatingsystems` |
| `storage/` | `Hardware-Storage` |
| `notification/` | `Notification` |
| `blockchain/` | `Blockchain` |

Protocol words: `Snmp`, `Restapi`, `Api`, `Ssh`, `Wsman`, `Jmx`, `Local`... When unsure, ask in the PR. Examples: [`centreon-plugin-Network-Waystream-Snmp`](centreon-plugin-Network-Waystream-Snmp/), [`centreon-plugin-Cloud-Zscaler-Ztb-Restapi`](centreon-plugin-Cloud-Zscaler-Ztb-Restapi/).

`pkg_summary`: `Centreon Plugin to monitor <product> using <protocol>`. The placeholder `Centreon Plugin`, still found in old packages, is not accepted for a new one.

## `files` is the only source of truth

- The fatpacked plugin embeds exactly the paths of `files`, plus the framework files of `@common_files` in [`.github/scripts/fatpack-plugins.pl`](../.github/scripts/fatpack-plugins.pl). The packager does not trace `use`, `require` or the `modes` table.
- Every other module used, including `centreon/plugins/script_snmp.pm`, `centreon/plugins/snmp.pm`, `centreon/common/...` and each `snmp_standard/mode/...` reused, must be covered by `files`. A missing one makes the mode fail only in the package, with an UNKNOWN that the CI `--help` fallback accepts.
- `files` also selects the Robot tests the CI runs: the `tests/` folders matching these paths (see [tests](../tests/ARCHITECTURE.md#what-the-ci-runs)).
- A path in `files` that does not exist is ignored without error at build time.

## Dependencies

- Every Perl package receives the default dependencies of [`.github/packaging/centreon-plugin.yaml.template`](../.github/packaging/centreon-plugin.yaml.template) (HTTP clients, `JSON::XS`, `Digest::SHA`, `DateTime` on Debian...). List in `rpm.json` / `deb.json` only what is missing from it; `{"dependencies": []}` is valid.
- SNMP is never provided by default: `perl(SNMP)` / `libsnmp-perl`.
- A default may exist for one distribution only: check both sections of the template.
- A dependency needed on one distribution only goes in `dependencies_<distrib>` (`dependencies_el9`), added to `dependencies` for that distribution.
- A CPAN module that no distribution provides is packaged by this repository: [Perl libraries pipeline](../doc/en/developer/perl-cpan-libraries-ci.md).

## Rust packages

Rust packages (`rust-plugins/`) use `package_files` (`src`, `dst`, `file_mode`) instead of `files`, `"skip_default_dependencies": true`, and a lowercase name with the `-rs` suffix (`centreon-plugin-operatingsystems-linux-snmp-rs`).

## Versions

- All packages share one version: `.version.plugins` (`YYYYMM00`), bumped by the monthly release PR. CI builds use the build date and time.
- `$self->{version}` in a `plugin.pm` or a mode is code metadata, unrelated to the package version.
- The root `changelog` is not maintained: a change is described by its commits and PR.

## Build

- The packages are built by [`.github/workflows/plugins.yml`](../.github/workflows/plugins.yml) with the images of `.github/docker/packaging/`, through `.github/scripts/fatpack-plugins.pl`.
- To check a package by hand: build it in the matching packaging image, copy the fatpacked script outside `src/`, then run `--plugin=<perl::path::plugin> --mode=<mode> --help` and read the output, not only the exit code.
