---
marrow: minor
---

# Let agents and people learn Marrow from the CLI

`marrow help <command>` shows the flags, examples and exit codes of every command, `marrow help manifest` lists the tables `marrow.toml` accepts, and `marrow help --json` prints all of it as data.
Errors, `marrow status` and `marrow doctor` name the next command to run, and `marrow doctor --json` has a `fix` for each check.
`marrow lock` and `marrow doctor` name `marrow.toml` tables that Marrow ignores, and `exec`, `run` and `which` warn when the project is not synced.
`marrow init` templates pin versions the catalog has, so a new project locks without changes.
The `marrow` skill in `skills/marrow` teaches an agent to install Marrow, set up a project and migrate one from devenv.
