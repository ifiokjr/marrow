# Marrow Manifest Specification

This document specifies the exact TOML schemas parsed by the Marrow CLI:

1. `marrow.toml` — Project environment manifest (Tier 1)
2. `marrow.lock` — Deterministic project lockfile
3. `packages/<name>.toml` — Package catalog manifest
4. `marrow.profile.toml` — User profile manifest (Tier 2, planned)
5. `marrow.machine.toml` — Machine configuration manifest (Tier 3, planned)

All files are strict UTF-8 TOML v1.0. Unknown keys in strict validation mode produce actionable diagnostics rather than being silently ignored.

---

## 1. `marrow.toml` (Project Manifest)

Lives at the root of a repository. Declares the exact packages, isolation policy, ecosystem bin hooks, environment variables, zero-prefix scripts, and Git hooks for the project.

### Complete Example

```toml
[project]
name = "example"
description = "Example polyglot project managed by Marrow"

[isolation]
mode = "overlay" # "overlay" or "strict"
restore = true

[registries]
default = "packages"
mirrors = []

[packages]
jq = "1.8.2"
ripgrep = "16.0.0"

[ecosystems.pnpm]
enabled = true
expose_bins = true

[ecosystems.npm]
enabled = false
expose_bins = true

[ecosystems.deno]
enabled = false
expose_bins = false

[ecosystems.rust]
enabled = false

[env]
MY_VAR = "value"

[scripts]
"lint:format" = "dprint check"
dev = { cmd = "deno task dev", shell = "sh", description = "Run dev server" }

[hooks]
"pre-commit" = "lint:format"
"pre-push" = "test"
```

### Section Reference

#### `[project]`
| Key | Type | Required | Description |
| --- | --- | --- | --- |
| `name` | `string` | Yes | Project identifier (lowercase alphanumeric, `-`, `_`). |
| `description` | `string` | No | Human-readable summary shown in `marrow info`. |

#### `[isolation]`
| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `mode` | `"overlay" \| "strict"` | `"overlay"` | `"overlay"` prepends `<env-key>/bin` and enabled ecosystem bins to the current `PATH`. `"strict"` replaces `PATH` with only `<env-key>/bin`, enabled ecosystem bins, and minimal OS POSIX utilities (`/usr/bin:/bin`). |
| `restore` | `bool` | `true` | Snapshot overwritten environment variables on entry and restore them cleanly when leaving the directory tree. |

#### `[registries]`
| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `default` | `string` | `"packages"` | Default package registry path (local directory or remote registry URL/ref) used to resolve `[packages]`. |
| `mirrors` | `string[]` | `[]` | Ordered fallback mirror base URLs tried if upstream asset download fails. Downloaded blobs must still match the pinned SHA-256 in `marrow.lock`. |

#### `[packages]`
A flat table mapping `<package-name>` to a version string:

```toml
[packages]
ripgrep = "16.0.0"
fd = "10.5.2"
jq = "1.8.2"
```

Each key corresponds to `<registry>/<package-name>.toml`. The version value must match the package manifest version (or resolved catalog version when locking).

#### `[ecosystems.<name>]`
Controls language-ecosystem binary exposure and integration inside the materialized view. Supported ecosystems: `pnpm`, `npm`, `deno`, `rust`.

| Table | Keys | Description |
| --- | --- | --- |
| `[ecosystems.pnpm]` | `enabled: bool`, `expose_bins: bool` | When `enabled` and `expose_bins` are true, exposes `<project>/node_modules/.bin` and pnpm-managed bins inside the environment view. |
| `[ecosystems.npm]` | `enabled: bool`, `expose_bins: bool` | Exposes `<project>/node_modules/.bin` for npm workspaces. |
| `[ecosystems.deno]` | `enabled: bool`, `expose_bins: bool` | Configures Deno cache/environment integration and optional Deno bin exposure. |
| `[ecosystems.rust]` | `enabled: bool` | Configures Cargo/Rust environment integration (`CARGO_HOME` / workspace target ergonomics without overriding `mbx` if active). |

> **Note on the `rustup` catalog package:** `packages/rustup.toml` installs only the standalone `rustup` manager binary (the versioned `static.rust-lang.org` `rustup-init` binary materialized under the name `rustup`, so it runs in manager mode rather than installer mode). It does **not** include `cargo`/`rustc`/`rustfmt`/`clippy` proxy symlinks, Rust toolchains, target SDKs, automatic toolchain installation, or shell config changes. Linux targets pin the official `-gnu` binaries so `rustup`'s compile-time default host triple matches glibc Linux hosts (Alpine/musl hosts are not covered by this recipe). Unpinned version resolution fetches `rustup-init.sha256`, matches its `*./rustup-init` entry by distribution basename without downloading the binary at lock time, and fails visibly instead of falling back to download-and-hash if the upstream checksum is unavailable, invalid, or unmatched.

