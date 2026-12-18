# Documentation

How the repository documents itself, for whoever writes or changes a document: each piece of information lives in one place, is reached by one path, and is read by humans and coding agents alike.

## The pieces

| Piece | Where | Holds | Reached |
|---|---|---|---|
| Entry point (agents) | [`AGENTS.md`](../AGENTS.md) | What the repository is, priority of instructions, how to verify a change and its commands, branch and commit conventions, where docs live | Every session started at the repository root |
| Entry point (humans) | [`README.md`](../README.md) | What the plugins are, how to contribute, links | |
| Map | [`ARCHITECTURE.md`](../ARCHITECTURE.md) | Zones, stack, tests, CI; the only list from a folder to its layer file | Linked from `AGENTS.md` |
| Layer files | `ARCHITECTURE.md` in `src/centreon/plugins/`, `src/`, `tests/`, `packaging/` | The zone's structure, flow, rules, tests, reference implementations | Through the zone's routing rule and the map |
| Routing rules (Claude Code) | [`.claude/rules/`](../.claude/rules/); `CLAUDE.md` imports `AGENTS.md` | One zone's `paths:` globs and one sentence linking its layer file | Automatically in Claude Code, when a matching file is read. Other agents follow the map |
| Guides | [`perl/guide/`](perl/guide/README.md) | One cross-cutting topic: rules, then pitfalls | Linked from layer files |
| ADRs | [`perl/adr/`](perl/adr/index.md) | Debated structural decisions and their reason | Through the index |
| Doc-type processes | [`adr.md`](adr.md), [`guides.md`](guides.md); a `README.md` in `perl/adr/` and `perl/guide/` | How to write and change an ADR or a guide | From the ADR index and the guide README |
| Glossary | [`perl/glossary.md`](perl/glossary.md) | Team definitions | Linked from `AGENTS.md` and every layer file |
| READMEs | Next to the code ([`tests/README.md`](../tests/README.md)...) | How to run, build or set up that folder; [`doc/README.md`](README.md) points to this file | When working in the folder |
| Plugin help | The POD at the end of each `.pm` (`--help`) | How to use a plugin, a mode, an option | `--help` |
| Tool configs | `.githooks/`, robocop, yamllint, gitleaks, POD spell check | Every rule a tool checks | Enforced, not read |

Legacy: [`en/`](en/) and [`fr/`](fr/) are being replaced by the pieces above. On conflict, the pieces above win.

## Where a piece of information goes

Ask in this order. The first match gives the information its home.

1. **A tool can check it** → the tool's config. Not checked → one line in the layer file or guide, marked "not yet enforced by a tool" when a tool rule is planned, "enforced in review only" otherwise.
2. **A structural decision the team debated between real alternatives** → an ADR. Full test: [When to write an ADR](adr.md#when-to-write-an-adr).
3. **A fact, a consequence of the zone's architecture, or an undebated convention** → one line in the zone's `ARCHITECTURE.md`.
4. **How a cross-cutting topic works and what goes wrong** → a guide.
5. **When a change is done and the commands that check it** → the [Verification](../AGENTS.md#verification) section of `AGENTS.md`.
6. **How to run, build or set up a folder** → its README.
7. **A term** → the glossary.
8. **How to use a plugin** → its POD.

How to operate the plugins inside Centreon is out of scope. A constraint that this use puts on the code (a renamed metric breaks graph history and Plugin Pack macros, a discovered service is targeted by one attribute) is written as a self-contained sentence, without describing the product.

`.claude/` holds routing rules only: the repository stays complete without it.

## Readable by humans and agents

- Each document says in its first lines what it covers and who reads it, and can be understood without reading another document first.
- Links are relative Markdown links, to files or stable heading anchors. No "see above" without a link.
- No tool-specific syntax in shared documents: the only `@` import is in `CLAUDE.md`.
- Commands are written to be copied as they are.
- Code is not pasted: point to a reference implementation in the repository. Keep a short snippet only when no file shows the pattern.
- No link to external documentation that has to be maintained: the repository documents itself.

## Hard rules

- One place per piece of information. Everything else links to it, never copies it.
- A routing rule holds only its globs and one linking sentence. **No `@` import**: an import in a path-scoped rule loads at session start, whatever the globs.
- One routing rule per zone. Zones do not overlap.
- The map is the only list from a folder to its layer file.
- The ADR index is the only list of ADRs. Guides cite ADRs in their text, never list them. ADRs link back through `Relates to`.
- A README next to the code holds no code rule and no architecture.
- A doc-type README holds how to write that kind of doc, nothing about the code.
- On conflict, the [priority of instructions](../AGENTS.md#priority-of-instructions) decides.

## Writing style

- Layer files: terse factual fragments, no prose, no time words ("today", "for now"), no history. Point to the tool that enforces a rule.
- Guides: see [What is expected](guides.md#what-is-expected).
- ADRs: see [What is expected](adr.md#what-is-expected).
- Everywhere: English, short sentences, present tense. No ticket numbers, customer names, reviewer names or internal tools and channels.

## How to check a change

- Check that every relative link resolves.
- Start a fresh agent session at the repository root, on a clean tree, and ask for a plan touching the changed zone: the agent reaches the zone's layer file from `AGENTS.md`.
- Routing rules: run the same prompt in a headless Claude Code session with project settings only, `claude -p "<prompt>" --setting-sources project --strict-mcp-config --output-format json`, and check that the rule loads the layer file.

## Adding something new

| You add | Also update |
|---|---|
| A zone | Its `ARCHITECTURE.md`, a routing rule, a row in the map |
| A guide | See [Write a guide](guides.md#write-a-guide) |
| An ADR | See [Write an ADR](adr.md#write-an-adr) |
| A tool rule replacing a written rule | Remove the line from the layer file or guide; for an ADR see [Change an ADR](adr.md#change-an-adr) |
| A README | Nothing to copy from it. Link it from the map or the root README when it is an entry point |
| A term | One line in the glossary |
