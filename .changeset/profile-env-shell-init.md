---
marrow:
  bump: minor
  version: "0.1.0"
---

# Configure shell startup in your Marrow profile

Use `[env]` and `[shell.init]` in `marrow.profile.toml` to set variables and run startup commands in zsh, bash, fish, and Nushell.
Run `marrow profile sync` and `marrow profile switch`, then open a new shell with the Marrow hook enabled.
Use `marrow profile rollback` to restore the previous settings for new shells.
