# acp.nvim

`acp.nvim` is being rewritten as a Neovim-native client for coding harnesses
that implement the Agent Client Protocol (ACP).

The first release focuses on one dependable workflow: collect code context,
stage the relevant ranges, send a frozen contextual message to a harness
session, and follow the resulting transcript.

The rewrite starts from a clean implementation. See
[`docs/product.md`](docs/product.md) for the product decisions and first-release
scope established through the design interview.

Implementation guidance lives in [`docs/architecture.md`](docs/architecture.md),
with primary ACP, harness, and Neovim sources recorded in
[`docs/references.md`](docs/references.md).
