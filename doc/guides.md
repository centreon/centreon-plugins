# Guides

How to write and change a guide, for whoever documents a cross-cutting topic. A guide is the entry point to a topic that spans several files or zones (counters, metrics, HTTP APIs, SNMP, discovery...): it explains how that part works as a whole and flags the pitfalls. It complements the [ADRs](adr.md), which fix structural decisions, and links to them. The Perl stack's guides and their specifics: [`perl/guide/README.md`](perl/guide/README.md).

The layer files point to the guides that concern them. An ADR points to the guides that apply it in its `Relates to` section.

## What a guide is not

- **Not a layer map.** The inside of a zone is described by that zone's `ARCHITECTURE.md`.
- **Not a decision.** A decision that meets the [ADR criteria](adr.md#when-to-write-an-adr) is an ADR. A guide cites it.
- **Not a how-to-run.** Running, building or setting up a folder is the job of the `README.md` next to the code.
- **Not a glossary.** Terms are defined in the [glossary](perl/glossary.md). A guide links to them.
- **Not a user manual.** How to use a plugin is its POD (`--help`).

## Write a guide

1. Create `<topic>.md` in [`perl/guide/`](perl/guide/), in kebab case.
2. Link the guide from the `ARCHITECTURE.md` of each zone it concerns, in the same pull request.
3. Add the guide to the `Relates to` section of each ADR it applies, in the same pull request.
4. Add the terms it introduces to the glossary.
5. Open a pull request.

## What is expected

- **One topic per guide.** It answers "how does this work across the repository, and what goes wrong".
- **Readable alone:** the first lines say what the guide covers and who reads it; every term links to the glossary on first use.
- **Rules first:** the constraints a developer must not break come first, separate from the recommendations, then the pitfalls (symptom, cause, fix).
- **Cite, never list:** cite an ADR in the sentence where its rule applies. Never add a list of ADRs: the index is the only list.
- **Link, never copy:** point to a real file of the repository rather than pasting its code. Keep a short snippet only when no file shows the pattern. Never copy a tool's configuration, an ADR or another guide.
- **Tools rule:** a rule a tool can check lives in the tool's configuration. The guide names the tool, not the rule's details.
- **No history:** what the code was, or how it was migrated, belongs in git.
- **Short:** aim for fewer than 80 lines. A guide that grows splits by topic or by audience.
- **Language:** English, short sentences, present tense.

## Change a guide

- Fix wording, links or facts in place.
- When the guide starts or stops applying a record, update that ADR's `Relates to` section in the same pull request.
- When a cited record is replaced, cite the new record.
- When a guide is renamed or removed, update the `ARCHITECTURE.md` files and the ADRs that link to it.
