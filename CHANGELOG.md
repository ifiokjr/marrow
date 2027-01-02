# Changelog

All notable changes to this project will be documented in this file.

This changelog is managed by [monochange](https://github.com/monochange/monochange).

## [0.1.2](https://github.com/ifiokjr/marrow/releases/tag/v0.1.2) (2027-01-02)

### Features

#### Let agents and people learn Marrow from the CLI

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #168](https://github.com/ifiokjr/marrow/pull/168)

`marrow help <command>` shows the flags, examples and exit codes of every command, `marrow help manifest` lists the tables `marrow.toml` accepts, and `marrow help --json` prints all of it as data.
Errors, `marrow status` and `marrow doctor` name the next command to run, and `marrow doctor --json` has a `fix` for each check.
`marrow lock` and `marrow doctor` name `marrow.toml` tables that Marrow ignores, and `exec`, `run` and `which` warn when the project is not synced.
The `marrow` skill in `skills/marrow` teaches an agent to install Marrow, set up a project and migrate one from devenv.

#### Support per-package binary aliases

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #158](https://github.com/ifiokjr/marrow/pull/158)

Declare binary aliases on package entries in both `marrow.toml` and `marrow.profile.toml` using `aliases = { <alias> = "<target>" }`, such as `neovim = { version = "0.13.0", aliases = { vim = "nvim", vi = "nvim" } }`.
Aliases are materialized as direct OS symlinks in `envs/<env-key>/bin/` and profile `gen-<N>/bin/` (or matching launchers for schema-2 wrapped packages), fail closed on unknown target binaries or exact/case-insensitive command collisions, and take effect on `marrow sync` / `marrow profile switch` without changing `marrow.lock`.

#### Add colon process names and readiness checks

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #160](https://github.com/ifiokjr/marrow/pull/160)

Allow colons in `[processes.<name>]` bare and quoted names (such as `db:start` and `server:up`), matching `[scripts]` naming, while continuing to reject leading/trailing colons, leading hyphens, path separators, whitespace, control characters, and `.` segments.
Add optional `ready_cmd`, `ready_interval_ms` (default `200`, bounds `10..60000`), and `ready_timeout_ms` (default `30000`, bounds `100..600000`) fields so `marrow up` waits for a dependency's readiness probe to exit `0` before starting dependents, and cleanly shuts down started process groups on early exit, timeout, or signal.

#### Pin Flutter and Dart SDKs in marrow.toml

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #154](https://github.com/ifiokjr/marrow/pull/154)

Declare `flutter` or `dart` under `[packages]` in `marrow.toml` to pin and sync verified Flutter and standalone Dart SDK versions on macOS (Apple silicon) and Linux.
`marrow lock` resolves published Flutter and Dart versions from Google's release checksums without downloading the full SDK archives, and `marrow sync` verifies the archive before exposing `flutter` and `dart` on `PATH`.

#### Add groups, .fvmrc, CI SDK reuse, and catalog fallback

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #163](https://github.com/ifiokjr/marrow/pull/163)

Declare optional `[groups.<name>]` tables in `marrow.toml` using the same package pin syntax as `[packages]`, and activate them via repeatable `--group <name>` or `MARROW_GROUPS=a,b` across `lock`, `sync`, `env`, `exec`, `run`, `which`, `status`, and `up` with isolated `env_key` views when active.
Support `flutter = "fvm"` reading exact pinned versions from `.fvmrc` or `.fvm/fvm_config.json` (failing closed on missing, malformed, or floating channels) and opt-in CI SDK reuse via `MARROW_USE_CI_SDK=1` with `FLUTTER_ROOT` or `DART_SDK` using strict version validation.
Fall back to fetching and caching missing default-catalog recipes from GitHub raw (`v<version>` or `MARROW_CATALOG_REF`, capped at 256 KiB, never in `--offline` mode) under `<store_root>/catalog/<ref>/<name>.toml`.

- **Add declarative host tool requirements.** Support optional `[host]` (`requires = [...]`) and `[host.hints]` tables in `marrow.toml` to declare required system tools with no standalone upstream binary. `marrow sync` (online and `--offline`) fails closed with configured hints when any required tool is missing from `PATH`, and `marrow doctor` reports each host check in both human and JSON output, with zero overhead on warm `marrow env` activation.
  _Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #162](https://github.com/ifiokjr/marrow/pull/162)
#### Verify build provenance when locking

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #161](https://github.com/ifiokjr/marrow/pull/161)

`marrow lock` now verifies GitHub build provenance for the 25 catalog packages that pin a signer, and fails if it is missing, rejected or from someone else. `marrow.lock` records what was checked.
The first such lock needs network access and downloads a pinned GitHub CLI (about 15 MB). Later locks reuse the record, offline too, and `marrow sync` does no extra work.
Pass `--dangerously-skip-attestation-verification` to record a package as skipped, or set `require_attestations = true` under `[project]` to refuse any package without a verified record.

#### Add machine configuration with services and rollback

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #166](https://github.com/ifiokjr/marrow/pull/166)

`marrow machine <plan|sync|switch|rollback>` reads `marrow.machine.toml` and manages pinned packages, launchd or systemd services, macOS preferences, Homebrew casks and Linux sysctl settings as one generation.
`switch` restores the previous generation when a step fails, and `rollback` brings back earlier services, settings and macOS preference values. Run as root for system services or as your user for user services.

#### Report what changed during DevEnv migration

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #151](https://github.com/ifiokjr/marrow/pull/151)

`marrow migrate devenv` now reads `devenv.yaml` and `devenv.lock` beside `devenv.nix` and ends with a report of every construct it found: translated, translated with a change, or not translated, each with its file, line, reason and what to do.
`--json` prints the report as data and `--check` exits `1` when anything was not translated.
Packages taken through an input alias such as `custom.mdt` resolve to their recipe and are marked as changed because they use the catalog version; input revisions in `devenv.yaml` and `devenv.lock` do not prove exact package versions. `$DEVENV_ROOT` in a copied script or process becomes `$MARROW_PROJECT_ROOT`.

#### Migrate DevEnv paths to Marrow references

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #152](https://github.com/ifiokjr/marrow/pull/152)

`marrow migrate devenv` now writes `${config.env.DEVENV_ROOT}` in an `env` value as `{root}`, and `${pkgs.protobuf}` as `{package:protobuf}` when the package is in `[packages]`.
In copied scripts and processes, `$DEVENV_PROFILE/bin` becomes `$MARROW_ENV_DIR/bin`, and a tool called as `.devenv/profile/bin/<tool>` is called by its name.
Anything without an exact Marrow equivalent, such as `$DEVENV_PROFILE/lib`, is still copied unchanged and listed in the migration report.

#### Support multiple package registries and fork overrides

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #159](https://github.com/ifiokjr/marrow/pull/159)

Declare named package registries under `[registries]` (local directories, pinned GitHub repositories via `github:owner/repo@<ref>` or `[registries.<name>]`, and self-hosted `https://` recipe directories) and select them per package with `source = "<name>"` in `marrow.toml` (local named registries also work in `marrow.profile.toml`).
Packages in `marrow.toml` also support one-off GitHub fork overrides via `repo = "owner/fork"`, reusing the recipe's release layout while resolving the fork's release digest during `marrow lock`.
Lockfile entries record optional `registry` and `repo` provenance so switching sources or bumping a pinned registry ref invalidates `marrow.lock`, while `marrow sync --offline` and shell activation remain zero-network.

#### Add PostgreSQL package tools

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #156](https://github.com/ifiokjr/marrow/pull/156)

Add `postgresql` to the package catalog with verified checksums for default `19.0.0` and upstream `.sha256` support for other versions such as `16.16.0`.
Install the package and use `initdb`, `pg_ctl`, and `psql` directly from project-owned scripts.

#### Manage dotfiles and per-machine settings in profiles

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #164](https://github.com/ifiokjr/marrow/pull/164)

`marrow.profile.toml` can now manage files under `$HOME`: declare them in `[files]` with a `source` or inline `text`, and `marrow profile switch` links them into place.
Marrow never replaces a file it does not manage, and `marrow profile rollback` restores the previous set of links.
Use `[target.<target>.*]` and `[host.<hostname>.*]` sections to vary packages, environment variables and files by platform or machine, and `[activation.<name>]` steps to run commands after a switch.
Profiles also accept schema 2 recipes such as `git`, `lua-language-server` and `restic`.
Generations that use `[files]` or these launcher-based tools cannot be read by earlier Marrow releases; existing generations keep working.

#### Install git, lua-language-server and restic

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #155](https://github.com/ifiokjr/marrow/pull/155)

You can now add `git`, `lua-language-server` and `restic` under `[packages]` in project manifests and user profiles.
A recipe can expose a command under another name, strip a different number of directories per platform, unpack a single-file `.bz2` download, and start a tool through a small launcher that sets the variables it needs, such as `GIT_EXEC_PATH`.
These recipes declare `schema_version = 2`.
Earlier Marrow releases refuse them and the lock entries they produce, so upgrade Marrow before you add one.

#### Use more existing rust-toolchain.toml files unchanged

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #165](https://github.com/ifiokjr/marrow/pull/165)

Marrow now installs 16 pinned Rust channels, from `1.88.0` to `1.99.1` and dated nightlies up to `nightly-2026-10-21`, with either the `default` or `minimal` profile.
Each accepts the `components` and `targets` its own release offers, such as `rustc-dev`, `llvm-tools` and nightly-only `miri`, and WebAssembly, musl, Windows, Android and iOS targets. A file without a `profile` uses rustup's `default`.
If a channel does not offer a component or target for your host, `marrow lock` names it.

#### Add setup steps for preparing a fresh checkout

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #153](https://github.com/ifiokjr/marrow/pull/153)

Declare `[setup.<name>]` steps with optional `inputs`, `outputs`, and `depends_on`, then run `marrow setup` to sync the environment and execute only the steps that are due.
Steps run in dependency order, never execute on directory entry or `marrow sync`, and store per-checkout completion records outside the repository.
Use `marrow setup --check` to see what is due without running anything, and `marrow setup --force` to rerun selected steps.

#### Use unversioned package names across the catalog

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #157](https://github.com/ifiokjr/marrow/pull/157)

Remove redundant major-version suffixes from package names because `[packages]` already pins an explicit version:

- Unify `postgresql_16` and `postgresql_19` into `postgresql`.
- Remove duplicate `nodejs_24` in favor of `node` (e.g. `node = "24.24.0"`).
- Rename `tailwindcss_4` to `tailwindcss` and `python3` to `python`.
- Map Nix versioned names (`nodejs_<N>`, `postgresql_<N>`, `tailwindcss_<N>`, `python3` / `python3<N>`) to the unified package names during `marrow migrate devenv`.

### Fixes

#### Speed up environment staging and trim CLI binary size

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #157](https://github.com/ifiokjr/marrow/pull/157)

Write staged environment snapshots and `ready` markers directly with exclusive `0600` creation inside the private staging directory instead of invoking per-file `fsync` + atomic rename seven times before the directory swap, cutting cold sync and script-edit re-materialization latency substantially on macOS and Linux.

Also deduplicate generic `Vec.sort_by` instantiations onto the shared string-index sorter and mark cold one-shot commands and parsers `@cold` to keep the native release binary lightweight.

#### Stream package checksum verification during lock and sync

_Owner:_ [@ifiokjr](https://github.com/ifiokjr) · _Review:_ [PR #150](https://github.com/ifiokjr/marrow/pull/150)

`marrow lock` and `marrow sync` now compute the SHA-256 of downloaded and cached package archives incrementally while reading them in small chunks instead of buffering each archive in memory for verification.
A file whose checksum does not match is still rejected before anything is unpacked, with the same error as before.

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
