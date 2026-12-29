# Help (POD)

How the help of a plugin is written, for whoever adds or reviews a plugin, a custom mode, a mode or an option: the POD at the end of each `.pm`, printed by `--help` and checked by the spellcheck. Every option, mode and threshold is documented ([src/ARCHITECTURE.md](../../../src/ARCHITECTURE.md#code-rules)). Terms: [glossary](../glossary.md).

## Rules

### Structure

- The POD follows `__END__` and ends with `=cut`. Options sit between `=over 8` and `=back`, one `=item B<--option>` each, a blank line, then the text.
- `plugin.pm`: `=head1 PLUGIN DESCRIPTION`, one sentence naming the product and the access method: `Check <Vendor> <Product> in SNMP.`, `Check <Vendor> <Product> using Rest API.`
- Custom mode: `=head1 NAME` (the product and the API), `=head1 <ACCESS> OPTIONS` (`REST API OPTIONS`) with its options in the order of `add_options`, then `=head1 DESCRIPTION` with `B<custom>.` (ref [veeam vbr custom](../../../src/apps/backup/veeam/vbr/restapi/custom/api.pm)).
- Mode: `=head1 MODE`, one sentence starting with `Check` and ending with a period, the [discovery](discovery.md#service-discovery) line when the mode has one, then the options.
- Order of the mode options: its own options (filters by include/exclude pair first), then the status thresholds, then the numeric thresholds in the order of the counters.
- The template creates `--warning-`, `--critical-` and `--unknown-<label>` for every counter. Documented:
  - status counter (`COUNTER_KIND_TEXT`): the three, in the order of the exit codes 1, 2, 3 (`--warning-`, `--critical-`, `--unknown-`), also when adding `--unknown-` to an existing mode;
  - numeric counter: `--warning-` then `--critical-`; its `--unknown-` only when the counter sets an `unknown_default`.
- One item per option: never `--warning-*` (refused by the pre-commit hook), never two options in one item.
- Options provided by the framework are not documented in the mode: the template, output, protocol and statefile options have their own help sections.

### Wording

- English sentences ending with a period. Values, expressions and command examples in `C<...>`: `Example: C<--include-name='^prod'>`.
- A default is written `(default: C<...>)` and is exactly the value of the declaration or of the counter's `*_default`.
- Status threshold: `Define the conditions to match for the status to be WARNING (default: C<'%{status} =~ /degraded/i'>).`, then `You can use the following variables: C<%{status}>, C<%{name}>.`: the variables are the `key_values` of the status counter.
- Numeric threshold: `Threshold.`, or `Threshold in <unit>.` when the unit is not obvious (`percentage`, `bytes`, `milliseconds`, `b/s`). Not `Warning threshold for ...`.
- Filters: `Filter <objects> by <attribute> (can be a regexp).`, `Exclude <objects> by <attribute> (can be a regexp).` ([options and filters](options-and-filters.md#help)).

### Spellcheck

- The pre-commit hook and the CI check the POD of every modified `.pm` with hunspell `en_US` (`.github/scripts/pod_spell_check.t`), on the whole file.
- The options of the file itself and the content of `C<...>` are accepted. Other unknown words (product names, acronyms) go to [`tests/resources/spellcheck/stopwords.txt`](../../../tests/resources/spellcheck/stopwords.txt), kept sorted (checked by the hook).
- A stopword matches as written or in lowercase: the entry `libSSH` does not accept `LIBSSH`. Fix the case in the POD rather than adding a variant; a command name goes in `C<...>`.

## Checking

`--plugin=<plugin> --mode=<mode> --help` prints the plugin description, the global, output and access-method options, then the mode section. Read it once: every option of the mode is there, with its default.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| Hook: `contains help that is written as --warning-* or --critical-*` | A grouped threshold item | One item per threshold. |
| Spellcheck fails on a word already in `stopwords.txt` | Different case | Write the POD with the case of the entry. |
| The documented default differs from the behaviour | The POD was not updated with `*_default` | Copy the declaration. |
| An option missing from `--help` | Declared but not documented in the POD of the declaring file | Document it next to its declaration. |

## Reference implementations

- Mode: [veeam vbr jobs](../../../src/apps/backup/veeam/vbr/restapi/mode/jobs.pm) (filters, discovery line, status and numeric thresholds).
- Custom mode: [veeam vbr custom](../../../src/apps/backup/veeam/vbr/restapi/custom/api.pm).
