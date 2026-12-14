# Perl guides

What is specific to the guides of the Perl plugins, for whoever writes or changes one. The process (what a guide is, how to write and change one) is in [`doc/guides.md`](../../guides.md).

- **Layer files** that link the guides: [framework](../../../src/centreon/plugins/ARCHITECTURE.md), [plugins](../../../src/ARCHITECTURE.md), [tests](../../../tests/ARCHITECTURE.md), [packaging](../../../packaging/ARCHITECTURE.md).
- **Tools:** the pre-commit hooks of [`.githooks/`](../../../.githooks/) (compilation, license header, constants, forbidden functions, POD spelling), `robocop`, `yamllint`, `gitleaks`.
- **Decisions:** the [ADR index](../adr/index.md); terms: the [glossary](../glossary.md).
- **Citing an ADR:** `[ADR-0001](../adr/0001-….md)`.
- **Reference implementations:** link a file under `src/` or `tests/` that shows the pattern, chosen among recent code that follows the layer file's rules.
