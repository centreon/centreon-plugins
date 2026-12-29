# Architecture

Map of the repository for agents and developers: the zones, the layer file that describes each one, and where tests and CI live. This file is the only list from a folder to its layer file.

## Zones

| Zone | Paths | Layer file |
|---|---|---|
| Framework | `src/centreon/plugins/` | [src/centreon/plugins/ARCHITECTURE.md](src/centreon/plugins/ARCHITECTURE.md) |
| Plugins | `src/<domain>/...` (`apps`, `blockchain`, `cloud`, `contrib`, `database`, `example`, `hardware`, `network`, `notification`, `os`, `snmp_standard`, `storage`), `src/centreon/common/`, `src/centreon_plugins.pl` | [src/ARCHITECTURE.md](src/ARCHITECTURE.md) |
| Tests | `tests/` | [tests/ARCHITECTURE.md](tests/ARCHITECTURE.md) |
| Packaging | `packaging/`, `dependencies/` | [packaging/ARCHITECTURE.md](packaging/ARCHITECTURE.md) |

Outside these zones, without a layer file:

- `rust-plugins/`: generic SNMP plugin written in Rust, driven by JSON collections, packaged next to the Perl plugins. See [rust-plugins/README.md](rust-plugins/README.md).
- `connectors/vmware/`: VMware connector daemon used by the VMware plugins.
- `as400/`, `nrpe/`, `sdks-vmware/`, `selinux/`, `resources/`: side components and tooling.
- `.githooks/`: pre-commit and pre-push hooks. They run only after `git config core.hooksPath .githooks`.
- `.github/`: CI workflows, scripts, Docker images for packaging and testing, PR template.

## Stack

- Perl 5, no framework: the code under `src/centreon/plugins/` is the framework. CPAN dependencies are declared per package (see the packaging layer).
- Entry point: `src/centreon_plugins.pl --plugin=<perl::path::plugin> --mode=<mode> [options]`. In a package, the plugin is a single fatpacked script that embeds the files listed in its `pkg.json`.
- Checks enforced by tools: `.githooks/pre-commit.d/` (compilation, license header, POD spelling, constants, forbidden functions, Robot and YAML formatting, unit tests), `.githooks/pre-push.d/` (gitleaks).

## Tests

- Unit tests of the framework libraries: `tests/centreon/plugins/`, `Test2::V0`, run with `yath`.
- Integration tests of the modes: Robot Framework files under `tests/`, mirroring `src/`, with SNMP and HTTP mocks.
- Details: [tests/ARCHITECTURE.md](tests/ARCHITECTURE.md).

## CI

Pipelines: [plugins](doc/en/developer/plugins-ci.md) (what runs when, stability and delivery), [Perl libraries](doc/en/developer/perl-cpan-libraries-ci.md). Packaging a plugin: [doc/CI.md](doc/CI.md).

- [`.github/workflows/plugins.yml`](.github/workflows/plugins.yml): builds the packages touched by a change, then runs their Robot tests through [`plugins-robot-tests.yml`](.github/workflows/plugins-robot-tests.yml) on the installed package.
- [`.github/workflows/spellchecker.yml`](.github/workflows/spellchecker.yml): POD spelling of the changed `.pm` files.
- Package version: `.version.plugins` (`YYYYMM00`), bumped by a monthly release PR.
