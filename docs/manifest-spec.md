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

#### Standalone npm and Python tools

Use exact upstream versions to put commands on the project `PATH`. The [runnable example](../README.md#run-npm-and-python-commands-in-an-empty-folder) needs only this `marrow.toml` to start.

```toml
[tools.npm]
cowsay = "1.6.0"

[tools.python]
httpie = "3.2.4"
```

Each key names a package. Only the requested package supplies commands, even when a dependency also ships executables. Use one table per provider and one entry per package. Ranges, tags like `latest`, custom aliases and install commands are rejected.

- **npm** accepts lowercase names, including quoted `"@scope/name"`, and exact semantic versions. Packages and dependencies must come from the public npm registry. Install scripts are disabled. Each `bin` must be a plain Node script with a `#!/usr/bin/env node` or `#!/usr/bin/node` shebang. All declared names are exposed, including `cowthink` for `cowsay`. The names `node` and `npm` are reserved for npm tools.
- **Python** accepts distribution names and exact PEP 440 versions. Names are lowercased and runs of `.`, `-` and `_` become one hyphen, so `My_Tool` and `my.tool` conflict. The whole dependency graph needs compatible PyPI wheels. Marrow exposes the distribution's `console_scripts`, such as `http`, `https` and `httpie`.

Tools must provide at least one command. Sync rejects duplicate names, including case-only differences, across tools, package binaries, project scripts and Rust toolchain commands.

1. Run `marrow lock` on the native macOS or Linux host to pin dependencies and private runtimes in `marrow.lock`. Marrow uses its own catalog's Node/npm and uv/CPython without adding those runtimes to `PATH`.
2. Run `marrow sync` to install or verify the locked trees and publish command wrappers. A missing or stale tool lock requires an explicit `marrow lock` first.
3. On directory entry the shell hook checks the matching snapshot, wrappers, aliases and local launcher metadata. It skips the full dependency scan and never downloads or installs tools. A missing or stale snapshot stays inactive.

For an older npm snapshot without the command record, run `marrow sync --offline` in the project, then leave and re-enter. A matching lock and intact local installations suffice. `marrow lock --offline` can reuse existing pins but cannot resolve new tools.

Standalone tools need no `package.json`, `pyproject.toml` or native lockfile and leave project dependencies alone. Use `[ecosystems.npm]` and `marrow deps npm` separately for a project's own locked npm dependencies.

#### Standalone Go tools (lock only)

```toml
[tools.go]
"github.com/google/yamlfmt/cmd/yamlfmt" = "v0.21.0"
```

`marrow lock` accepts a quoted GitHub command import path and an exact `v`-prefixed release tag. It pins a unique matching prebuilt archive and its GitHub SHA-256 for the target. `from_source = true` is unsupported. A project containing a Go tool cannot sync or activate, even alongside npm or Python tools. Keep this declaration separate from the runnable example.

#### `[ecosystems.<name>]`
Controls language-ecosystem binary exposure and dependency management. Supported ecosystems: `pnpm`, `npm`, `deno`, `go`, `rust`.

| Table | Keys | Description |
| --- | --- | --- |
| `[ecosystems.pnpm]` | `enabled: bool`, `expose_bins: bool` | When `enabled` and `expose_bins` are true, exposes `<project>/node_modules/.bin` and pnpm-managed bins inside the environment view. |
| `[ecosystems.npm]` | `enabled: bool`, `expose_bins: bool` | Exposes `<project>/node_modules/.bin` for npm workspaces. |
| `[ecosystems.deno]` | `enabled: bool`, `expose_bins: bool` | Configures Deno cache/environment integration and optional Deno bin exposure. |
| `[ecosystems.go]` | `enabled: bool` | Enables explicit `marrow deps go [--offline]` with the locked Go SDK. |
| `[ecosystems.rust]` | `enabled: bool`, `toolchain: string` | Set `enabled = true` and `toolchain = "rust-toolchain.toml"` to select the project's locked Rust toolchain. |

> **Note on the `rustup` catalog package:** `packages/rustup.toml` installs only the standalone `rustup` manager binary (the versioned `static.rust-lang.org` `rustup-init` binary materialized under the name `rustup`, so it runs in manager mode rather than installer mode). It does **not** include `cargo`/`rustc`/`rustfmt`/`clippy` proxy symlinks, Rust toolchains, target SDKs, automatic toolchain installation, or shell config changes. Linux targets pin the official `-gnu` binaries so `rustup`'s compile-time default host triple matches glibc Linux hosts (Alpine/musl hosts are not covered by this recipe). Unpinned version resolution fetches `rustup-init.sha256`, matches its `*./rustup-init` entry by distribution basename without downloading the binary at lock time, and fails visibly instead of falling back to download-and-hash if the upstream checksum is unavailable, invalid, or unmatched.

`marrow deps [npm [--offline]|pnpm|deno]` runs frozen dependency installation explicitly from the project root using only a locked, verified manager binary from the synced environment (no ambient fallback, no automatic install on `cd` or `sync`). When no manager argument is given, exactly one of `npm`, `pnpm`, or `deno` must be enabled. It requires:

- `marrow.lock` matching the host target, with a unique lock entry declared in `[packages]` (valid SHA-256 and matching `store_key`) providing the manager binary (and `node` for `npm`).
- The resolved package binary present inside that package's immutable store directory, and `<env-key>/bin/<name>` pointing to it via symlink (same-name `[scripts]` wrappers and untracked files are rejected).
- A frozen project lockfile at the project root.

For `npm`, `marrow deps` executes the pinned `node` interpreter directly with the pinned `npm` binary and sets child `PATH` to the pinned store bin directory plus `/usr/bin:/bin`, preventing `PATH` overrides from project `[env]`, `node_modules/.bin`, or ambient `PATH`. It applies the same restricted `PATH` for `pnpm` and `deno`. It executes:

- `<pinned node> <pinned npm> ci [--offline --no-update-notifier] --ignore-scripts --no-audit --no-fund` (requires `package-lock.json` or `npm-shrinkwrap.json`)
- `<pinned pnpm> install --frozen-lockfile --ignore-scripts` (requires `pnpm-lock.yaml`)
- `<pinned deno> install --frozen` (requires `deno.lock`, without granting scripts)

Run `marrow deps npm` once online to populate npm's cache. Then `marrow deps npm --offline` reinstalls from that cache and disables npm's own update check to avoid contacting the registry. A missing required package fails the install and Marrow returns npm's exit code. Specify `npm` explicitly for offline installs even when it is the only enabled manager.

#### Go modules

For a single module with public dependencies, declare the SDK and enable Go in `marrow.toml`.

```toml
[packages]
go = "1.27.5"

[ecosystems.go]
enabled = true
```

Run `marrow lock`, `marrow sync`, then `marrow deps go`. Only the explicit dependency command populates the project cache. It runs `go mod download all` followed by `go mod verify` using private `-modfile` copies of the regular `go.mod` and `go.sum` files at the project root. If Go changes either copy, the command fails and leaves the originals untouched. Review and update the native files separately. Workspaces are ignored and `replace` directives are unsupported.

Online mode uses `https://proxy.golang.org` and `sum.golang.org`. Only use it for module paths you can disclose to those services. Run `marrow deps go --offline` to verify a populated cache without proxy or checksum database access. Missing modules and mismatched hashes fail.

The command uses `GOTOOLCHAIN=local`, `GOENV=off` and `GOWORK=off` and ignores host and project environment overrides. Under `.marrow/go/`, it keeps `GOPATH` in `path/`, `GOMODCACHE` in `mod/` and `GOCACHE` in `cache/`. Keep these directories private (0700) and free of links. No tools are installed.

#### Rust toolchains

Set `enabled = true` and `toolchain = "rust-toolchain.toml"` under `[ecosystems.rust]`. In the project root, create `rust-toolchain.toml` with both fields below.

```toml
[toolchain]
channel = "1.98.0"
profile = "default"
```

The explicit `default` profile is available for these pinned channels.

- Stable releases include `1.96.0`, `1.98.0` and `1.98.1`.
- Dated nightlies include `nightly-2023-10-22`, `nightly-2026-09-07`, `nightly-2026-09-15` and `nightly-2026-10-21`.

The six default components provide rustc (including rustdoc), Cargo, the host standard library, documentation, rustfmt and Clippy. Marrow rejects other releases, floating channels such as `stable`, partial versions such as `1.98` and local paths.

For `1.98.0` only, you can choose `minimal` and add components or targets to either profile. For example, this installs the compiler, Cargo, rustdoc, the host standard library, formatting and lint tools, and the standard library for WebAssembly.

```toml
[toolchain]
channel = "1.98.0"
profile = "minimal"
components = ["clippy", "rustfmt"]
targets = ["wasm32-unknown-unknown"]
```

- `minimal` starts with `cargo`, `rustc`, `rustdoc` and the host standard library.
- `components` accepts `cargo`, `rustfmt`, `clippy`, `llvm-tools-preview`, `rust-analyzer` and `rust-src`. Components already included by the profile are installed once. Rustfmt includes `cargo-fmt` and Clippy includes `cargo-clippy` and `clippy-driver`. LLVM tools stay under `lib/rustlib/<host>/bin` in the sysroot.
- `targets` accepts `wasm32-unknown-unknown` and `wasm32-wasip1`. These are additional compilation targets. The CLI flag `--target` selects the host.

`marrow lock --offline --target <host>` resolves reviewed pins for `darwin-arm64`, `darwin-x86_64`, `linux-arm64` or `linux-x86_64`. The lock records the exact input digest, distribution manifest digest and each selected archive's URL and digest. All listed releases except `nightly-2023-10-22` share one documentation archive across both Mac hosts.

Run `marrow sync` to verify and install the locked archives. After any edit to the toolchain file, rerun `marrow lock` and `marrow sync`. Comments and list order change the input digest but reuse the same installation. Distinct selections have separate sysroots. Activation checks the lock, local tool links and selected files without downloading anything. A complete installation supports `marrow sync --offline` even after the source archives are removed.

#### Rust cache policy

With an explicit Rust toolchain and a pinned `[packages]` entry such as `mbx = "2.7.1"`, Marrow routes `cargo` through the locked mbx binary. Cargo's registry and Git sources stay in each project's private `CARGO_HOME`. Compatible builds across projects can reuse compiled dependencies through mbx's local action cache, which defaults to the platform cache directory under `mbx/actions`.

Configure the cache in [mbx's global configuration](https://github.com/jdx/mr-boxington/blob/v2.7.1/docs/configuration.md) or the host environment. Marrow rejects `MBX_CACHE_DIR`, every `MBX_REMOTE_*` key and the reserved `MBX_CONFIG_FILE` key in `[env]` for this combination only. With `mbx = "latest"`, no mbx package or no explicit Rust toolchain, the usual `[env]` rules apply.

Cross-machine reuse requires a separately configured [trusted remote](https://github.com/jdx/mr-boxington/blob/v2.7.1/docs/remote-cache.md) with a shared URL and namespace. No remote is enabled by default. Local shells normally read only, so use trusted CI to populate it. Reuse depends on matching inputs including the toolchain, target, compiler flags and Cargo features.

Activation never probes the remote. Marrow leaves inherited cache settings out of snapshots and passes them through to `exec`, `run` and `deps`. This check is not a sandbox. Project code can read inherited credentials and change its own environment. Only expose credentials to trusted code.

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

Generated by `marrow lock` and committed to version control.
Each lockfile covers a single target and records each package's resolved `url` (or source-build command), 64-hex `sha256`, `source_kind`, `store_key`, and recipe `attestation` metadata.
It does not store separate `tag`, `asset`, or `manifest_sha256` fields.
When `marrow.lock` matches `marrow.toml` and the target, `sync` may reuse its entries without consulting the registry; missing or stale locks resolve again.

```toml
# This file is auto-generated by marrow. Do not edit manually.
version = 1
target = "darwin-arm64"

[package.ripgrep]
name = "ripgrep"
version = "16.0.0"
target = "darwin-arm64"
url = "https://github.com/BurntSushi/ripgrep/releases/download/16.0.0/ripgrep-16.0.0-aarch64-apple-darwin.tar.gz"
sha256 = "5a145656d5067144001bfce6648767fd3254599aa736f1ffdb7fb907760b8ca1"
source_kind = "github-release"
attestation = "github-provenance"
bins = ["rg"]
strip_components = 1
store_key = "f9c855ad016a672f"
```

### Lockfile & Trust Rules

- **Digest resolution (`resolve_package_sha256`)**: For prebuilt packages, `marrow lock` checks in order:
  1. Recipe `[sha256]` for the target, only when the requested version matches `recipe.version`.
  2. A unique existing lock entry with matching `name`, `version`, `target`, non-`source-build` `source_kind`, primary `url`, and valid 64-hex `sha256`.
  3. Online only, Marrow checks `checksum_asset` when configured, regardless of `attestation`. It requires a unique valid SHA-256 for the asset basename or a single bare hash. Absolute-URL assets fail closed if the checksum file fails to fetch or match.
  4. For a named `github-release` asset at an explicit version different from the recipe version, an absent or unusable checksum triggers an HTTPS request to `api.github.com/repos/{owner}/{repo}/releases/tags/{tag}`. Marrow requires a non-draft release for that repository and tag, with exactly one asset of the requested name, state `uploaded`, the exact upstream download URL and a `sha256:` digest with 64 hexadecimal digits. Unsafe path segments, lookup failures or invalid metadata stop resolution. Marrow never downloads the binary to calculate this pin or falls back to a source build.
  5. For other prebuilt packages still unresolved online, Marrow downloads the artifact to a temporary file, computes its SHA-256 locally and stores it in `blobs/sha256/<digest>`.
- **`marrow lock --offline`**: Makes no network requests. For prebuilt packages, it uses only steps 1–2 and fails if no digest exists. For `from_source = true` packages, it still writes a synthetic `source-build` lock entry without running commands.
- **`marrow sync --offline`** makes no network requests and never runs a source build. The CLI rejects combining `--offline` with `--from-source`. A manifest package with `from_source = true` requires a matching local recipe and a valid published installation. Missing or stale locks resolve locally as for `marrow lock --offline`.
- **Prebuilt packages** reuse existing real store directories without reading or rehashing cached blobs. Before extracting a downloaded or cached regular-file blob, `sync` checks `sha256(bytes) == lockfile.sha256` (case-insensitive 64-hex) and aborts on mismatch.
- **Metadata vs. enforcement**: `attestation` is metadata only. Marrow does **not** verify GitHub Artifact Attestations, Sigstore signatures, or SLSA provenance at runtime, and does **not** cross-check pinned `[sha256]` or lock digests against `checksum_asset`.
- **Source builds** require `--from-source` or `from_source = true`. The lock records `source_kind = "source-build"`, `attestation = "none"`, and the SHA-256 of `source-build:<name>:<version>:<cmd>`. Before building or reusing an installation, `sync` checks the locked command and declared binaries against the resolved recipe. The digest covers the build inputs listed above, excluding the output bytes.
  - Marrow runs the command in a private sibling directory of the final installation. Only the build subprocess receives that directory as its absolute `CARGO_INSTALL_ROOT` and a temporary `CARGO_HOME` inside it. Marrow removes the temporary Cargo home before publication.
  - After a successful exit, Marrow creates the reserved `.marrow-complete` file containing the store key. A builder-supplied entry at that path fails the build. Marrow validates the marker and all declared binaries before renaming the directory atomically into the store and again on every cache hit. Each binary must be a nonempty, executable regular file inside the installation with no symlink redirection or hard links.
  - Older installations without a marker require one online sync to rebuild them.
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

- **Template placeholders** in `[assets]`, `checksum_asset`, and `[source_build].cmd` use `{version}` for the requested version and `{tag}` for the corresponding release tag. A source build can override the recipe version only if its command includes `{version}` or `{tag}`. In source commands, substituted versions (including overrides used to derive tags) and names must start with an ASCII letter or digit and may then include ASCII letters, digits, `.`, `_`, `+`, and `-`. Tags also allow `@` anywhere and `/` after the first character, as in `@biomejs/biome@2.6.12`.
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

Lives at `$XDG_CONFIG_HOME/marrow/marrow.profile.toml`, falling back to `~/.config/marrow/marrow.profile.toml` (or an explicit path passed to `marrow profile plan [path]` / `marrow profile sync [path]` / `marrow profile switch [path]`). Currently, read-only tool planning, explicit store preparation (`profile sync`), reversible bin generations, literal environment variables (`[env]`), and per-shell init snippets (`[shell.init]`) are implemented for the host target; dotfile management (`[files]`) is planned, so this is not yet a full Home Manager replacement.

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

[env]
EDITOR = "nvim"
PAGER = "less -FRX"

[shell.init]
zsh = """
eval "$(starship init zsh)"
eval "$(atuin init zsh)"
"""
bash = 'eval "$(starship init bash)"'
fish = "starship init fish | source"
nu = "use ~/.cache/starship/init.nu"
```

`marrow profile plan [path] [--target <triple>]` is read-only. It resolves registries strictly from:

1. `MARROW_REGISTRY`, when explicitly set.
2. `[registries].default` resolved relative to the profile manifest directory (or verbatim when absolute).
3. A bundled `packages/` directory next to the `marrow` executable (`<exe_dir>/../packages` and `<exe_dir>/packages`).

User profile planning, syncing, and switching never consult an implicit current project directory or fall back to `./packages` relative to the current working directory. `plan` verifies exact pinned package versions and SHA-256 recipe metadata for the target, and prints sorted packages with their state (`cached (store)`, `cached (blob)`, or `download`) and `sha256` digest without printing raw asset URLs. When present, it also lists `[env]` variable names and `[shell.init]` shells (never values). It performs no network requests, writes no files, and executes no hooks or shell init.

#### `[env]` and `[shell.init]`

- `[env]` maps variable names to literal string values. Names must match `[A-Za-z_][A-Za-z0-9_]*`; `PATH`, `PWD`, `OLDPWD`, `_`, and `MARROW_*` are reserved. Values must be strings and must not contain NUL, LF, or CR. Empty strings are values. Nothing is expanded: `$`, backticks, quotes, and backslashes are exported verbatim.
- `[shell.init]` maps `zsh`, `bash`, `fish`, or `nu` to trusted init code that is copied verbatim (NUL is rejected). Any other shell key, a bare `[shell]` table, `[env.*]` subtables, non-string values, root keys, and unknown keys or sections fail the whole command before anything is written. Error messages name the offending key but never echo values.
- `[profile].shell`, when set, must be one of the same four shells (`zsh`, `bash`, `fish`, `nu`); any other value fails the whole command.
- There is no templating, conditionals, or per-host selection.
- For a profile that has either section, generations also contain four pre-rendered, owner-only (`0600`) snapshots: `gen-<N>/shell.zsh`, `shell.bash`, `shell.fish`, and `shell.nu`. Each holds the literal exports for that shell (single-quoted for POSIX shells and fish, escaped double-quoted for Nushell) followed by that shell's init snippet. The generation metadata records each snapshot's SHA-256 (`shell.zsh=`, `shell.bash=`, `shell.fish=`, `shell.nu=`, all four in that order, after the headers and before the bins), and the fingerprint covers the same digests. Every generation load (`sync`, `switch`, and `rollback`) requires the `shell.*` files to be exactly the recorded ones: regular files (not symlinks) whose bytes match their digests. A missing, edited, or non-regular snapshot, or any `shell.*` file in a generation that records none, makes the generation invalid. Package-only profiles render no snapshots, so their fingerprints and generations are unchanged, and older snapshot-free generations remain valid.
- `marrow hook <shell>` starts with one guarded line, using only shell builtins, that loads `<state_dir>/current/shell.<shell>` once at startup. No process is spawned and nothing runs per prompt or per directory change (`marrow env --synced-only` is unchanged). A missing snapshot, for example with no profile or an older package-only generation, is a silent no-op. For Nushell, `source` is resolved at parse time, so the hook uses a `const` that is `null` when the file is absent. Snapshots apply to fresh shells; already-running shells keep their environment.

`marrow profile sync [path] [--offline]` explicitly prepares pinned prebuilt host packages in the normal content-addressed store without activating them:

- Enforces the host target (rejects `--target`) and reuses the same scoped profile-only recipe discovery and exact version/SHA-256 pin validation as `profile plan` (no project files, no CWD `./packages` fallback, no `marrow.lock` or `envs/` generation).
- Preflights all recipes, exact pins, SHA-256 digests, download URLs (HTTPS-only), binary names, exact and case-insensitive binary collisions, and real store directory types before performing any network download or extraction.
- Treats already-installed real store package directories as warm cache hits with no artifact I/O, no blob reads or rehashing, and no network requests.
- In `--offline` mode, restores missing store packages strictly from regular-file cached blobs whose bytes match the pinned SHA-256, failing closed on missing or corrupt blobs without network activity.
- In online mode, reuses verified cached blobs or downloads pinned prebuilt artifacts using Marrow's existing HTTPS-only and GitHub-only `GITHUB_TOKEN` protections, verifying SHA-256 digests before atomic store extraction.
- Never runs hooks, source builds, or installed tools, and never writes shell rc files or flips `current` (leaving any active `current` generation untouched on success or failure). For a package-only profile it writes no profile state directories or generations.
- For a profile with `[env]` or `[shell.init]`, resolves the state directory before any network access. After the store is ready, it stages a *prepared* generation using the same validation, writer lock, and staging path as `switch`: bins plus the four shell snapshots, with `prev` set to the active generation. It does not flip `current`. Re-running sync reuses a matching prepared generation, and does nothing when the active generation already matches.

`marrow profile switch [path]` activates an immutable bin generation for already-installed pinned packages on the host target only:

- Uses the same scoped recipe discovery as `profile plan`, performs no network requests, executes no recipes or target artifacts, and makes no dotfile or service changes. It never writes shell rc files; shell state changes only through the generation's snapshots.
- Fails before creating or changing `current` if any pinned package is absent from the store (reporting what is missing), if a package root in the store is a symlink (including a symlink to a sibling package) rather than a direct real directory, if any declared binary name is unsafe or collides (exact or case-insensitive), if any declared binary is missing, dangling, escapes its package directory, is not a regular file, or is not effectively executable for the current user, or if `current` is a foreign or corrupt entry. Valid internal symlinks that resolve to an effectively executable regular file inside the same package directory (such as `npm`) are retained.
- Stages immutable generations under `$XDG_STATE_HOME/marrow/profile/gen-<N>` (falling back to `$HOME/.local/state/marrow/profile/gen-<N>`; the selected base variable must be an absolute path) using exclusive temporary staging paths (never wiping preexisting foreign paths) and atomically replaces the relative `current` symlink only after every declared binary passes validation.
- When the profile has `[env]` or `[shell.init]`, a valid prepared generation newer than `current` is adopted by flipping `current` only. To qualify, it must pass full generation validation, match the fingerprint, bin list, and recorded snapshot digests, and record the active generation as `prev`. Otherwise `switch` stages and activates a new generation directly, so `sync` is not required first.
- Serializes concurrent `profile sync` generation preparation, `profile switch`, and `profile rollback` writers per profile state directory via a non-blocking exclusive OS file lock (`flock`) on `<state_dir>/.lock` held from before reading `current` through commit/flip; concurrent contenders fail clearly as busy without altering `current` or generation history. The OS releases the lock automatically on writer exit or crash, while foreign non-regular entries at `<state_dir>/.lock` (symlinks, directories, special files) fail closed without deletion (safe recovery: confirm no `marrow profile` writer is running, then inspect and move or remove the foreign entry manually).
- Repeat `switch` calls on the same valid inputs are a no-op (no new generation is created and `current` is untouched) only when the active generation passes validation, has well-formed unique metadata headers, its recorded bin list matches the planned binaries, and (for profiles with `[env]`/`[shell.init]`) its snapshots match their recorded digests and the plan; malformed, mismatched, or modified state is rejected.

`marrow profile rollback` restores the previous generation recorded in the active generation's immutable metadata without reading the current source manifest:

- Performs no network requests and never executes target artifacts.
- Acquires the same per-state-directory `<state_dir>/.lock` writer lock before reading `current` (failing clearly as busy on contention and creating no state on a cold missing profile state directory).
- Validates that `current` is a managed symlink to a real `gen-<M>` directory with well-formed unique metadata headers (never following foreign links), revalidates the previous generation's metadata, `bin/` entries, direct real store package roots (rejecting sibling package-root symlinks), canonical store targets inside each package directory, effective executable permissions, and shell snapshots against their recorded digests (missing, edited, non-regular, or unexpected `shell.*` files fail), leaving `current` unchanged on any validation failure.
- Atomically flips `current` back to `gen-<M>` using an exclusive temporary symlink without wiping preexisting foreign staging paths. Fresh shells then load that generation's snapshots. If it is a package-only generation, they load none.

### Planned (Not Yet Supported)

The section below is rejected with an explicit error today, along with root keys, unknown keys/sections, and invalid or unavailable pins:

```toml
[files]
".gitconfig" = { source = "dotfiles/gitconfig", mode = "0644" }
".config/starship.toml" = { source = "dotfiles/starship.toml", mode = "0644" }
```

Managing `[files]` in profile generations remains planned.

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
