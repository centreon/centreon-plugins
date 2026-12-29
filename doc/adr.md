# Architecture Decision Records

How to write and change an ADR, for whoever proposes or challenges a structural decision. An ADR records one decision taken by the team on the architecture of the plugins: the context, the decision, its consequences and the facts that would reopen it. The Perl stack's scopes and specifics: [`perl/adr/README.md`](perl/adr/README.md).

| Stack | Profile | Index | Template | Glossary |
|---|---|---|---|---|
| Perl | [README](perl/adr/README.md) | [index](perl/adr/index.md) | [template](perl/adr/template.md) | [glossary](perl/glossary.md) |

The index is the only list of ADRs.

## When to write an ADR

An ADR keeps the memory of an architecture decision: there were alternatives, and the reason for the choice must outlive the discussion. Not every strong rule needs one.

**Architecture**, for an ADR, is a choice about the structure of the code (where things live, what may depend on what, which mechanism owns a cross-cutting concern) that the team debated between real alternatives.

Ask these questions in order. The first answer that does not say "next question" gives the rule its home.

| # | Question | Yes | No |
|---|---|---|---|
| 1 | **Tool:** can one of the tools check it? | The tool's config | Next question |
| 2 | **Structure:** does it decide where code lives, what may depend on what, or which mechanism owns a concern? | Next question | One line in the zone's `ARCHITECTURE.md` or a guide |
| 3 | **Alternatives:** did the team weigh at least one real alternative, with its consequences? | Next question | The zone's `ARCHITECTURE.md` or a guide |
| 4 | **Weight:** does it set a dependency rule, would replacing it be a migration, or was the debate worth keeping? | **An ADR** | One line in the zone's `ARCHITECTURE.md` or a guide |

- **Layer file or guide:** a fact or convention of one zone goes in that zone's `ARCHITECTURE.md`. How a topic that spans several zones works, and what goes wrong with it, goes in a [guide](guides.md).
- **A tool could check it, but does not:** still not an ADR. It goes in the layer file or a guide, marked as set in [Where a piece of information goes](documentation.md#where-a-piece-of-information-goes).

## Write an ADR

1. Copy [`perl/adr/template.md`](perl/adr/template.md) to `perl/adr/NNNN-<scope>-<decision-in-kebab-case>.md`, with `NNNN` the next free number and `<scope>` one of the scopes of the [README](perl/adr/README.md), in lowercase.
2. Fill in every section of the template, except `Relates to` when no guide applies. Keep its headings and their order.
3. Add the record to [`perl/adr/index.md`](perl/adr/index.md), under its topic, in the same pull request.
4. Open a pull request. Set the status to `Accepted`, or to `Replaces ADR-NNNN` when the record replaces an earlier one.

## What is expected

- **One decision per record.** Two independent decisions make two ADRs.
- **One scope per record**, so a scope's records can be dropped with its code.
- **Title:** the decision, stated as an imperative, repeated after `ADR-NNNN:` in the heading.
- **Context:** the problem, the current practice and why it is not settled. Name the alternatives weighed and why each lost. End with `Settled in`, linking the pull request or review comment where the question was settled.
- **Decision:** the rule, in a few imperative sentences. Use bold for the words that carry the rule.
- **Consequences:** what changes, what it costs and the known exceptions. An ADR is enforced by review only: a rule the CI can enforce goes in a tool.
- **When to Amend:** the facts that would reopen the decision.
- **Relates to:** links to the guide sections that show how to apply the record.
- **No forward reference:** a record never cites a higher-numbered ADR, except in its `Replaced by ADR-NNNN` status.
- **Cross-references:** link other ADRs and glossary terms with relative links. Define a new term in the glossary rather than in the ADR.
- **Language:** English, short sentences, present tense.

## Change an ADR

- Fix wording, links or facts in place.
- Replace a decision with a new record rather than rewriting it. Set the new record's status to `Replaces ADR-NNNN` and the old record's status to `Replaced by ADR-NNNN`, and update the index.
- When a record is replaced, update the guides listed in its `Relates to` section, and any `ARCHITECTURE.md` line that restates its rule, in the same pull request.
- Delete a record whose rule moves to a tool, a layer file or a guide: remove the file and its index row, update every link to it, and say in the pull request where its content went.
