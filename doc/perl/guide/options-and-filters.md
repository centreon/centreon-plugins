# Options and filters

How a mode or a custom mode declares its options, validates them and filters its instances, for whoever adds or reviews an option. Declaration and validation are implemented and documented in [`options.pm`](../../../src/centreon/plugins/options.pm) (POD, section VALIDATION), filters in `is_excluded` of [`misc.pm`](../../../src/centreon/plugins/misc.pm). Terms: [glossary](../glossary.md).

## Rules

### Declaration

- Options are declared in `new` with `$options{options}->add_options(arguments => {...})`: the CLI name in kebab-case, `name` in snake_case with the same words (`'include-name:s' => { name => 'include_name' }`).
- `:s` for a value, `:s@` for a repeatable option, no suffix for a flag. Not `=s`.
- A default only when the option has a real default value; it is validated like a user value.
- Never declare an option the framework already provides: the template ones (`--filter-counters`, `--list-counters`, the threshold options), the output ones (`--verbose`, `--disco-show`...), those of the protocol layer (`http.pm`, `snmp.pm`) and of the statefile. A mode option never repeats an option of its custom mode.
- A renamed option keeps its old name as an alias: `'filter-name:s' => { redirect => 'include_name' }`. The POD documents the new name only ([compatibility](../../../src/ARCHITECTURE.md#compatibility)).

### Validation

- Presence and format are declared next to the option, not tested in `check_options`: `not_empty => 1`, `type => 'port'`, `type => 'protocol_http'`, `numeric`, `greater_than`, `is_in => [...]`, `regexp_match`, `error_message`. The list and the messages are in the POD of `options.pm`.
- Every constraint but `not_empty` is skipped on an empty value: a mandatory option combines `not_empty => 1` with its format constraint, and has no `default => ''`.
- `not_empty` prints `Need to specify --<option> option.`, the message hand-written checks used to print: replacing one keeps the tests unchanged.
- Exception: a secret (password, token, client secret) gets no `not_empty`. A password manager (`--pass-manager` with a `--<manager>-map-option`) fills it after the declarations are validated, so `not_empty` refuses it. Its presence is tested in `check_options` with `option_exit(short_msg => 'Need to specify --<option> option.') if is_empty(...)`.
- `check_options` keeps what a declaration cannot say: a check across options, a conversion. It calls `SUPER::check_options` (or `SUPER::init`) first and exits with `option_exit(short_msg => ...)`.

### Filters

- Instances are selected by `--include-<attribute>` / `--exclude-<attribute>` pairs, default empty, regexps. Not `--filter-<attribute>` in new code: that form stays only where it already exists.
- They are applied in `manage_selection`, before the blocks are filled, with `is_excluded` imported from `misc.pm`: `next if (is_excluded($item->{name}, $self->{option_results}->{include_name}, $self->{option_results}->{exclude_name}, output => $self->{output}));`. With `output`, each skipped instance is logged by `--debug`.
- Exclusion wins over inclusion. A repeatable filter (`:s@`) passes its array to `is_excluded`: an instance is kept when it matches any include. `flatten_arrays` splits comma-separated values first.
- A filter the API can apply itself (query parameter) is a separate option passed to the request, documented as such; the local filters still apply.
- With a statefile, the filter values enter the `cache_name` hash ([counter template](counter-template.md#deltas-diff-per_second)).

### Help

Each option is documented in the POD of the file that declares it, with its default. Filter wording: `Filter <objects> by <attribute> (can be a regexp).` and `Exclude <objects> by <attribute> (can be a regexp).`

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| An instance is always skipped | Its attribute is `undef`: `is_excluded` excludes an undefined string | Set the attribute to `''` when the source has no value. |
| An omitted mandatory option fails later, with an unclear error | Only a format constraint (`type => 'port'`), which skips an empty value | Add `not_empty => 1`. |
| `--include-name=a,b` matches nothing | A single option is one regexp, not a list | `a\|b`, or a repeatable option split with `flatten_arrays`. |
| `Unknown option: filter-name` from an existing command | The old option was removed instead of redirected | Restore it with `redirect`. |

## Reference implementations

- Declarative validation in a custom mode: [`apps/voip/3cx/restapi/custom/api.pm`](../../../src/apps/voip/3cx/restapi/custom/api.pm), except its `not_empty` on `--api-password` (secret, see [validation](#validation)).
- Include and exclude filters: [`apps/backup/veeam/vbr/restapi/mode/jobs.pm`](../../../src/apps/backup/veeam/vbr/restapi/mode/jobs.pm).
