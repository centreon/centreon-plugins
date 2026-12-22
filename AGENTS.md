# AGENTS.md

Entry point for coding agents and developers working on this repository: what it is, which instructions win, how to verify a change, how to branch and commit, where the documentation lives.

## Project

centreon-plugins holds the Centreon monitoring plugins, compatible with the Nagios plugin format (exit code `0` OK, `1` WARNING, `2` CRITICAL, `3` UNKNOWN, a short message, an optional long output, performance data). A plugin queries the monitored system (SNMP, HTTP API, CLI, SQL, WSMAN...). Each plugin is packaged on its own, then modelled in a Plugin Pack outside this repository.

Most plugins are Perl scripts that expose modes, one check each. The repository also holds a generic SNMP plugin in Rust and side components (VMware connector, AS400, NRPE...), listed in the [map](ARCHITECTURE.md). The documentation covers the Perl stack; the other components have no layer file or guide yet. Perl terms: [glossary](doc/perl/glossary.md).

## Priority of instructions

ADRs > repository docs (`ARCHITECTURE.md` files, [`doc/perl/`](doc/perl/), [`doc/documentation.md`](doc/documentation.md), `.claude/rules/`) > legacy developer doc ([`doc/en/`](doc/en/), [`doc/fr/`](doc/fr/), being replaced) > personal files.
On conflict, follow the higher one and flag it. Safety rules (no force push, no secrets, no hook bypass) always apply.

## Verification

A change is done when:

- its commits pass the pre-commit hooks (enabled below), which `.githooks/pre-commit </dev/null` runs on the staged changes before a commit;
- the tests that [tests/ARCHITECTURE.md](tests/ARCHITECTURE.md#suites) requires for it exist and pass from `src/`:
  - a mode: `robot --exclude notauto tests/<plugin path>/`. SNMP cases need snmpsim running, see [tests/README.md](tests/README.md);
  - the framework (`src/centreon/plugins/`): `yath -L test ./tests`;
- when possible, its Robot tests also pass on the packaged plugin, which is what the CI runs ([What the CI runs](tests/ARCHITECTURE.md#what-the-ci-runs)).

In a PR or a review, say what ran, what did not, and what could not be checked (a CI-only job, the packaged binary). Mark the rest as unverified.

## Branches and commits

- Branch from `develop`. External contributors work on a fork.
- Centreon team: the branch name is `<JIRA-ID>-<scope>-<short-summary>`, with the commit scope and a summary of 3 or 4 words, hyphen-separated, no type (`CTOR-1234-vmware-add-datastore-latency`). The PR description carries `Refs: CTOR-1234` on its own line. External contributors reference the GitHub issue (`Fixes #<issue>`).
- Commits follow Conventional Commits, `<type>(<scope>): <description>`, with the monitored technology or the plugin path as scope (`fix(vmware): ...`, `feat(storage::ibm::flashsystem::restapi): ...`). Types: `feat` (new plugin, or new mode, including in an existing plugin; change across plugins), `enh` (new option or behaviour change of an existing mode), `fix`, `docs`, `refactor`, `perf`, `test`, `ci`, `chore`.
- No AI attribution trailer (`Co-Authored-By` or `Assisted-by` naming an AI tool).
- New plugin: a first commit with `plugin.pm` and its custom mode, then one commit per mode or per group of tightly linked modes.
- Enable the hooks once per clone: `git config core.hooksPath .githooks`. Never bypass them (`--no-verify`) nor commit signing.
- Pull requests keep the matching section of the [PR template](.github/PULL_REQUEST_TEMPLATE.md) and delete the other one.

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md): repository map, zones and their layer files.
- Before planning or changing code in a zone, read its layer file, listed in [ARCHITECTURE.md](ARCHITECTURE.md).
- [Documentation guide](doc/documentation.md): where each piece of information goes. Read it before changing anything under `doc/` or any `ARCHITECTURE.md`.
- Perl stack: [guides](doc/perl/guide/README.md), [ADR index](doc/perl/adr/index.md), [glossary](doc/perl/glossary.md).
- Setting up the test environment: [tests/README.md](tests/README.md).
