# tests architecture

The two test families of the repository, their layout, their mocks and what the CI really runs. Read it before writing or changing a test. Commands and when a change is done: [Verification](../AGENTS.md#verification). How to set up the test environment: [tests/README.md](README.md). Terms: [glossary](../doc/perl/glossary.md).

## Suites

| Suite | Tests | Path |
|---|---|---|
| Unit (`yath`) | Framework libraries (`centreon::plugins::*`), rarely a shared custom mode | `tests/centreon/plugins/`, or `tests/<plugin path>/*.t` |
| Integration (Robot) | Behaviour of a mode: exact output and perfdata | `tests/<same path as src>/<mode>.robot` |

- A new or changed mode gets a Robot test covering the nominal output, each threshold, each default status, the filters, the discovery and the error cases (authentication, empty answer).
- A change in `src/centreon/plugins/` gets a unit test.
- A bug fix gets a test that fails before the fix and passes after.

## Robot files

- `Resource ${CURDIR}${/}..${/}...${/}resources${/}import.resource`; the `Ctn ...` keywords are defined in [`resources/resources.resource`](resources/resources.resource).
- One templated test case with an `Examples:` block, one value per line, as written by `robocop format` (enforced by the pre-commit hook).
- In `Examples:`, values are unescaped twice: `\\\%{status}` for a `%{...}` placeholder, `\\\\[` for a regexp bracket, `C:\\\\Backup` for a literal backslash.
- `Ctn Run Command And Check Result As Regexp` is not anchored: add `^` and `$`.
- Tag `notauto`: test needing real infrastructure, always excluded by the CI.
- Skeleton generator: `resources/tools/generate_robot_files.sh <perl::path::plugin> <mode>`.

## Mocks

| Protocol | Tool | Rules |
|---|---|---|
| SNMP | snmpsim on `127.0.0.1:2024`, data dir `tests/` | `--snmp-community` is the path of the `.snmpwalk` file relative to `tests/`, without extension. New walks are reduced and anonymized with `tests/scripts/slim_walk.pl`. |
| HTTP | Mockoon, `<product>.mockoon.json` next to the test | `Start Mockoon` / `Stop Mockoon` in suite setup and teardown. Relative dates with `{{dateTimeShift ...}}`, checked with a regexp. |

- A case that tests a filter sent to the API proves something only if the mock answers the filtered request differently (a Mockoon rule on the query parameter or the body). Otherwise it passes whatever the plugin sends.
- Committed test data is anonymized: host names, addresses, serial numbers, identifiers, tokens, customer names.
- Anonymized values are neutral placeholders that look like no real value: `ABCDE`, `1234`, `abcdef00-0000-0000-0000-000000000001`. Addresses come from the documentation ranges (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`, `2001:db8::/32`), AS numbers from `64496` to `64511`, domains from `example.com`.
- A literal base64 credential in a test is flagged by gitleaks: check it by decoding instead.

## State between cases

- Statefiles (deltas, tokens, index caches) persist between the cases of a suite and are cleared at suite setup only.
- A `diff` / `per_second` counter needs two runs: the first one outputs `Buffer creation`. Thresholds are not part of the statefile key: put them in the case that produces the delta.
- A case testing an authentication failure uses a `--hostname` of its own, otherwise a cached token skips the authentication call.

## Centreon Connector

`Ctn Run Command And Check Result As ...` runs the plugin directly when the command calls `src/centreon_plugins.pl`, and through the persistent Centreon Connector (`resources/connector.py`) when `CENTREON_PLUGINS` points to a packaged plugin. Discovery cases and cases that freeze the clock use the `... Without Connector ...` keywords.

## What the CI runs

- [`.github/scripts/test-plugins.py`](../.github/scripts/test-plugins.py) installs each changed package and runs `robot --exclude notauto` on the `tests/` folders matching the paths of its `files`, against the packaged plugin, not `src/`.
- A package without matching tests falls back to `--help` on each mode, which only checks the exit code. A green CI then proves nothing about the mode.
- The packages are installed and tested on each distribution of the `test-plugins` matrix of [`plugins.yml`](../.github/workflows/plugins.yml). A distribution set to `skip_robot_tests` there gets the `--help` fallback only: its Robot tests run only when someone runs them by hand.
- A file missing from `files` works from `src/` and fails only in the package: run the tests on the packaged plugin before a PR when possible.
- A changed output message breaks the tests expecting the old text: update them in the same PR.

## Tests on the package

To run the Robot tests on a package by hand, do what `test-plugins.py` does:

1. Build the package for the distribution ([packaging](../packaging/ARCHITECTURE.md#build)).
2. In the testing image of that distribution ([`.github/docker/testing/`](../.github/docker/testing/)), install the package, start snmpsim for SNMP cases, then run `robot --exclude notauto --variable CENTREON_PLUGINS:/usr/lib/centreon/plugins/<plugin_name> tests/<plugin path>/`, where `<plugin_name>` is the `plugin_name` value of the plugin's `pkg.json`.
3. Check in `output.xml` that the commands ran `/usr/lib/centreon/plugins/<plugin_name>`, not `src/centreon_plugins.pl`.
