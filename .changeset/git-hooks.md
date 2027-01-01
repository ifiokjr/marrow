---
marrow:
  bump: minor
  version: "0.1.0"
---

# Install Git hooks safely and run ordered checks

`marrow hooks install` now writes its hooks where Git reads them, so it works from a linked worktree and with `core.hooksPath` set, and the hooks run in the project's pinned environment without `marrow` on `PATH`.
A hook in `[hooks]` can list several checks that run in order and stop at the first failure, and a `pre-commit` check can take `files` to receive only the staged files that match.
`marrow hooks install` now refuses to replace a hook it did not write: pass `--force` to save that hook, and run `marrow hooks uninstall` to remove Marrow's hooks and restore it.
