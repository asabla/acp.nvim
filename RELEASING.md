# Releasing acp.nvim

This checklist is for maintainers. The release process publishes source tags
and GitHub Releases; there is no compiled artifact or package-registry release.

## Version policy

Use semantic versions and stable tags in the exact form `vMAJOR.MINOR.PATCH`.
The automated release workflow intentionally rejects other tag shapes,
including prerelease suffixes. Add prerelease automation deliberately before
publishing such a tag.

Published tags are immutable. Never move or reuse a release tag; correct a bad
release with a new patch version.

## Prepare the release

1. Start from an up-to-date, clean `main` branch.
2. Confirm that the intended commit passed the complete configured CI matrix.
3. Choose the version from the user-visible compatibility and behavior changes.
4. Update `clientInfo.version` in `lua/acp_nvim/protocol/client.lua` to the
   version without the leading `v`.
5. Update public documentation for any changed behavior, requirements,
   limitations, or migration steps. Remove the pre-release notice only when the
   project is intentionally declaring a stable public API.
6. Review the complete diff and run:

   ```sh
   nvim --clean --headless -l tests/run.lua
   nvim --clean --headless -n -u NONE "+helptags doc" "+qa"
   git diff --check
   ```

7. Commit the preparation as `chore(release): prepare vMAJOR.MINOR.PATCH`, open
   or update its pull request, and wait for CI to pass on the merged commit.

The protocol client version is currently the repository's only maintained
version field. Search for the previous version before tagging so a future
version field is not missed.

## Tag and publish

From the verified release commit on `main`:

```sh
git status --short
git tag -a vMAJOR.MINOR.PATCH -m "vMAJOR.MINOR.PATCH"
git push origin vMAJOR.MINOR.PATCH
```

Pushing the tag starts `.github/workflows/release.yml`. The workflow validates
the tag and protocol client version, reruns the test suite on the oldest
supported Neovim release series and the current stable version, and creates a
GitHub Release with generated notes. It will not create a release when
validation fails.

After the workflow succeeds:

1. Open the GitHub Release and review its generated title and notes.
2. Confirm that the tag targets the intended commit on `main`.
3. Install the tagged revision in a clean Neovim environment and run
   `:checkhealth acp_nvim` plus the quick-start workflow.
4. If a problem is found, leave the published tag intact and prepare a new
   patch release.
