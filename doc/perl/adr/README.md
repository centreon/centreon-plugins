# Perl ADRs

What is specific to the ADRs of the Perl plugins, for whoever writes or reviews one. The process is in [`doc/adr.md`](../../adr.md).

## Scopes

One scope per record, matching a zone of the [map](../../../ARCHITECTURE.md):

| Scope | Zone |
|---|---|
| `framework` | `src/centreon/plugins/` |
| `plugins` | Plugins, modes, custom modes, shared vendor code |
| `tests` | `tests/` |
| `packaging` | `packaging/`, `dependencies/` |

A record may cite a record of another scope only when its decision depends on it.

## Index order

Rows are grouped by topic, then by scope in the order of the table above.

## Tools

A rule that a hook of [`.githooks/`](../../../.githooks/), `robocop`, `yamllint` or `gitleaks` can check is not an ADR.
