---
name: verify-perl-plugin
description: Use after changing a Perl plugin, its tests or its packaging (src/, tests/, packaging/), before saying the change is done, committing or opening a PR. Runs the pre-commit hooks on the whole change, the review idioms check and the Robot tests of the touched packages.
---

# Verify a Perl plugin change

A plugin change is done when this ends with `RESULT: PASS`. Run it after the change, fix what it reports, and run it again.

```bash
.claude/skills/verify-perl-plugin/verify.sh                                         # changes since origin/develop
.claude/skills/verify-perl-plugin/verify.sh --base origin/release-26.10   # changes since another base
```

- It covers everything that changed since the base branch, committed or not, new and deleted files included:
  - the pre-commit hooks of `.githooks/` on the whole change (compilation, license header, POD spelling, constants, Robot formatting, secrets, unit tests), without touching the real repository;
  - [`resources/tools/review-idioms.sh`](../../../resources/tools/review-idioms.sh), which lists the historic forms in the added lines with the expected form (`WARN`: fix each hit or justify it in the PR, it does not change the result);
  - the Robot tests of each touched package, selected as the CI selects them (`tests/<path>` for each path of the `files` of its `pkg.json`), from `src/`, stopped after 20 minutes (`VERIFY_PERL_PLUGIN_TIMEOUT`, in seconds). Shared code used by more than 10 packages is left to the CI.
- Robot runs with the `robot` on `PATH`, which needs the plugin's Perl dependencies, and snmpsim running for SNMP cases ([tests/README.md](../../../tests/README.md)). A failure caused by the environment stays a failure: a `NOTE` names the missing modules or snmpsim not listening.
- The output is one line per step and the first failures. Full logs are in the `Logs:` directory: read a log only when the excerpt is not enough.

## Reading the result

| Last line | Exit | Meaning |
|---|---|---|
| `RESULT: PASS` | 0 | Everything that changed was checked from `src/`: done. |
| `RESULT: FAIL` | 1 | Fix the first failures shown above it, then run again. |
| `RESULT: NOT VERIFIED` | 2 | Nothing was checked: no change under `src/`, `tests/` or `packaging/`, an unknown base (`git fetch origin`) or a wrong option. |
| `RESULT: PARTIAL` | 3 | What ran passed, but the `Not checked:` list is not empty: a package without Robot test, shared or framework code whose users were not tested, Robot not run. Address it (add the test, install Robot) or state each remaining item in your summary and the PR. Never call a PARTIAL result done without saying what was not checked. |

The packaged plugin is never tested here: the `NOTE` line points to [tests on the package](../../../tests/ARCHITECTURE.md#tests-on-the-package).

## When it fails

- Fix the cause in the code. Do not weaken a test, change an expected output to match a wrong one, or skip a hook.
- An idiom hit that must stay (a legacy form the change does not own) is justified in the PR, not hidden.
- A `NOTE` under a Robot failure points to the environment (missing Perl modules, snmpsim): fix the environment, then run again.
- `TIMEOUT`: a suite hung (often snmpsim or Mockoon not answering) and was stopped. Check the mock, then run it again.
- A hook needs its tools (`gitleaks`, `jq`, `robocop`): install the one it names, then verify again.

## Trust

The script runs the branch's own hooks and tests. Do not run it on a branch or PR from an untrusted contributor (a fork) without the user's go-ahead, and do not add it to a permission allowlist.
