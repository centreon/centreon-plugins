# Review idioms

The forms reviewers ask for on new code, for whoever writes a pull request or reviews one. Many historic forms are still the majority in the repository: their number is not a precedent. Each row links to the rule it applies. Terms: [glossary](../glossary.md).

## Rules

- The expected forms apply to every line a pull request adds or changes, including code taken from another pull request, a colleague or an existing mode. Untouched lines are left as they are: no reformatting of a whole file.
- What a hook checks (license header, constants, `md5_hex`, POD spelling) is not listed here: the [`.githooks/`](../../../.githooks/) report it at commit time.

## Historic and expected forms

| Historic form (do not write) | Expected form | Rule |
|---|---|---|
| `add_option_msg(short_msg => ...)` then `option_exit()` | `option_exit(short_msg => ...)` in one call; two calls only for a `long_msg`, which `option_exit` drops | [A new mode](../../../src/ARCHITECTURE.md#a-new-mode) |
| `defined($x) && $x ne ''`, `!defined($x) \|\| $x eq ''` | `is_not_empty($x)`, `is_empty($x)` | [Code rules](../../../src/ARCHITECTURE.md#code-rules) |
| `centreon::plugins::misc::trim(...)` qualified | `use centreon::plugins::misc qw(trim);`, called without prefix, one `use` line | [Code rules](../../../src/ARCHITECTURE.md#code-rules) |
| `qw/.../` in an import, constants listed one by one | `qw(...)`; for `constants.pm`, its tags (`use centreon::plugins::constants qw(:counters :values);`) | This guide |
| `Need to specify --x option.` tested in `check_options` | `not_empty => 1` in `add_options`, except for a secret a password manager can provide | [Options and filters](options-and-filters.md#validation) |
| Numbers for counter types and skipped codes (`type => 1`, `-10`) | Constants of `constants.pm` (`COUNTER_TYPE_INSTANCE`, `NO_VALUE()`) | [Code rules](../../../src/ARCHITECTURE.md#code-rules) |
| `cb_prefix_output`, `cb_long_output`, `closure_custom_output` that only print variables | `prefix_output`, `long_output`, `output_template` with `%{...}` placeholders | [Counter template](counter-template.md#blocks-and-counters) |
| `sprintf('fixed text')` | The string alone | This guide |
| `set_options`, `set_defaults` and checks of `output` / `options` in a new custom mode | None of them | [HTTP API](http-api.md#custom-mode) |
| `--filter-counters` declared or documented in a mode | Nothing: the template provides it | [Options and filters](options-and-filters.md#declaration) |
| `--filter-<x>` on a new mode | `--include-<x>`, `--exclude-<x>` with `is_excluded` | [Options and filters](options-and-filters.md#filters) |
| Used, free and percentage of a space each with its own output | One `custom_usage_output` (`total: used: (x%) free: (y%)`) shared by the three counters, free and percentage with `display_ok => 0` | This guide |

## Comments

- A comment explains only what the code cannot say (a vendor quirk, a non-obvious constraint), in English, on as few lines as possible.
- No sample of the payload or of the command output in comments: the test data holds them ([mocks](../../../tests/ARCHITECTURE.md#mocks)).
- The reason for a design choice goes in the pull request, not in a comment.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| A flag of a bit mask is wrong for some values | `bool_to_int` tests whether the string ends with `true` or `1` (`4099` gives 0, `4097` gives 1), not a bit | `$flags & 1`. |
| The output changes from one run to the next with the same data | A value overwritten in a loop over `keys %hash`, whose order is random in Perl | `sort keys`, or keep the first value. |
| The review asks again for the same change | The historic form was copied from a neighbour mode | Run the check below before pushing. |

## Check before pushing

[`resources/tools/review-idioms.sh`](../../../resources/tools/review-idioms.sh) lists the historic forms of the table above that a tool can spot, in the lines added since `develop` (committed or not), with the expected form; each hit is fixed or justified in the pull request:

```bash
resources/tools/review-idioms.sh
```

A pull request with [Robot tests](../../../tests/ARCHITECTURE.md) and their data is reviewed faster: the reviewer runs them instead of guessing.

## Reference implementations

- Counters, statuses, filters, discovery and custom mode in current form: [`apps/backup/veeam/vbr/restapi/mode/jobs.pm`](../../../src/apps/backup/veeam/vbr/restapi/mode/jobs.pm).
- Shared usage output: [`apps/backup/rubrik/graphql/mode/storage.pm`](../../../src/apps/backup/rubrik/graphql/mode/storage.pm).
