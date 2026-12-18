# Continuous integration

What the GitHub Actions workflows of this repository run, when, and what they deliver, for whoever opens a pull request, reads a failed run or adds a Perl dependency. The package files are described in the [packaging layer file](../packaging/ARCHITECTURE.md); what the tests check in [tests/ARCHITECTURE.md](../tests/ARCHITECTURE.md#what-the-ci-runs). Terms: [glossary](perl/glossary.md).

## Plugins pipeline

[`.github/workflows/plugins.yml`](../.github/workflows/plugins.yml) builds, tests and delivers the plugin packages.

### When it runs

| Event | Condition |
|---|---|
| Pull request | A changed file under `src/`, `packaging/`, `tests/`, `rust-plugins/rs-collections/`, or one of the CI scripts and the package template listed in the workflow's `paths`. A pull request that changes only documentation does not run it. |
| Push | To `develop` or `master` with the same paths, or a `plugins-*` tag. |
| Schedule | Every Monday at 01:30 UTC: the nightly run. |
| Manual | `workflow_dispatch` with `nightly_manual_trigger`. |

A new push to a pull request cancels the run in progress on that pull request.

### What it builds and tests

`get-environment` sets the stability (below), `changes` and `get-plugins` choose the packages, then each package goes through `unit-tests`, `fatpacker`, `package` and `test-plugins`.

- **Packages chosen** ([`list-plugins-to-build-and-test.py`](../.github/scripts/list-plugins-to-build-and-test.py)): on a pull request, every package whose `files` cover a changed `src/` path, every changed `packaging/` folder, and the packages of the changed `tests/` folders (tested, not rebuilt). A change under `src/centreon/plugins/` or to the package template selects every package. A push or a nightly run selects every package.
- **Unit tests**: `yath` on `tests/`, on each distribution.
- **Fatpack**: one standalone script per package from its `files` and the framework's default files ([packaging](../packaging/ARCHITECTURE.md#files-is-the-only-source-of-truth)).
- **Robot tests**: [`plugins-robot-tests.yml`](../.github/workflows/plugins-robot-tests.yml) installs each package and runs its Robot tests against the installed plugin, not `src/` ([tests](../tests/ARCHITECTURE.md#what-the-ci-runs)).

| Distribution | Format | Robot tests |
|---|---|---|
| `el8`, `el9` (AlmaLinux 8, 9) | RPM | Yes |
| `el10` (AlmaLinux 10) | RPM | No: `--help` of each mode only |
| `bookworm` (Debian 12), `jammy` (Ubuntu 22.04), `noble` (Ubuntu 24.04) | DEB | Yes |
| `trixie` (Debian 13) | DEB | No: `--help` of each mode only |

### Stability and delivery

The branch sets the stability, which sets the version and the delivery ([`get-environment.yml`](../.github/workflows/get-environment.yml)):

| Branch | Stability | Version | Delivery |
|---|---|---|---|
| Any other branch (pull requests) | `canary` | `YYYYMM00` | None |
| `develop` | `unstable` | Build date, `YYYYMMDD` | `unstable` repository |
| `release-YYYYMMDD`, `hotfix-YYYYMMDD` | `testing` | The date of the branch name | `testing` repository |
| `master`, or a `plugins-*` tag | `stable` | [`.version.plugins`](../.version.plugins) | Nothing is built: the `testing` packages are promoted, then the `plugins-<version>` tag is created |

A push to `master` promotes only when it merges a `release-*` or `hotfix-*` pull request.

### Labels

- `skip-workflow-plugins`: set on the pull request after a successful run. On the next push, the run is skipped if no file of the workflow's `paths` changed; otherwise the label is removed and the pipeline runs.
- `upload-artifacts`: adds the list of chosen packages (`plugins.json`) and the built packages to the run's artifacts.

### When a run fails

| Failed job | Where to look |
|---|---|
| `unit-tests` | Artifact `plugin-installation-<distrib>-...`: `lastlog.jsonl`. Run them locally: [Verification](../AGENTS.md#verification). |
| `fatpacker`, `package` | The job log: often a `files` entry that does not exist. |
| `test-plugins` | Artifact `test-plugins-log-<distrib>-<arch>-<index>`: Robot reports. A package that passes from `src/` and fails here usually misses a file in `files`. |
| Nightly run | A Jira ticket is created on the first failed attempt. |

## Perl libraries pipeline

[`.github/workflows/perl-cpan-libraries.yml`](../.github/workflows/perl-cpan-libraries.yml) packages the CPAN modules that the plugins need and that a supported distribution does not provide, for every distribution above.

- It runs on a pull request or a push to `develop` / `master` that changes [`.github/packaging/cpan-libraries.json`](../.github/packaging/cpan-libraries.json), on a `plugins-*` tag, and by hand.
- For each library and distribution, it builds only what is missing: not in the official repositories of the distribution (with EPEL and CRB on AlmaLinux), and not already in the Centreon repository at that version. Then it tests the installation and delivers with the same stability rules as the plugins.

To add a library:

1. Add an entry to `libraries` in `cpan-libraries.json`: `{ "name": "My::Module", "rpm": {}, "deb": {} }`. A library is built for a format only when its section exists; the keys of a section (`version`, `build_distribs`, `build_names`, `rpm_dependencies`, `deb_dependencies`, `use_dh_make_perl`...) follow the existing entries.
2. Add the package name to the `rpm.json` / `deb.json` of each plugin that needs it ([packaging](../packaging/ARCHITECTURE.md#dependencies)).

Modules that are not on CPAN or need a patch live in [`dependencies/`](../dependencies/), each built by its own workflow (`perl-openwsman.yml`, `perl-keepass-reader.yml`, `perl-filesys-smbclient.yml`, `plink.yml`, `centreon-plugins-sudoers.yml`).

## Other checks on pull requests

| Workflow | Runs when | Checks |
|---|---|---|
| [`spellchecker.yml`](../.github/workflows/spellchecker.yml) | `src/` changes | POD spelling of the changed `.pm` files, as the pre-commit hook does. |
| [`generic-plugins.yml`](../.github/workflows/generic-plugins.yml) | `rust-plugins/` or the `*-snmp-rs` packages change | Builds and tests the Rust plugins. |
| [`secu-secret-scan.yml`](../.github/workflows/secu-secret-scan.yml), [`secu-dependency-scan.yml`](../.github/workflows/secu-dependency-scan.yml) | Every pull request | Secrets and vulnerable dependencies. |
| [`actionlint.yml`](../.github/workflows/actionlint.yml) | `.github/` changes | Workflow syntax. |
