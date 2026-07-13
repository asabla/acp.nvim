# Recording the README demo

The README animation is generated from `demo.tape` with a deterministic local
ACP harness. It exercises acp.nvim's real transport, session, context,
transcript, structured-diff, and clean-buffer reconciliation paths without
contacting a model provider.

## Requirements

- Neovim 0.10 or newer
- [VHS](https://github.com/charmbracelet/vhs) 0.11 or newer
- Bash
- ffmpeg
- a local snacks.nvim checkout

The recorder looks for snacks.nvim at
`$XDG_DATA_HOME/nvim/lazy/snacks.nvim`, falling back to
`$HOME/.local/share/nvim/lazy/snacks.nvim`. Override that location when needed:

```sh
SNACKS_NVIM_PATH=/path/to/snacks.nvim scripts/demo/record.sh
```

## Outputs

Running the recorder replaces:

- `docs/assets/demo.gif`, the animated README workflow; and
- `docs/assets/demo.png`, a static frame taken from the completed transcript.

The script copies its fixture into `/tmp/acp-nvim-demo`, gives that Neovim
process isolated XDG directories, and removes the workspace when recording
finishes. It refuses to overwrite an existing `/tmp/acp-nvim-demo` directory.
No real harness executable, provider credential, or external network connection
is used.

After recording, watch the entire GIF and inspect the PNG. Confirm that every
stage is legible, the final transcript contains the completed plan and diff,
the temporary workspace is gone, and no personal path or credential appears in
either asset.
