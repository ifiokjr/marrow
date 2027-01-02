---
marrow: minor
---

# Support per-package binary aliases

Declare binary aliases on package entries in both `marrow.toml` and `marrow.profile.toml` using `aliases = { <alias> = "<target>" }`, such as `neovim = { version = "0.13.0", aliases = { vim = "nvim", vi = "nvim" } }`.
Aliases are materialized as direct OS symlinks in `envs/<env-key>/bin/` and profile `gen-<N>/bin/` (or matching launchers for schema-2 wrapped packages), fail closed on unknown target binaries or exact/case-insensitive command collisions, and take effect on `marrow sync` / `marrow profile switch` without changing `marrow.lock`.