`marrow deps [npm|pnpm|deno]` runs frozen dependency installation explicitly from the project root using only a locked, verified manager binary from the synced environment (no ambient fallback, no automatic install on `cd` or `sync`). When no manager argument is given, exactly one of `npm`, `pnpm`, or `deno` must be enabled. It requires:

- `marrow.lock` matching the host target, with a unique lock entry declared in `[packages]` (valid SHA-256 and matching `store_key`) providing the manager binary (and `node` for `npm`).
- The resolved package binary present inside that package's immutable store directory, and `<env-key>/bin/<name>` pointing to it via symlink (same-name `[scripts]` wrappers and untracked files are rejected).
- A frozen project lockfile at the project root.

For `npm`, `marrow deps` executes the pinned `node` interpreter directly with the pinned `npm` binary and sets child `PATH` to the pinned store bin directory plus `/usr/bin:/bin`, preventing `PATH` overrides from project `[env]`, `node_modules/.bin`, or ambient `PATH`. It applies the same restricted `PATH` for `pnpm` and `deno`. It executes:

- `<pinned node> <pinned npm> ci --ignore-scripts --no-audit --no-fund` (requires `package-lock.json` or `npm-shrinkwrap.json`)
- `<pinned pnpm> install --frozen-lockfile --ignore-scripts` (requires `pnpm-lock.yaml`)
- `<pinned deno> install --frozen` (requires `deno.lock`, without granting scripts)

#### `[env]`
Flat map of `KEY = "value"` string pairs exported when the environment is active and restored/unset on exit when `isolation.restore = true`.

#### `[scripts]`
Declares zero-prefix project commands materialized as executables directly inside `<env-key>/bin/<script-name>`.

Two forms are supported:

1. **Shorthand string** (runs via `sh`):
   ```toml
   [scripts]
   "lint:format" = "dprint check"
   ```
2. **Detailed inline table**:
   ```toml
   [scripts]
   dev = { cmd = "deno task dev", shell = "sh", description = "Run dev server" }
   check-all = { cmd = "cargo nextest run", shell = "bash", description = "Run workspace tests" }
   inspect = { cmd = "ls | where type == file", shell = "nu", description = "Nushell inspection" }
   codegen = { cmd = "scripts/gen.ts", shell = "deno", description = "Run TypeScript generator" }
   ```

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `cmd` | `string` | Required | Command body (or script path when `shell = "deno"`). Forwarded CLI arguments (`"$@"`) are appended automatically. |
| `shell` | `"sh" \| "bash" \| "nu" \| "deno"` | `"sh"` | Interpreter used by the materialized wrapper executable. |
| `description` | `string` | `""` | Shown in `marrow scripts` and help output. |

> **Script naming**: Colons (e.g., `lint:format`, `test:unit`) and hyphens are valid executable names on POSIX filesystems. On Windows (Milestone 2), colons are mapped via shell aliases/functions while hyphenated forms remain directly executable.

#### `[hooks]`
Maps Git hook names (`"pre-commit"`, `"commit-msg"`, `"pre-push"`, `"post-checkout"`, etc.) to either a `[scripts]` key or an inline shell command:

```toml
[hooks]
"pre-commit" = "lint:format"
"pre-push" = "test"
```

When the hook value matches a key in `[scripts]`, Marrow invokes that materialized script directly inside `<env-key>/bin`.

---

## 2. `marrow.lock` (Deterministic Lockfile)

Generated by `marrow lock` and committed to version control. Pins exact release tags, asset filenames, download URLs, SHA-256 digests, and recipe `attestation` metadata (not enforced at runtime) so `marrow sync` never performs floating lookups.

```toml
version = 1
manifest_sha256 = "<sha256-of-marrow.toml>"

[[package]]
name = "ripgrep"
version = "16.0.0"
tag = "16.0.0"
repo = "BurntSushi/ripgrep"
source_kind = "github-release"
attestation = "github-provenance"
strip_components = 1
bins = ["rg"]

[package.targets."darwin-arm64"]
asset = "ripgrep-16.0.0-aarch64-apple-darwin.tar.gz"
url = "https://github.com/BurntSushi/ripgrep/releases/download/16.0.0/ripgrep-16.0.0-aarch64-apple-darwin.tar.gz"
sha256 = "5a145656d506714..."

[package.targets."linux-x86_64"]
asset = "ripgrep-16.0.0-x86_64-unknown-linux-musl.tar.gz"
url = "https://github.com/BurntSushi/ripgrep/releases/download/16.0.0/ripgrep-16.0.0-x86_64-unknown-linux-musl.tar.gz"
sha256 = "54268ab4643c00a..."
```

