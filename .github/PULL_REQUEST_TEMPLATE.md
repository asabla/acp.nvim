## Summary

Describe the user-visible result and the reason for the change.

## Validation

List every command and manual Neovim workflow used to validate the change.

## Checklist

- [ ] The change is focused and contains no unrelated refactoring.
- [ ] Behavior changes include regression coverage for success and failure.
- [ ] User-facing Neovim state changes were smoke-tested where applicable.
- [ ] README and Vim help match the implemented behavior.
- [ ] `nvim --clean --headless -l tests/run.lua` passes.
- [ ] `git diff --check` passes.
- [ ] No credentials, logs, generated files, or machine-specific state are
      included.
- [ ] Remaining risks or unverified behavior are described above.
