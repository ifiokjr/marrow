---
marrow: minor
---

# Add setup steps for preparing a fresh checkout

Declare `[setup.<name>]` steps with optional `inputs`, `outputs`, and `depends_on`, then run `marrow setup` to sync the environment and execute only the steps that are due.
Steps run in dependency order, never execute on directory entry or `marrow sync`, and store per-checkout completion records outside the repository.
Use `marrow setup --check` to see what is due without running anything, and `marrow setup --force` to rerun selected steps.