### Lockfile Invariants

- **`marrow lock --offline`**: Resolves strictly from local registry recipes (`packages/<name>.toml`) `[sha256]` (only when the requested version matches `recipe.version`) and unique existing `marrow.lock` entries whose `name`, `version`, `target`, `source_kind` (not `source-build`), and primary `url` match with a valid 64-hex `sha256`. It never fetches `checksum_asset` or downloads artifacts, and fails if no digest is available.
- **Online `marrow lock` digest resolution**: After checking recipe `[sha256]` (when version matches) and any matching existing lock entry, online `lock` fetches `checksum_asset` (when set, regardless of `attestation`) and matches a unique valid SHA-256 for the asset basename (or a single bare 64-hex hash). For absolute-URL assets, checksum fetch/parse failures fail closed; for non-URL release filenames, they fall back to downloading the artifact, computing its SHA-256 locally, and caching it in `blobs/sha256/<digest>`. Unpinned version overrides omit recipe `[sha256]`, so they obtain digests from a matching lock entry, `checksum_asset`, or (for non-URL assets / recipes without `checksum_asset`) download-and-hash fallback.
- **`marrow sync --offline`**: Deterministically reconstructs the environment without network lookups or source builds (incompatible with `--from-source` and manifest `from_source = true`). Reuses matching locks or resolves missing/stale locks offline like `marrow lock --offline`, treats already-installed real `store/` directories as warm hits without reading/rehashing blobs, verifies cached regular-file blob bytes against `lockfile.sha256` before extraction, and rejects corrupt blobs or missing store/blob entries with package-specific errors.
- **Tamper detection & metadata limits**: Before extracting any downloaded or cached blob, Marrow verifies `sha256(bytes) == lockfile.sha256` (case-insensitive 64-hex check) and aborts immediately on mismatch. Installed real `store/` directories are reused directly without rehashing. Recipe `attestation` values are stored as metadata only; GitHub Artifact Attestation / Sigstore / SLSA provenance verification is **not** enforced at runtime, and pinned `[sha256]`/lock digests are not cross-checked against `checksum_asset`.
- **Source builds (`--from-source` / `from_source = true`)**: Record `source_kind = "source-build"`, `attestation = "none"`, and a synthetic `sha256` of `"source-build:<name>:<version>:<cmd>"`. Before running `sh -c <cmd>`, `sync` confirms the lock command matches the resolved recipe `[source_build].cmd`; built outputs are not content-hashed afterward.
- **Trusted inputs**: Review `marrow.toml` (`[registries]`, `from_source = true`), package recipes, committed `marrow.lock`, and upstream HTTPS endpoints (especially for unpinned overrides or download-and-hash fallback).
- **Env keying**: `env-key = hash(marrow.toml || marrow.lock || host_target)`. Any lockfile update produces a fresh, immutable `<env-key>` directory.

---

## 3. `packages/<name>.toml` (Package Catalog Manifest)

Defines how to fetch, verify, extract, link, and (optionally) build a single package.

### Schema

```toml
name = "ripgrep"
version = "16.0.0"
tag = "16.0.0"
description = "Fast line-oriented search tool"
homepage = "https://github.com/BurntSushi/ripgrep"
license = "MIT OR Unlicense"
repo = "BurntSushi/ripgrep"
source_kind = "github-release"
attestation = "github-provenance" # metadata only (not enforced at runtime; provenance verification is planned)
checksum_asset = ""               # optional release filename or HTTPS URL consulted during online lock when unpinned
bins = ["rg"]
strip_components = 1
mirrors = []

[assets]
darwin-arm64 = "ripgrep-{version}-aarch64-apple-darwin.tar.gz"
linux-x86_64 = "ripgrep-{version}-x86_64-unknown-linux-musl.tar.gz"
linux-arm64 = "ripgrep-{version}-aarch64-unknown-linux-musl.tar.gz"
windows-x86_64 = "ripgrep-{version}-x86_64-pc-windows-msvc.zip"

[sha256]
darwin-arm64 = "<lowercase 64-hex sha256>"
linux-x86_64 = "<lowercase 64-hex sha256>"
linux-arm64 = "<lowercase 64-hex sha256>"
windows-x86_64 = "<lowercase 64-hex sha256>"

[source_build]
kind = "cargo"
cmd = "cargo install --locked --git https://github.com/BurntSushi/ripgrep --tag {tag}"
```

