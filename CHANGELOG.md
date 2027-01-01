# Changelog

All notable changes to this project will be documented in this file.

This changelog is managed by [monochange](https://github.com/monochange/monochange).

## [0.1.1](https://github.com/ifiokjr/marrow/releases/tag/v0.1.1) (2027-01-01)

### Features

#### Install more everyday command-line tools

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #147](https://github.com/ifiokjr/marrow/pull/147) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

The catalog now has 25 more prebuilt tools for user profiles and projects, including fzf, Nushell, zoxide, tmux, Neovim, lazygit, kubectl and Helm.
Most support Apple silicon Macs and Linux on x86_64 and arm64. fish has Linux builds only, and tuckr has an x86_64 Linux build only.

#### Point environment variables at the project and its packages

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #146](https://github.com/ifiokjr/marrow/pull/146) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Write `{root}` or `{package:<name>}` in an `[env]` value to export the project root or a declared package's install directory, and list project directories in `PATH = ["{root}/.bin"]` to add them to the search path.
`marrow sync` resolves the references on each machine, so entering the directory stays as fast as before. Write `{{` and `}}` for literal braces.
Activation also exports `MARROW_ENV_DIR` next to `MARROW_PROJECT_ROOT`. Run `marrow sync` once in each project after upgrading.

#### Sync and activate standalone Go tools

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #145](https://github.com/ifiokjr/marrow/pull/145) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Declare Go CLI tools under `[tools.go]` alongside npm and Python tools, then run `marrow lock` and `marrow sync` to install them into the project environment.
`marrow sync` verifies each locked prebuilt GitHub release archive and its embedded Go build information, caches the executable in the store, and links its command onto the project `PATH`.
Shell activation, `marrow exec`, and `marrow run` verify the linked executable offline without downloading or building from source.

#### Add 27 project tools to the catalog

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #147](https://github.com/ifiokjr/marrow/pull/147) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Pin Rust, Solana, Swift, build, security and infrastructure tools in `[packages]`, including `cargo-audit`, `pina`, `surfpool`, `swiftlint`, `ninja`, `protobuf` and `sops`.
Every recipe pins a SHA-256 for each platform it covers. Most support Apple silicon and both Linux architectures, while `cmake` and `swiftformat` are macOS only for now.

#### Pin Solana and Anchor in your project

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #144](https://github.com/ifiokjr/marrow/pull/144) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

Add `solana = "4.4.2"` and `anchor = "1.2.2"` under `[packages]` in `marrow.toml` on Linux x86_64 or Apple silicon.
Solana 4.4.2 includes the local test validator and both SBF commands. Solana 4.5.0-rc.1 omits the SBF commands.

### Fixes

#### Align init templates with bundled recipes

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #148](https://github.com/ifiokjr/marrow/pull/148)

The `minimal`, `rust`, `deno`, and `pnpm` templates created by `marrow init` now pin the same package versions as the bundled recipes, drop the unavailable `just` package from `rust`, and declare `pnpm` in `pnpm`.
Each template also includes a `check` script that runs right after `marrow sync` in an empty project.

#### Make the installer work on a first run

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #143](https://github.com/ifiokjr/marrow/pull/143) · _Related issues:_ [#135](https://github.com/ifiokjr/marrow/issues/135)

`curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh | sh` now installs the latest release without calling the rate-limited GitHub API.
When GitHub CLI is missing or logged out, the installer continues after the SHA-256 check and says that build provenance was not checked. A failed provenance check still stops the install.
Each failed download names the file and URL.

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
