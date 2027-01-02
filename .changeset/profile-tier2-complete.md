---
marrow: minor
---

# Manage dotfiles and per-machine settings in profiles

`marrow.profile.toml` can now manage files under `$HOME`: declare them in `[files]` with a `source` or inline `text`, and `marrow profile switch` links them into place.
Marrow never replaces a file it does not manage, and `marrow profile rollback` restores the previous set of links.
Use `[target.<target>.*]` and `[host.<hostname>.*]` sections to vary packages, environment variables and files by platform or machine, and `[activation.<name>]` steps to run commands after a switch.
Profiles also accept schema 2 recipes such as `git`, `lua-language-server` and `restic`.
Generations that use `[files]` or these launcher-based tools cannot be read by earlier Marrow releases; existing generations keep working.