### Field Rules

- **Template placeholders**: `{version}` expands to `version`; `{tag}` expands to `tag`. Both are allowed in `[assets]`, `checksum_asset`, and `[source_build].cmd`.
- **Supported archive/binary formats**:
  - `.tar.gz` / `.tgz` — extracted with `strip_components` path segments stripped.
  - `.zip` — extracted with `strip_components` path segments stripped.
  - `.gz` (single-file gzip, e.g., `taplo-darwin-aarch64.gz`) — decompressed directly to `<store>/<bins[0]>` and marked executable (`0755`).
  - Raw executable (no archive extension, or `.exe` on Windows, e.g., `jq-macos-arm64`, `shfmt_v3.15.0_darwin_arm64`, `biome-darwin-arm64`) — copied/hardlinked to `<store>/<bins[0]>` (or `<bins[0]>.exe`) and marked executable (`0755`).
- **Binary resolution in store**: For each entry `b` in `bins`, Marrow looks for `<store>/<b>` first, then `<store>/bin/<b>` (supporting standard Unix archive layouts such as GitHub CLI `gh`), and creates `<env-key>/bin/<b> -> <resolved-store-path>`.
- **Target omission**: If upstream does not publish a binary for a given target (e.g., `linux-arm64`), omit that key from `[assets]` and `[sha256]` rather than guessing a filename.
- **Registry index (`packages/index.toml`)**: Lists registry metadata and every available package entry with its version and relative manifest path for fast discovery without scanning the directory.

---

## 4. `marrow.profile.toml` (Tier 2 — User Profile, Partial)

Lives at `$XDG_CONFIG_HOME/marrow/marrow.profile.toml`, falling back to `~/.config/marrow/marrow.profile.toml` (or an explicit path passed to `marrow profile plan [path]` / `marrow profile sync [path]` / `marrow profile switch [path]`). Currently, read-only tool planning, explicit store preparation (`profile sync`), and reversible package-only bin generations are implemented for the host target; declarative shell, environment, and dotfile management are planned, so this is not yet a full Home Manager replacement.

### Supported Example

```toml
[profile]
name = "ifiok"
shell = "zsh"

[registries]
default = "packages"
mirrors = []

[packages]
ripgrep = "16.0.0"
fd = "10.5.2"
bat = "0.27.0"
starship = "1.28.1"
atuin = "18.30.1"
gh = "2.108.0"
```

`marrow profile plan [path] [--target <triple>]` is read-only. It resolves registries strictly from:

1. `MARROW_REGISTRY`, when explicitly set.
2. `[registries].default` resolved relative to the profile manifest directory (or verbatim when absolute).
3. A bundled `packages/` directory next to the `marrow` executable (`<exe_dir>/../packages` and `<exe_dir>/packages`).

User profile planning, syncing, and switching never consult an implicit current project directory or fall back to `./packages` relative to the current working directory. `plan` verifies exact pinned package versions and SHA-256 recipe metadata for the target, and prints sorted packages with their state (`cached (store)`, `cached (blob)`, or `download`) and `sha256` digest without printing raw asset URLs. It performs no network requests, writes no files, and executes no hooks or shell init.

`marrow profile sync [path] [--offline]` explicitly prepares pinned prebuilt host packages in the normal content-addressed store without activating them:

- Enforces the host target (rejects `--target`) and reuses the same scoped profile-only recipe discovery and exact version/SHA-256 pin validation as `profile plan` (no project files, no CWD `./packages` fallback, no `marrow.lock` or `envs/` generation).
- Preflights all recipes, exact pins, SHA-256 digests, download URLs (HTTPS-only), binary names, exact and case-insensitive binary collisions, and real store directory types before performing any network download or extraction.
- Treats already-installed real store package directories as warm cache hits with no artifact I/O, no blob reads or rehashing, and no network requests.
- In `--offline` mode, restores missing store packages strictly from regular-file cached blobs whose bytes match the pinned SHA-256, failing closed on missing or corrupt blobs without network activity.
- In online mode, reuses verified cached blobs or downloads pinned prebuilt artifacts using Marrow's existing HTTPS-only and GitHub-only `GITHUB_TOKEN` protections, verifying SHA-256 digests before atomic store extraction.
- Never runs hooks, source builds, or installed tools, and never writes shell rc files, profile state directories, generations, or `current` (leaving any active `current` generation untouched on success or failure).

