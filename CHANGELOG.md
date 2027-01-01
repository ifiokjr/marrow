# Changelog

All notable changes to this project will be documented in this file.

This changelog is managed by [monochange](https://github.com/monochange/monochange).

## [0.1.0](https://github.com/ifiokjr/marrow/releases/tag/v0.1.0) (2027-01-01)

### Changed

#### Install Git hooks safely and run ordered checks

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #139](https://github.com/ifiokjr/marrow/pull/139) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

`marrow hooks install` now writes its hooks where Git reads them, so it works from a linked worktree and with `core.hooksPath` set, and the hooks run in the project's pinned environment without `marrow` on `PATH`.
A hook in `[hooks]` can list several checks that run in order and stop at the first failure, and a `pre-commit` check can take `files` to receive only the staged files that match.
`marrow hooks install` now refuses to replace a hook it did not write: pass `--force` to save that hook, and run `marrow hooks uninstall` to remove Marrow's hooks and restore it.

#### Install Marrow with its package catalog

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #138](https://github.com/ifiokjr/marrow/pull/138) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Prebuilt archives support Linux (x86_64 and arm64) and macOS (Apple silicon).
The installer checks SHA-256 and verifies build provenance when GitHub CLI is available.

#### Configure shell startup in your Marrow profile

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #140](https://github.com/ifiokjr/marrow/pull/140) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Use `[env]` and `[shell.init]` in `marrow.profile.toml` to set variables and run startup commands in zsh, bash, fish, and Nushell.
Run `marrow profile sync` and `marrow profile switch`, then open a new shell with the Marrow hook enabled.
Use `marrow profile rollback` to restore the previous settings for new shells.

#### Start project processes with marrow up

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #136](https://github.com/ifiokjr/marrow/pull/136) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Declare processes in `marrow.toml` and run `marrow up` to start them in the project's pinned environment.
Name a process to start it with its dependencies. Each output line shows the process name, and Ctrl-C stops the whole group.