`marrow profile switch [path]` activates an immutable package-only bin generation for already-installed pinned packages on the host target only:

- Uses the same scoped recipe discovery as `profile plan`, performs no network requests, executes no recipes or target artifacts, and makes no shell/dotfile/service changes.
- Fails before creating or changing `current` if any pinned package is absent from the store (reporting what is missing), if a package root in the store is a symlink (including a symlink to a sibling package) rather than a direct real directory, if any declared binary name is unsafe or collides (exact or case-insensitive), if any declared binary is missing, dangling, escapes its package directory, is not a regular file, or is not effectively executable for the current user, or if `current` is a foreign or corrupt entry. Valid internal symlinks that resolve to an effectively executable regular file inside the same package directory (such as `npm`) are retained.
- Stages immutable generations under `$XDG_STATE_HOME/marrow/profile/gen-<N>` (falling back to `$HOME/.local/state/marrow/profile/gen-<N>`; the selected base variable must be an absolute path) using exclusive temporary staging paths (never wiping preexisting foreign paths) and atomically replaces the relative `current` symlink only after every declared binary passes validation.
- Serializes concurrent `profile switch` and `profile rollback` writers per profile state directory via a non-blocking exclusive OS file lock (`flock`) on `<state_dir>/.lock` held from before reading `current` through commit/flip; concurrent contenders fail clearly as busy without altering `current` or generation history. The OS releases the lock automatically on writer exit or crash, while foreign non-regular entries at `<state_dir>/.lock` (symlinks, directories, special files) fail closed without deletion (safe recovery: confirm no `marrow profile` writer is running, then inspect and move or remove the foreign entry manually).
- Repeat `switch` calls on the same valid inputs are a no-op (no new generation is created and `current` is untouched) only when the active generation passes validation, has well-formed unique metadata headers, and its recorded bin list matches the planned binaries; malformed or mismatched metadata is rejected.

`marrow profile rollback` restores the previous generation recorded in the active generation's immutable metadata without reading the current source manifest:

- Performs no network requests and never executes target artifacts.
- Acquires the same per-state-directory `<state_dir>/.lock` writer lock before reading `current` (failing clearly as busy on contention and creating no state on a cold missing profile state directory).
- Validates that `current` is a managed symlink to a real `gen-<N>` directory with well-formed unique metadata headers (never following foreign links), revalidates the previous generation's metadata, `bin/` entries, direct real store package roots (rejecting sibling package-root symlinks), canonical store targets inside each package directory, and effective executable permissions, leaving `current` unchanged on any validation failure.
- Atomically flips `current` back to `gen-<M>` using an exclusive temporary symlink without wiping preexisting foreign staging paths.

### Planned (Not Yet Supported)

The sections below are rejected with explicit errors today, along with root keys, unknown keys/sections, and invalid or unavailable pins:

```toml
[env]
EDITOR = "nvim"
PAGER = "less -FRX"

[files]
".gitconfig" = { source = "dotfiles/gitconfig", mode = "0644" }
".config/starship.toml" = { source = "dotfiles/starship.toml", mode = "0644" }

[shell.init]
zsh = """
eval "$(marrow hook zsh)"
eval "$(starship init zsh)"
eval "$(atuin init zsh)"
"""
```

Managing `[env]`, `[files]`, and `[shell.init]` in profile generations remains planned.

---

## 5. `marrow.machine.toml` (Tier 3 — Machine Configuration, Planned)

Lives at `/etc/marrow/marrow.machine.toml` (or tracked in a host dotfiles repo and applied with `marrow machine switch`). Replaces nix-darwin and NixOS for declarative workstation/server state.

```toml
[machine]
hostname = "workstation-01"
target = "darwin-arm64" # or "linux-x86_64" / "linux-arm64"

[packages]
git = "2.48.0"
tailscale = "1.82.0"

[services.caddy]
enabled = true
cmd = "caddy run --config /etc/caddy/Caddyfile"
restart = "on-failure"

[darwin.defaults."com.apple.dock"]
autohide = true
tilesize = 40

[linux.sysctl]
"fs.inotify.max_user_watches" = 524288
```

Like Tier 2, machine switches build a complete generation manifest and service unit set before activating, keeping previous generations available for deterministic rollback (`marrow machine rollback`).
