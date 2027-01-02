# Marrow Manifest Specification

This document covers the TOML formats Marrow reads.

1. `marrow.toml` — Project environment manifest (Tier 1)
2. `marrow.lock` — Deterministic project lockfile
3. `packages/<name>.toml` — Package catalog manifest
4. `marrow.profile.toml` — User profile manifest (Tier 2)
5. `marrow.machine.toml` — Machine configuration manifest (Tier 3)

Marrow reads UTF-8 and supports a subset of TOML, including strings, integers, booleans, arrays and inline tables. Validation varies by section. Project manifests can ignore unknown keys, while profile and machine manifests reject them.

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
deno = "2.9.10"
dprint = "0.67.2"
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
test = "deno test"
dev = { cmd = "deno task dev", shell = "sh", description = "Run dev server" }

[hooks]
"pre-commit" = "lint:format"
"pre-push" = "test"
```

### Section Reference

#### `[project]`
| Key | Type | Required | Description |
| --- | --- | --- | --- |
| `name` | `string` | No | Project name. Defaults to an empty string. |
| `description` | `string` | No | Optional project summary. |
| `require_attestations` | `bool` | No | Default `false`. When `true`, writing `marrow.lock` fails unless every entry under `[packages]` has a verified attestation record, so a package without a pinned signer, a source build or the lock opt-out is an error. Standalone `[tools.*]` entries are not covered. |

#### `[isolation]`
| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `mode` | `"overlay" \| "strict"` | `"overlay"` | `"overlay"` prepends `<env-key>/bin` and enabled ecosystem bins to the current `PATH`. `"strict"` replaces `PATH` with only `<env-key>/bin`, enabled ecosystem bins, and minimal OS POSIX utilities (`/usr/bin:/bin`). |
| `restore` | `bool` | `true` | Snapshot overwritten environment variables on entry and restore them cleanly when leaving the directory tree. |

#### `[registries]`
| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `default` | `string` | `"packages"` | Local recipe directory, absolute or relative to the manifest directory. `MARROW_REGISTRY` takes precedence. |
| `mirrors` | `string[]` | `[]` | Fallback URLs tried after the upstream URL and recipe mirrors. Downloaded blobs must still match the pinned SHA-256 in `marrow.lock`. |
| `<name>` / `[registries.<name>]` | string or table | none | Declares a named package registry that packages can opt into via `source = "<name>"`. |

Named registries support three source kinds:

```toml
[registries]
default = "packages"
mirrors = []
fork = "../my-packages"                                 # local directory (shorthand starts with ./, ../, or /)
team = "github:ifiokjr/marrow-packages@v1.0.0"          # pinned GitHub tag or commit SHA (defaults to packages/)
hosted = "https://packages.example.com/marrow"          # self-hosted HTTPS recipe directory (<url>/<pkg>.toml)

[registries.custom]
github = "ifiokjr/tools"
ref = "releases/v1.0.0"
path = "catalog"                                        # optional; defaults to "packages" ("" or "." for repo root)
```

- Named registries can be declared either inline under `[registries]` (shorthand string or inline table `{ path = "..." }`, `{ github = "owner/repo", ref = "<ref>", path = "..." }`, `{ url = "https://..." }`) or as `[registries.<name>]` subtables. Names must start with an ASCII letter or digit, contain only ASCII letters, digits, `-`, or `_`, and may not be `"default"` or `"mirrors"`.
- Remote registries (`github:` and `https://`) are fetched over HTTPS (capped at 256 KiB per recipe, never sending `GITHUB_TOKEN` to non-API hosts) during `marrow lock`. Once locked, `marrow sync --offline` and shell activation require zero network access.
- When a package sets `source = "<name>"`, Marrow loads `<pkg>.toml` exclusively from that registry (never silently falling back to the default catalog) and verifies that the recipe's `name` matches.
- Use `marrow pkg list|search|info --source <name>` to inspect a local named registry, or `marrow pkg info <pkg> --source <name>` for a remote named registry.

#### `[packages]`
Map package names to version strings or inline tables.

```toml
[packages]
ripgrep = "16.0.0"
fd = "10.5.2"
jq = "1.8.2"
neovim = { version = "0.13.0", source = "fork", aliases = { vim = "nvim", vi = "nvim" } }
my-jq = { version = "1.8.2", repo = "ifiokjr/jq" }
```

Without `source`, Marrow looks up `<package-name>.toml` in the default local registry chain (`MARROW_REGISTRY`, `[registries].default`, bundled `packages/`, `./packages`). When a default-catalog package is not found locally during an online `marrow lock` or `marrow pkg info <name>`, Marrow checks `<store_root>/catalog/<ref>/<name>.toml` and then falls back to fetching `https://raw.githubusercontent.com/ifiokjr/marrow/<ref>/packages/<name>.toml` (default ref `v<marrow-version>`, overridable via `MARROW_CATALOG_REF`; capped at 256 KiB, never fetched with `--offline`). Fetched recipes are verified for `recipe.name == <name>` and cached locally for zero-network repeat lookups. `latest` selects the recipe version. Other versions override it and may require an online lock.

For Flutter projects using FVM, `flutter = "fvm"` (or `flutter = { version = "fvm", ... }`) reads `<project_root>/.fvmrc` (`{"flutter": "3.47.7"}`) or `<project_root>/.fvm/fvm_config.json` (`{"flutterSdkVersion": "3.47.7"}`) and fails closed if missing, malformed, or pointing at a floating channel such as `"stable"`. In CI environments that pre-install Flutter or Dart, setting `MARROW_USE_CI_SDK=1` alongside `FLUTTER_ROOT` or `DART_SDK` reuses that real directory when `bin/flutter` (or `bin/dart`) and `version` match the pinned version exactly (off by default; fails closed on mismatch rather than silently downloading).

#### `[groups.<name>]`
Optional package groups let projects keep heavier or role-specific tools out of the default environment. Group entries accept the exact same version string or inline table syntax as `[packages]`.

```toml
[groups.docs]
mdbook = "0.4.43"

[groups.mobile]
flutter = "3.47.7"
```

- Group names must start with an ASCII letter or digit and contain only ASCII letters, digits, `-`, or `_`. Duplicate group tables, bare `[groups]` entries, and package names that duplicate `[packages]` or another active group are rejected.
- Activate groups with repeatable `--group <name>` (or `--group=<name>`) or comma-separated `MARROW_GROUPS=a,b` on `marrow lock`, `marrow sync`, `marrow env`, `marrow exec`, `marrow run`, `marrow which`, `marrow status`, and `marrow up`.
- When no groups are selected, existing behavior, `marrow.lock`, and `env_key` are unchanged. When groups are selected, their packages merge into the effective package list and the sorted active group names are hashed into `env_key` so group views remain isolated under `envs/<env-key>`.

Inline package tables accept:
- `version` (required string): exact version or `"latest"`.
- `source` (optional string): name of a registry declared under `[registries]` (or `"default"`).
- `repo` (optional string, `"owner/repo"`): one-off GitHub fork override for a `github-release` recipe. Keeps the recipe's asset templates, `bins`, `strip_components`, and `tag` format while switching releases to the fork, dropping upstream `[sha256]` pins and mirrors, setting `attestation = "none"`, and resolving the fork's digest during `marrow lock`. Cannot be combined with `from_source = true`.
- `from_source` (optional bool, default `false`): build this package from its recipe `[source_build]` command (local registries only; cannot be combined with `repo` or remote registries).
- `aliases` (optional inline table): maps extra command names (`<alias> = "<target-bin>"`) to binaries provided by that package. Aliases are additive alongside the package's declared binaries, are materialized as direct OS symlinks in `envs/<env-key>/bin/` (or matching launchers for schema-2 `[wrap]` recipes), and fail closed if the target binary is unknown or an alias collides (exact or case-insensitive) with any other binary, alias, script, or tool. Changing `aliases` changes `env_key` and takes effect on `marrow sync` without requiring `marrow lock`. Unknown fields in `[packages]` inline tables are rejected.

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

#### Standalone Go tools

```toml
[tools.go]
"github.com/google/yamlfmt/cmd/yamlfmt" = "v0.21.0"
```

`marrow lock` accepts a quoted GitHub command import path and an exact `v`-prefixed release tag. It pins a unique matching prebuilt archive and its GitHub SHA-256 for the native Linux or macOS target. `marrow sync` verifies the archive and embedded Go build info, caches the executable in the store, and links the command onto the project `PATH`; activation checks the link and metadata offline alongside npm and Python tools. `from_source = true` and `--from-source` are unsupported.

#### `[ecosystems.<name>]`
Controls language-ecosystem binary exposure and dependency management. Supported ecosystems: `pnpm`, `npm`, `deno`, `go`, `rust`.

| Table | Keys | Description |
| --- | --- | --- |
| `[ecosystems.pnpm]` | `enabled: bool`, `expose_bins: bool` | When `enabled` and `expose_bins` are true, exposes `<project>/node_modules/.bin` on `PATH`. |
| `[ecosystems.npm]` | `enabled: bool`, `expose_bins: bool` | Adds `<project>/node_modules/.bin` when both flags are true. |
| `[ecosystems.deno]` | `enabled: bool`, `expose_bins: bool` | Adds `<project>/.deno/bin` and `$HOME/.deno/bin` when both flags are true and `HOME` is set. The project path also works without `HOME`. |
| `[ecosystems.go]` | `enabled: bool` | Enables explicit `marrow deps go [--offline]` with the locked Go SDK. |
| `[ecosystems.rust]` | `enabled: bool`, `toolchain: string` | Set `enabled = true` and `toolchain = "rust-toolchain.toml"` to select the project's locked Rust toolchain. |

> **Note on the `rustup` catalog package:** `packages/rustup.toml` installs only the standalone `rustup` manager binary (the versioned `static.rust-lang.org` `rustup-init` binary materialized under the name `rustup`, so it runs in manager mode rather than installer mode). It does **not** include `cargo`/`rustc`/`rustfmt`/`clippy` proxy symlinks, Rust toolchains, target SDKs, automatic toolchain installation, or shell config changes. Linux targets pin the official `-gnu` binaries so `rustup`'s compile-time default host triple matches glibc Linux hosts (Alpine/musl hosts are not covered by this recipe). Unpinned version resolution fetches `rustup-init.sha256`, matches its `*./rustup-init` entry by distribution basename without downloading the binary at lock time, and fails visibly instead of falling back to download-and-hash if the upstream checksum is unavailable, invalid, or unmatched.

The `enabled` flag defaults to `false`. The `expose_bins` flag defaults to `true` for npm and pnpm and `false` for Deno.

`marrow deps [npm [--offline]|pnpm|deno]` runs a frozen install from the project root. Directory changes and `sync` leave project dependencies alone. With no manager argument, exactly one of `npm`, `pnpm` or `deno` must be enabled. The command requires all of the following.

- `marrow.lock` matching the host target, with a unique lock entry declared in `[packages]` (valid SHA-256 and matching `store_key`) providing the manager binary (and `node` for `npm`).
- The resolved package binary present inside that package's store directory, and `<env-key>/bin/<name>` pointing to it via symlink (same-name `[scripts]` wrappers and untracked files are rejected).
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

Set `enabled = true` and `toolchain = "rust-toolchain.toml"` under `[ecosystems.rust]`. In the project root, create `rust-toolchain.toml` with a `channel`. Without a `profile`, rustup's `default` applies.

```toml
[toolchain]
channel = "1.98.0"
profile = "default"
```

These channels are pinned. Each accepts either profile, and the components and targets its own manifest offers.

- Stable releases: `1.88.0`, `1.90.0`, `1.95.0`, `1.96.0`, `1.98.0`, `1.98.1` and `1.99.1`.
- Dated nightlies: `nightly-2023-04-25`, `nightly-2023-10-22`, `nightly-2024-07-14`, `nightly-2025-07-07`, `nightly-2025-07-08`, `nightly-2026-05-08`, `nightly-2026-09-07`, `nightly-2026-09-15` and `nightly-2026-10-21`.

The six default components provide rustc (including rustdoc), Cargo, the host standard library, documentation, rustfmt and Clippy. Marrow rejects other releases, floating channels such as `stable`, partial versions such as `1.98` and local paths.

You can choose `minimal` and add components or targets to either profile. For example, this installs the compiler, Cargo, rustdoc, the host standard library, formatting and lint tools, and the standard library for WebAssembly.

```toml
[toolchain]
channel = "1.98.0"
profile = "minimal"
components = ["clippy", "rustfmt"]
targets = ["wasm32-unknown-unknown"]
```

- `minimal` starts with `cargo`, `rustc`, `rustdoc` and the host standard library.
- `components` accepts `cargo`, `rustfmt`, `clippy`, `llvm-tools`, `rust-analyzer`, `rust-src`, `rustc-dev`, `miri`, `rustc`, `rust-std` and `rust-docs`, with or without rustup's `-preview` suffix where it has one. Components already included by the profile are installed once. Rustfmt includes `cargo-fmt`, Clippy includes `cargo-clippy` and `clippy-driver`, and Miri includes `cargo-miri`. LLVM tools stay under `lib/rustlib/<host>/bin` in the sysroot.
- `targets` accepts the four host triples and these additional compilation targets. Naming the host itself adds nothing. The CLI flag `--target` selects the host.
  - WebAssembly: `wasm32-unknown-unknown`, `wasm32-unknown-emscripten`, `wasm32-wasi`, `wasm32-wasip1` and `wasm32-wasip2`.
  - Linux and Windows: `x86_64-unknown-linux-musl`, `aarch64-unknown-linux-musl`, `x86_64-pc-windows-gnu`, `x86_64-pc-windows-msvc`, `i686-pc-windows-gnu` and `i686-pc-windows-msvc`.
  - Android: `aarch64-linux-android`, `x86_64-linux-android`, `i686-linux-android` and `armv7-linux-androideabi`.
  - iOS: `aarch64-apple-ios` and `aarch64-apple-ios-sim`.

Each channel's pins come from its own signed distribution manifest. If that manifest does not offer a component or target for the host, `marrow lock` fails and names it. For example, `miri` is only in the nightlies, and `wasm32-wasi` was replaced by `wasm32-wasip1`.

`marrow lock --offline --target <host>` resolves reviewed pins for `darwin-arm64`, `darwin-x86_64`, `linux-arm64` or `linux-x86_64`. The lock records the exact input digest, distribution manifest digest and each selected archive's URL and digest. Most releases share one documentation archive across both Mac hosts.

Run `marrow sync` to verify and install the locked archives. After any edit to the toolchain file, rerun `marrow lock` and `marrow sync`. Comments and list order change the input digest but reuse the same installation. Distinct selections have separate sysroots. Activation checks the lock, local tool links and selected files without downloading anything. A complete installation supports `marrow sync --offline` even after the source archives are removed.

With an explicit synced toolchain, `marrow deps cargo [--offline]` runs `cargo fetch --locked` with the requested offline flag. It requires regular `Cargo.toml` and `Cargo.lock` files in the project root.

#### Rust cache policy

With an explicit Rust toolchain and a pinned `[packages]` entry such as `mbx = "2.7.1"`, Marrow routes `cargo` through the locked mbx binary. Cargo's registry and Git sources stay in each project's private `CARGO_HOME`. Compatible builds across projects can reuse compiled dependencies through mbx's local action cache, which defaults to the platform cache directory under `mbx/actions`.

Configure the cache in [mbx's global configuration](https://github.com/jdx/mr-boxington/blob/v2.7.1/docs/configuration.md) or the host environment. Marrow rejects `MBX_CACHE_DIR`, every `MBX_REMOTE_*` key and the reserved `MBX_CONFIG_FILE` key in `[env]` for this combination only. With `mbx = "latest"`, no mbx package or no explicit Rust toolchain, the usual `[env]` rules apply.

Cross-machine reuse requires a separately configured [trusted remote](https://github.com/jdx/mr-boxington/blob/v2.7.1/docs/remote-cache.md) with a shared URL and namespace. No remote is enabled by default. Local shells normally read only, so use trusted CI to populate it. Reuse depends on matching inputs including the toolchain, target, compiler flags and Cargo features.

Activation never probes the remote. Marrow leaves inherited cache settings out of snapshots and passes them through to `exec`, `run` and `deps`. This check is not a sandbox. Project code can read inherited credentials and change its own environment. Only expose credentials to trusted code.

#### `[env]`
Marrow exports strings, integers and booleans as text. With `isolation.restore = true`, the shell hook restores previous values or unsets variables that were absent on entry. No value passes through a shell, so `$HOME`, backticks and `~` stay literal.

##### References

A value can point at the project or at an installed package.

| Reference | Resolves to |
| --- | --- |
| `{root}` | The project root, the directory that holds `marrow.toml`. Same path as `MARROW_PROJECT_ROOT`. |
| `{package:<name>}` | The install root of a package declared in `[packages]`: its directory in the Marrow store, laid out like the upstream archive after `strip_components`. |

```toml
[packages]
protoc = "29.3"

[env]
PROTOC = "{package:protoc}/bin/protoc"
PROTO_PATH = "{package:protoc}/include:{root}/proto"
TOOL_DIR = "{root}/tool"
FLAGS = '{{"strict":true}}'
```

- Write `{{` and `}}` for literal braces. Every other brace must belong to a reference, so `FLAGS` above exports `{"strict":true}` and the text `${HOME}` is written `${{HOME}}`.
- `marrow lock` and `marrow sync` stop on an unknown reference such as `{rooot}` or `${HOME}`, on an unclosed `{` or unmatched `}`, and on a `{package:<name>}` whose package is missing from `[packages]`.
- References stay unresolved in `marrow.toml`, and `marrow.lock` never stores a path. `marrow sync` resolves them on each machine and writes the results into the environment's shell snapshots. Entering the directory reads the finished snapshot. Projects with an explicit Rust toolchain or standalone tools also render it again in memory to verify it. `marrow exec`, `marrow run`, `marrow up` and Git hooks resolve references from `marrow.lock` at startup.
- Only `[env]` values take references. Script commands and a process's own `env` table can read the exported variables instead.
- The environment key covers `marrow.toml`, `marrow.lock`, the target and the project root. Editing a reference, locking another version of a referenced package or moving the project produces a new key. Run `marrow sync` again. Until then the shell hook leaves the project inactive.

##### Project directories on `PATH`

`PATH` is the one key that takes an array. Each entry is `{root}/<directory inside the project>`.

```toml
[env]
PATH = ["{root}/node_modules/.bin", "{root}/.bin"]
```

Marrow adds the directories after `<env-key>/bin` and the enabled ecosystem bin directories, in both isolation modes, so pinned tools keep winning. Entries outside the project, and entries with a `.`, `..`, `:` or empty segment, are rejected when the manifest is read. An enabled `[ecosystems.npm]` or `[ecosystems.pnpm]` with `expose_bins = true` already adds `node_modules/.bin`.

##### Variables Marrow sets

| Variable | Value |
| --- | --- |
| `MARROW_PROJECT_ROOT` | Absolute path of the project root. |
| `MARROW_ENV_DIR` | Absolute path of the active environment directory in the store. `$MARROW_ENV_DIR/bin` holds the package binaries and script wrappers and comes first on `PATH`. |
| `MARROW_ACTIVE_ENV` | The environment key, the last component of `MARROW_ENV_DIR`. |
| `MARROW_ISOLATION_MODE` | `overlay` or `strict`. |

The activated shell, `marrow exec`, `marrow run`, `marrow up` and the Git hooks Marrow installs set all four. A script therefore reads `$MARROW_PROJECT_ROOT` from any subdirectory. A script wrapper started by its absolute path from a process that never activated the environment does not get them.

Marrow owns these names along with `PATH`, `PWD`, `OLDPWD`, `MARROW_MANAGED_VARS` and every `MARROW_PREV_*` name. Shell activation skips an `[env]` entry that uses one.

Snapshots written before `MARROW_ENV_DIR` existed are no longer served. After upgrading, run `marrow sync` once in each project.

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
   inspect = { cmd = "nu -c 'ls | where type == file'", description = "Nushell inspection" }
   codegen = { cmd = "deno run scripts/gen.ts", description = "Run TypeScript generator" }
   ```

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `cmd` | `string` | Required | Shell command. In a POSIX shell, include `"$@"` in the command to forward the script arguments. |
| `shell` | `string` | `"sh"` | Executable invoked as `<shell> -c <cmd> <script-name> [args...]`. Use a shell that accepts this calling convention. |
| `description` | `string` | `""` | Written as a comment in the executable wrapper. |

> **Script naming** — Colons (e.g., `lint:format`, `test:unit`) and hyphens are valid executable names on POSIX filesystems. Windows script support is planned. Use `marrow run test` if the shell’s `test` builtin takes precedence.

#### `[processes.<name>]`

Run `marrow sync` after editing the manifest. On macOS and Linux, `marrow up` runs all declared processes in the foreground. With the following manifest, `marrow up server:up` starts `db:start` first, waits until its `ready_cmd` succeeds, and then starts `server:up`. Each runs once, even if you request both by name.

```toml
[processes.server:up]
cmd = "pnpm dev"
cwd = "apps/web"
env = { PORT = "3000" }
depends_on = ["db:start"]

[processes."db:start"]
cmd = "postgres -D .data"
ready_cmd = "pg_isready -h 127.0.0.1"
ready_interval_ms = 200
ready_timeout_ms = 30000
```

Only `cmd` is required. Marrow runs it with `/bin/sh -c`, the project's environment and standard input connected to `/dev/null`. The working directory defaults to the project root. Supply a relative `cwd` without `..` components. Symlinks must resolve inside the project. The inline `env` table overrides variables for that process only. Use string values and shell variable names. Marrow reserves `PATH`, working directory variables and its activation state.

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `cmd` | `string` | Required | Shell command executed with `/bin/sh -c`. |
| `cwd` | `string` | `"."` | Relative project directory without `..` segments. |
| `env` | `table` | `{}` | Inline table of string overrides for this process and its readiness check. |
| `depends_on` | `string[]` | `[]` | Other process names that must start (and become ready, if they declare `ready_cmd`) first. |
| `ready_cmd` | `string` | none | Optional shell command run with `/bin/sh -c` in the process's `cwd` and resolved environment. Exit `0` marks the process ready. |
| `ready_interval_ms` | `int` | `200` | Poll interval in milliseconds (`10..60000`). Requires `ready_cmd`. |
| `ready_timeout_ms` | `int` | `30000` | Timeout in milliseconds (`100..600000`). Requires `ready_cmd`. |

Names use ASCII letters, digits, underscores, hyphens and colons (e.g., `server:up`, `db:start`), up to 255 characters, with no leading hyphen and no leading or trailing colon. Bare and quoted keys both work (`[processes.server:up]` and `[processes."server:up"]`). Unknown fields, missing dependencies and cycles are errors. Without `ready_cmd`, `depends_on` controls launch order only. With `ready_cmd`, dependents start only after the probe exits `0`; if the process exits early or the timeout expires, Marrow prints an error, shuts down started process groups (SIGTERM, up to one second, then SIGKILL) and exits nonzero.

Marrow prefixes each line of combined stdout and stderr with `[name]`. A successful exit leaves peers running. A failure stops the remaining groups and returns a nonzero status. Ctrl-C and SIGTERM reach each process group. Marrow allows up to one second for shutdown before forcing termination. Keep commands in the foreground so descendants stay in their group.

#### `[setup.<name>]`

Setup steps prepare a fresh checkout once and skip when nothing relevant has changed. They run only when you invoke `marrow setup`, never on directory entry or during `marrow sync`, `marrow env`, `marrow hook`, `marrow exec`, `marrow run`, or `marrow up`. After a successful `marrow sync`, Marrow prints one `setup due:` line if any declared step needs to run.

```toml
[setup.deps]
run = "pnpm install --frozen-lockfile"
inputs = ["package.json", "pnpm-lock.yaml"]
outputs = ["node_modules"]

[setup.codegen]
run = "pnpm generate"
inputs = ["schema/**/*.graphql"]
depends_on = ["deps"]
```

| Key | Type | Required | Description |
| --- | --- | --- | --- |
| `run` | `string` | Yes | A `[scripts]` key, or a command for `sh -c`. |
| `inputs` | `string[]` | No | Project-relative path patterns (`*`, `?`, `**`). Empty patterns, absolute paths, `.`/`..` segments, and trailing slashes are rejected. Symlinks are not followed. |
| `outputs` | `string[]` | No | Plain project-relative paths (no wildcards) that must exist (`lstat`) after the step succeeds and on later checks. |
| `depends_on` | `string[]` | No | Other setup step names that must run first. |

A step is due when no success record exists in the store for this checkout, its resolved command or shell changed, its input fingerprint changed, a declared output is missing, a plain input is missing, or a dependency is due or ran again. Environment variables and tool versions are not part of the fingerprint; list `marrow.lock` as an input if a step should rerun when tools change. Use `marrow setup --check` to report due steps without syncing or running anything (exits 1 if due, 0 if up to date), and `marrow setup --force` to rerun selected steps even when up to date.

#### `[host]`

Declares system tools that have no standalone upstream binary (such as `pkg-config`, `openssl`, `coreutils`, `cc`, or `xcodebuild`) and must already be installed on the host `PATH`.

```toml
[host]
requires = ["pkg-config", "openssl"]

[host.hints]
pkg-config = "brew install pkg-config  # or apt install pkg-config"
openssl = "brew install openssl@3"
```

- `requires` is an array of unique, non-empty tool names (single path component: no `/`, `\`, `:`, whitespace, control characters, `.`, or `..`).
- `[host.hints]` is optional. Keys must appear in `host.requires`, and values must be non-empty strings.
- Unknown keys in `[host]` and unknown `[host.*]` subtables are rejected. Duplicate `[host]` or `[host.hints]` tables and duplicate keys are rejected.
- `marrow sync` (online and `--offline`) verifies each required tool resolves to an executable regular file on `PATH` and fails closed with any configured hint when missing. `marrow doctor` reports each host check in both human and JSON output.
- Warm `marrow env` activation does not check `[host]` requirements, keeping directory entry overhead at zero.

#### `[hooks]`
Maps a Git hook name (`"pre-commit"`, `"commit-msg"`, `"pre-push"`, `"post-checkout"`, and so on) to the checks that hook runs. A check is a `[scripts]` key or an inline shell command. A hook takes one check or an ordered array of them:

```toml
[hooks]
"pre-commit" = [
  { run = 'dprint fmt "$@"', files = ["*.md", "*.toml"] },
  { run = "cargo fmt --check", files = "*.rs" },
  "lint",
]
"commit-msg" = 'grep -qE "^(feat|fix|chore)" "$1"'
"pre-push" = ["lint", "test"]
```

Checks run one at a time in the order written, from the project root. The first check that exits non-zero stops the hook, and Git aborts the commit or push.

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `run` | `string` | Required | A `[scripts]` key, or a command for `sh -c`. A bare string is short for `{ run = "..." }`. |
| `files` | `string \| [string]` | none | `pre-commit` only. [Git pathspecs](https://git-scm.com/docs/gitglossary#def_pathspec) that select staged files. The check runs only when at least one staged file matches. |
| `always` | `bool` | `false` | With `files`: run the check with no file names when nothing staged matches. |

**Arguments.** Whatever Git passes to the hook reaches every check as positional parameters: `commit-msg` gets the message file as `"$1"`, `pre-push` gets the remote name and URL as `"$1"` and `"$2"`. With `files`, the matching staged names follow them. Marrow does not append anything to the command: write `"$@"` where the names belong, and leave it out for a check that should only be triggered by those files. A `[scripts]` entry receives the same parameters.

**Staged files.** The names come from `git diff --cached --name-only --diff-filter=ACMRT`, so they are relative to the project root, cover only what this commit stages, and leave out deleted files. A pathspec without a slash matches at any depth (`*.md` matches `docs/guide.md`); use `:(glob)*.md` for the top level only, or `:(exclude)vendor/` to leave a directory out. Names are passed as separate arguments, so spaces are safe. A very long list is split across several runs of the same check.

**Standard input.** Git writes the refs being pushed to the standard input of `pre-push` (and the rewritten commits to `post-rewrite`). Marrow reads that input once and gives each check its own copy.

**Environment.** Checks run with the project's `PATH` and `[env]`, whether or not the shell hook is active, so a commit from an editor or GUI client uses the same pinned tools. If the manifest has `[packages]` that are not synced, the hook fails and asks for `marrow sync` instead of running an unpinned tool from the ambient `PATH`.

##### Installing

```sh
marrow hooks install            # one shim per [hooks] entry
marrow hooks install --force    # also take over hooks Marrow did not write
marrow hooks uninstall          # remove the shims, restore what was there
```

- Shims go where Git reads hooks: `git rev-parse --git-path hooks`. In a linked worktree that is the main repository's `hooks` directory, and with `core.hooksPath` set it is that directory. Run `install` from any worktree; once is enough for all of them.
- A shim holds no checks. It runs `marrow hooks run <hook> "$@"`, which reads the `marrow.toml` of the checkout that is committing. Worktrees and branches with different `[hooks]` therefore share one shim, and a checkout that declares nothing for a hook passes straight away. Editing `[hooks]` needs no reinstall unless it adds a hook name.
- With an empty `[hooks]`, `install` writes nothing, so Git has nothing to run.
- `marrow.toml` must be at the top of the Git work tree, because that is where Git runs hooks.
- Marrow replaces only files that carry its marker. If another hook has the name, `install` stops and changes nothing. `--force` moves that hook to `<name>.marrow-saved` beside it; `uninstall` moves it back with its contents and mode intact. Marrow never deletes a hook it did not write.
- `install` never removes a shim, since another worktree may still declare that hook. `uninstall` removes all of them.

##### Delegating to prek

A project that already has a `.pre-commit-config.yaml` can keep it. Pin `prek` and make it the check:

```toml
[packages]
prek = "0.6.2"

[hooks]
"pre-commit" = 'prek hook-impl --hook-type=pre-commit --config=.pre-commit-config.yaml -- "$@"'
"pre-push" = 'prek hook-impl --hook-type=pre-push --config=.pre-commit-config.yaml -- "$@"'
```

`prek hook-impl` is the command `prek install` itself registers. Marrow supplies the pinned binary, the arguments and the standard input; `prek` keeps its own file filtering, `stages`, `pass_filenames`, `always_run` and `require_serial`. Do not also run `prek install`: with a recent Git (seen with Git 2.56 and prek 0.6.2) it registers its own hook in `.git/config` instead of writing a file, and Git runs that alongside the shim.

For a project that moves its hooks into `[hooks]`, the `pre-commit` options map as follows:

| pre-commit | `[hooks]` |
| --- | --- |
| `stages = ["pre-push"]` | The key the check is listed under. One entry per stage. |
| `entry = "cmd"` | `run = "cmd"` |
| `pass_filenames = true` (default) | `files = ...` and `"$@"` in `run` |
| `pass_filenames = false` | No `"$@"` in `run` |
| `files` (regex), `types`, `exclude` | `files` pathspecs, for example `*.rs` or `:(exclude)vendor/` |
| `always_run = true` | No `files`, or `always = true` beside it |
| `require_serial = true` | Always the case: one check at a time, one process per batch of names |

---

## 2. `marrow.lock` (Deterministic Lockfile)

Generated by `marrow lock` and committed to version control.
Each lockfile covers a single target and records each package's resolved `url` (or source-build command), 64-hex `sha256`, `source_kind`, `store_key`, and recipe `attestation` metadata. When a package uses a named `[registries]` source or a per-package `repo` fork override, its lock entry also records `registry` and/or `repo` so switching sources or bumping a pinned registry ref invalidates the lock automatically (both fields are omitted for default-catalog entries).
For a package whose recipe pins a signer, it also records what `marrow lock` verified about that digest.
Package entries omit `tag`, `asset` and `manifest_sha256`. An explicit Rust toolchain records its own `manifest_sha256` under `[toolchain.rust]`.
For package-only projects, `sync` can reuse a matching lock or resolve missing and stale entries. Standalone tools and explicit Rust toolchains need their own matching pins. Run `marrow lock` after changing those inputs.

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
attestation_method = "gh-attestation-verify"
attestation_verifier = "gh 2.108.0 sha256:09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e"
attestation_predicate = "https://slsa.dev/provenance/v1"
attestation_repository = "BurntSushi/ripgrep"
attestation_repository_id = "53631945"
attestation_signer = "https://github.com/BurntSushi/ripgrep/.github/workflows/release.yml@refs/tags/16.0.0"
attestation_signer_digest = "669cb4c755db20b26c3af3d923c042ae224c7496"
attestation_source_ref = "refs/tags/16.0.0"
attestation_source_digest = "669cb4c755db20b26c3af3d923c042ae224c7496"
attestation_runner = "github-hosted"
attestation_logged_at = "2026-11-22T22:56:49Z"
```

### Lockfile & Trust Rules

- **Digest resolution (`resolve_package_sha256`)**: For prebuilt packages, `marrow lock` checks in order:
  1. Recipe `[sha256]` for the target, only when the requested version matches `recipe.version`.
  2. A unique existing lock entry with matching `name`, `version`, `target`, non-`source-build` `source_kind`, primary `url`, and valid 64-hex `sha256`.
  3. Online only, Marrow checks `[checksum_index]` (when configured for the target) or `checksum_asset` when configured, regardless of `attestation`. A `[checksum_index]` entry fetches an upstream HTTPS JSON release manifest and requires an exact unique match on the requested version (plus any configured channel, CPU architecture, and archive URL) with a 64 lowercase hexadecimal `sha256`; fetch, parse, missing, duplicate, or malformed-hash errors fail closed without downloading the archive. A text `checksum_asset` requires a unique valid SHA-256 for the asset basename or a single bare hash. Absolute-URL assets fail closed if the checksum file fails to fetch or match.
  4. For a named `github-release` asset at an explicit version different from the recipe version, an absent or unusable checksum triggers an HTTPS request to `api.github.com/repos/{owner}/{repo}/releases/tags/{tag}`. Marrow requires a non-draft release for that repository and tag, with exactly one asset of the requested name, state `uploaded`, the exact upstream download URL and a `sha256:` digest with 64 hexadecimal digits. Unsafe path segments, lookup failures or invalid metadata stop resolution. Marrow never downloads the binary to calculate this pin or falls back to a source build.
  5. For other prebuilt packages still unresolved online, Marrow downloads the artifact to a temporary file, computes its SHA-256 locally and stores it in `blobs/sha256/<digest>`.
- **`marrow lock --offline`**: Makes no network requests. For prebuilt packages, it uses only steps 1–2 and fails if no digest exists. It cannot verify an attestation, so a package that pins a signer locks offline only when `marrow.lock` already holds a verified record for the same digest and signer. For `from_source = true` packages, it still writes a synthetic `source-build` lock entry without running commands.
- **`marrow sync --offline`** makes no network requests and never runs a source build. The CLI rejects combining `--offline` with `--from-source`. A manifest package with `from_source = true` requires a matching local recipe and a valid published installation. For package-only projects, missing or stale entries resolve locally.
- **Prebuilt packages** reuse existing real store directories without reading or rehashing cached blobs. Before extracting a downloaded or cached regular-file blob, `sync` checks `sha256(bytes) == lockfile.sha256` (case-insensitive 64-hex) and aborts on mismatch.
- **Attestation verification (`marrow lock`)**: For a prebuilt package whose recipe has a `[provenance]` table, the lock is written only after the build provenance of the exact digest being recorded has been verified.
  1. Marrow installs the GitHub CLI pinned by its own catalog into the store (first use only, about 15 MB) and fetches the artifact into `blobs/sha256/`, checking its SHA-256. A later `sync` reuses that blob.
  2. It fetches the attestation bundles GitHub holds for `sha256:<digest>` in the recipe's repository and runs `gh attestation verify` on the artifact with the recipe's repository, signer workflow and source ref, the SLSA v1 predicate type and the GitHub Actions token issuer. The CLI runs for at most two minutes, without your token or GitHub CLI settings and with its telemetry off. Only proxy and CA certificate variables are passed on.
  3. It reads the verified result and requires the certificate's repository ID, signer workflow, source ref and runner type to equal the recipe's, and the attested subjects to contain the digest.
  - Any failure is a lock error and leaves `marrow.lock` unchanged: a missing attestation, a rejected signature or bundle, a different signer, repository ID, ref or runner, an unreadable response, or no network.
  - A verified record for the same version, target, URL, digest and signer is carried forward without new network requests. Marrow trusts the record as it trusts the digest beside it, so review changes to a committed `marrow.lock`. Delete the package's entry to force a fresh check.
  - `marrow lock --dangerously-skip-attestation-verification` verifies nothing. Each package that pins a signer and has no carried-forward record is written with `attestation_method = "skipped"`, and the command prints a warning per package. A skipped record is never carried forward.
  - A lookup that only asks GitHub whether an attestation exists is not a verification, and Marrow has no such mode.
- **Attestation records**: the `attestation_*` keys of a package entry. They are absent when the recipe pins no signer and in locks written by earlier versions.

  | Key | Meaning |
  | --- | --- |
  | `attestation_method` | `gh-attestation-verify`: a Sigstore bundle verified by the pinned GitHub CLI and matched against the recipe. `skipped`: the opt-out; no other key is present. |
  | `attestation_verifier` | The GitHub CLI version and the SHA-256 of the archive it came from. |
  | `attestation_predicate` | The attested predicate type, `https://slsa.dev/provenance/v1`. |
  | `attestation_repository`, `attestation_repository_id` | The source repository and its numeric ID from the certificate. |
  | `attestation_signer`, `attestation_signer_digest` | The signing workflow with its ref, and its commit. |
  | `attestation_source_ref`, `attestation_source_digest` | The ref and commit the artifact was built from. |
  | `attestation_runner` | `github-hosted` or `self-hosted`. |
  | `attestation_logged_at` | The earliest signed time at which a transparency log or timestamp authority witnessed the signature. |

  Every value comes from the signing certificate or the signed timestamp. None comes from the statement's predicate, which the build itself writes. To check a record again by hand, download the `url` and run `gh attestation verify <file> --repo <attestation_repository> --signer-workflow <attestation_signer without https://github.com/ and @ref> --source-ref <attestation_source_ref> --source-digest <attestation_source_digest> --signer-digest <attestation_signer_digest>`.
- **Lock schema version**: stays `1`. The attestation keys are optional additions to `[package.<name>]`. Earlier Marrow versions ignore them and drop them when they rewrite the lock, and a lock without them stays valid. A record that is incomplete or names an unknown method is rejected.
- **`sync` and activation do no attestation work**. With a matching lock, `sync` trusts the recorded digest and record. When `sync` would have to resolve a new entry for a package that pins a signer, it stops and asks for `marrow lock` instead of writing an unverified entry.
- **Unverified metadata**: The `attestation` string is descriptive. Without a `[provenance]` table Marrow does **not** verify GitHub Artifact Attestations, Sigstore signatures, or SLSA provenance, and it never cross-checks pinned `[sha256]` or lock digests against `checksum_asset`.
- **Source builds** require `--from-source` or `from_source = true`. The lock records `source_kind = "source-build"`, `attestation = "none"`, and the SHA-256 of `source-build:<name>:<version>:<cmd>`. Before building or reusing an installation, `sync` checks the locked command and declared binaries against the resolved recipe. The digest covers the build inputs listed above, excluding the output bytes.
  - Marrow runs the command in a private sibling directory of the final installation. Only the build subprocess receives that directory as its absolute `CARGO_INSTALL_ROOT` and a temporary `CARGO_HOME` inside it. Marrow removes the temporary Cargo home before publication.
  - After a successful exit, Marrow creates the reserved `.marrow-complete` file containing the store key. A builder-supplied entry at that path fails the build. Marrow validates the marker and all declared binaries before renaming the directory atomically into the store and again on every cache hit. Each binary must be a nonempty, executable regular file inside the installation with no symlink redirection or hard links.
  - Older installations without a marker require one online sync to rebuild them.
- **Trusted inputs**: Review `marrow.toml` (`[registries]`, `from_source = true`), package recipes, committed `marrow.lock`, and upstream HTTPS endpoints (especially for unpinned overrides or download-and-hash fallback).
- **Environment key** — Marrow hashes the target, absolute project root, manifest bytes and lockfile bytes. The first 16 hexadecimal digits identify the view under `envs/`.

---

## 3. `packages/<name>.toml` (Package Catalog Manifest)

Defines how to fetch, verify, extract, link, and (optionally) build a single package.

### Schema

This example uses digest placeholders. The [ripgrep recipe](../packages/ripgrep.toml) contains the actual SHA-256 values.

```toml
name = "ripgrep"
version = "16.0.0"
tag = "16.0.0"
description = "Line-oriented regex search tool"
homepage = "https://github.com/BurntSushi/ripgrep"
license = "MIT OR Unlicense"
repo = "BurntSushi/ripgrep"
source_kind = "github-release"
attestation = "github-provenance" # verified at lock only together with [provenance] below
checksum_asset = ""               # optional release filename or HTTPS URL consulted during online lock when unpinned
bins = ["rg"]
strip_components = 1
mirrors = []

[assets]
darwin-arm64 = "ripgrep-{version}-aarch64-apple-darwin.tar.gz"
darwin-x86_64 = "ripgrep-{version}-x86_64-apple-darwin.tar.gz"
linux-x86_64 = "ripgrep-{version}-x86_64-unknown-linux-musl.tar.gz"
linux-arm64 = "ripgrep-{version}-aarch64-unknown-linux-musl.tar.gz"
windows-x86_64 = "ripgrep-{version}-x86_64-pc-windows-msvc.zip"

[sha256]
darwin-arm64 = "<lowercase 64-hex sha256>"
darwin-x86_64 = "<lowercase 64-hex sha256>"
linux-x86_64 = "<lowercase 64-hex sha256>"
linux-arm64 = "<lowercase 64-hex sha256>"
windows-x86_64 = "<lowercase 64-hex sha256>"

[source_build]
kind = "cargo"
cmd = "cargo install --locked --git https://github.com/BurntSushi/ripgrep --tag {tag}"

[provenance]
repository_id = "53631945"
workflow = ".github/workflows/release.yml"
ref = "refs/tags/{tag}"
```

### Field Rules

- **Schema version (`schema_version`)** — Optional integer defaulting to `1`. Schema `1` rejects the schema `2` fields below. Higher versions fail with an upgrade message. Schema `2` recipes work in project manifests, `marrow.profile.toml` and `marrow.machine.toml`.
- **Per-target tables (`[target.<target>]`, schema 2)** — Replaces `[assets]` and `[sha256]` (which are rejected in schema 2) with one table per target containing required `asset` and optional `sha256`, `strip_components`, and `bins`. Command resolution precedence is exact `[bins_by_version]` match, then `[target.<target>].bins`, then top-level `bins`.
- **Explicit command paths (`name=path`, schema 2)** — A `bins` entry may map a command name to a relative path inside the extracted package root (for example `"git=bin/git"` or `"lua-language-server=bin/lua-language-server"`). Plain names keep the default lookup.
- **Command launchers (`[wrap]`, schema 2)** — When `[wrap]` is present (even empty), Marrow writes a POSIX `sh` launcher in `envs/<env-key>/bin/` (or a profile or machine generation's `bin/`) instead of a symlink. Each key is an environment variable set only if unset (`${VAR+x}`) to `<package-root>/<relative-path>`, and the launcher `exec`s the real binary with `"$@"`. Recipes with `[wrap]` must declare every command as `name=path`; neither `[wrap]` nor `name=path` can be combined with `[source_build]`.
- **Template placeholders** in `[assets]`, `[target.<target>].asset`, `checksum_asset`, `[checksum_index].<target>.url`, and `[source_build].cmd` use `{version}` for the requested version and `{tag}` for the corresponding release tag. A source build can override the recipe version only if its command includes `{version}` or `{tag}`. In source commands, substituted versions (including overrides used to derive tags) and names must start with an ASCII letter or digit and may then include ASCII letters, digits, `.`, `_`, `+`, and `-`. Tags also allow `@` anywhere and `/` after the first character, as in `@biomejs/biome@2.6.12`.
- **JSON checksum indices (`[checksum_index]`)** — Optional per-target table mapping `<target>` to an inline table for publishers that list archive digests in a JSON release manifest (`{ "base_url": "...", "releases": [ { "version": "...", "channel": "...", "<arch_key>": "...", "sha256": "..." } ] }`) rather than per-file checksum text. Supported keys are `url` (required HTTPS manifest URL), `channel` (optional exact `"channel"` value to match), `arch_key` (JSON key for CPU architecture, default `"arch"`), `arch` (optional exact architecture value to match), and `archive_key` (optional archive path key verified against the resolved asset URL, joined with `"base_url"` when relative). Matching is exact on `"version"` and every configured filter; missing, duplicate, malformed (not exactly 64 lowercase hex characters), or unparsable manifests fail closed without downloading the archive.
- **`[provenance]`** pins the signer of the release's GitHub build provenance and makes `marrow lock` verify it. It requires `attestation = "github-provenance"`, `source_kind = "github-release"` and an `owner/name` `repo`. Unknown keys and non-string values are errors. Add it only after verifying the release, and read the identity from the certificate (`gh attestation verify <file> --repo <repo> --format json`), not from the repository's current workflow files.

  | Key | Required | Description |
  | --- | --- | --- |
  | `repository_id` | Yes | Numeric ID of `repo`. A renamed or recreated repository keeps its name but not its ID. |
  | `workflow` | Yes | Path of the signing workflow, `.github/workflows/<file>.yml` or `.yaml`. |
  | `ref` | Yes | Source ref the release is built from, `refs/tags/...` or `refs/heads/...`. May contain `{tag}` or `{version}`, so a version override is held to its own tag. |
  | `signer_repository` | No | Repository holding `workflow` when it is a reusable workflow elsewhere. Defaults to `repo`. |
  | `runner` | No | `github-hosted` (default) or `self-hosted`. Must equal what the certificate states, so a self-hosted build is accepted only when the recipe says so. |

- **Version-specific binaries** — An optional `[bins_by_version]` table replaces `bins` for an exact prebuilt version, for example `"2.0.0" = ["tool", "tool-fmt"]`. Other versions and source builds use the target or top-level `bins`. Marrow records the selected list in the lockfile.
- **Supported archive/binary formats**:
  - Marrow extracts `.tar.gz` / `.tgz`, `.tar.xz` / `.txz` and `.tar.bz2` / `.tbz2` with tar. It passes `strip_components` when set and retries without stripping if that command fails.
  - ZIP extraction preserves the archive layout and ignores `strip_components`.
  - Marrow decompresses single-file `.gz` downloads, single-file `.bz2` downloads (schema 2 only, via `bzip2 -dc`), or writes raw binaries to a new executable file named for the first declared command, falling back to the package name.
- **Binary resolution in store** — For plain command names, Marrow checks the package root, then `bin/`, then the same two locations one directory deeper, and symlinks the result into `envs/<env-key>/bin/`. For `name=path`, it resolves `<package-root>/<path>` directly.
- **Lock fields and older releases** — Schema 2 lock entries keep top-level `version = 1` and record `schema_version = 2`, the resolved `strip_components` and `bins` (including `name=path`), optional `wrap = ["VAR=rel/path", ...]` when `[wrap]` is present, and a `marrow:store:v2` `store_key`. Marrow 0.1.0 and 0.1.1 see no `[assets]` in schema 2 recipes and fail before downloading, and reject schema 2 lock entries on `store_key` mismatch.
- **Target omission**: If upstream does not publish a binary for a given target (e.g., `linux-arm64`), omit that target rather than guessing a filename.
- **Registry index** — [`packages/index.toml`](../packages/index.toml) lists versions and recipe paths. The CLI looks up recipes by filename. `marrow pkg list` scans registry directories and skips `index.toml`.

---

## 4. `marrow.profile.toml` (Tier 2 — User Profile)

Lives at `$XDG_CONFIG_HOME/marrow/marrow.profile.toml`, falling back to `~/.config/marrow/marrow.profile.toml` (or an explicit path passed to `marrow profile plan [path]` / `marrow profile sync [path]` / `marrow profile switch [path]`). A profile pins packages, exports literal environment variables (`[env]`), adds per-shell init snippets (`[shell.init]`), manages files under `$HOME` (`[files]`), varies all of these by target and host, and runs commands after a switch (`[activation.<name>]`). `plan` is read-only, `sync` prepares without activating, and every `switch` creates a generation that `rollback` can undo.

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
neovim = { version = "0.13.0", aliases = { vim = "nvim", vi = "nvim" } }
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

[files]
".gitconfig" = { source = "dotfiles/gitconfig", mode = "0644" }
".config/foo/bar.conf" = { text = "key = value\n", mode = "0600" }

[target.darwin-arm64.packages]
fd = "10.5.1"

[host.work-laptop.env]
EDITOR = "code --wait"

[activation.font-cache]
cmd = "fc-cache -f"
when = "changed"
```

`marrow profile plan [path] [--target <triple>]` is read-only. It resolves registries strictly from:

1. `MARROW_REGISTRY`, when explicitly set.
2. `[registries].default` resolved relative to the profile manifest directory (or verbatim when absolute).
3. A bundled `packages/` directory next to the `marrow` executable (`<exe_dir>/../packages` and `<exe_dir>/packages`).

User profile planning, syncing, and switching never consult an implicit current project directory or fall back to `./packages` relative to the current working directory. `[registries]` also accepts local named registries (`fork = "./my-packages"`, `fork = { path = "..." }`, or `[registries.fork] path = "..."`), and `[packages]` entries accept an exact pinned version string or an inline table `{ version = "<exact>", source = "<registry>", aliases = { <alias> = "<target-bin>" } }` (`from_source`, `repo`, remote `github:`/`https://` registries, and unknown keys are rejected until profile locking exists; aliases are symlinked into `gen-<N>/bin/`, included in generation metadata and fingerprints, and restored on `profile rollback`). `plan` verifies exact pinned package versions and SHA-256 recipe metadata for the target, and prints sorted packages with their state (`cached (store)`, `cached (blob)`, or `download`) and `sha256` digest without printing raw asset URLs. When present, it also lists `[env]` variable names, `[shell.init]` shells, `[files]` paths and `[activation]` step names (never values, file contents or commands). It performs no network requests, writes no files, and executes no hooks or shell init. `--target` also selects that target's `[target.<target>.*]` sections.

#### `[env]` and `[shell.init]`

- `[env]` maps variable names to literal string values. Names must match `[A-Za-z_][A-Za-z0-9_]*`; `PATH`, `PWD`, `OLDPWD`, `_`, and `MARROW_*` are reserved. Values must be strings and must not contain NUL, LF, or CR. Empty strings are values. Nothing is expanded: `$`, backticks, quotes, and backslashes are exported verbatim.
- `[shell.init]` maps `zsh`, `bash`, `fish`, or `nu` to trusted init code that is copied verbatim (NUL is rejected). Any other shell key, a bare `[shell]` table, `[env.*]` subtables, non-string values, root keys, and unknown keys or sections fail the whole command before anything is written. Error messages name the offending key but never echo values.
- `[profile].shell`, when set, must be one of the same four shells (`zsh`, `bash`, `fish`, `nu`); any other value fails the whole command.
- There is no templating or expansion. Use [target and host sections](#per-target-and-per-host-sections) to vary values.
- For a profile that has either section, generations also contain four pre-rendered, owner-only (`0600`) snapshots: `gen-<N>/shell.zsh`, `shell.bash`, `shell.fish`, and `shell.nu`. Each holds the literal exports for that shell (single-quoted for POSIX shells and fish, escaped double-quoted for Nushell) followed by that shell's init snippet. The generation metadata records each snapshot's SHA-256 (`shell.zsh=`, `shell.bash=`, `shell.fish=`, `shell.nu=`, all four in that order, after the headers and before the bins), and the fingerprint covers the same digests. Every generation load (`sync`, `switch`, and `rollback`) requires the `shell.*` files to be exactly the recorded ones: regular files (not symlinks) whose bytes match their digests. A missing, edited, or non-regular snapshot, or any `shell.*` file in a generation that records none, makes the generation invalid. Profiles without these sections render no snapshots, so package-only fingerprints and generations are unchanged, and older snapshot-free generations remain valid.
- `marrow hook <shell>` starts with one guarded line, using only shell builtins, that loads `<state_dir>/current/shell.<shell>` once at startup. No process is spawned and nothing runs per prompt or per directory change (`marrow env --synced-only` is unchanged). A missing snapshot, for example with no profile or an older package-only generation, is a silent no-op. For Nushell, `source` is resolved at parse time, so the hook uses a `const` that is `null` when the file is absent. Snapshots apply to fresh shells; already-running shells keep their environment.

#### Schema 2 recipes

- Profiles resolve `[target.<target>]` tables, per-target `bins` and `strip_components`, `[bins_by_version]` and `name=path` commands exactly as project manifests do, using the same `marrow:store:v2` store directories.
- A command from a recipe without `[wrap]` is a symlink in `gen-<N>/bin/` to its canonical store binary. Aliases name the command, never the `name=path` entry.
- A command from a recipe with `[wrap]`, and each of its aliases, is a regular `0755` `sh` launcher in `gen-<N>/bin/`. The generation records its SHA-256, and `switch` and `rollback` require the same bytes, the same mode and a real file.

#### `[files]`

- Each key is a path relative to `$HOME`. Empty paths, absolute paths, `~`, `.` or `..` segments, `\`, and control characters (including NUL, CR and LF) are rejected, as are two entries that differ only in case or where one is inside the other.
- Each value is an inline table with exactly one of `source` (a file relative to the profile manifest's directory, at most 16 MiB) or `text` (inline content), plus an optional `mode`. `mode` is an octal string, `"0644"` by default. It must let the owner read the file and cannot set setuid, setgid or sticky bits. Unknown keys are rejected.
- `plan`, `sync` and `switch` all fail if a `source` cannot be read.
- Marrow copies each file to `gen-<N>/files/<path>` with exactly the requested mode, whatever the `umask`. Generation metadata and the fingerprint record its path, mode and SHA-256. File contents are never printed.
- `sync` stages the copies but never touches `$HOME`. `switch` links `$HOME/<path>` to `<state_dir>/gen-<N>/files/<path>`, creating missing parent directories. It then removes links that earlier generations made and this one does not list. Directories are never removed.
- **Your own files are never replaced.** If `$HOME/<path>` exists and is not a link this profile made, `switch` and `rollback` stop before changing anything and name the path. They also stop if a parent is not a directory, leads outside `$HOME`, or is inside the profile state directory. If a link cannot be created partway through, Marrow restores the previous generation's links and leaves `current` alone.
- Running `switch` again with an unchanged profile recreates managed links that are missing.
- **Editing a managed file.** The link points at the generation's copy, so a program that writes through it changes that copy. The next `switch` then stops and names the file instead of discarding the edit. Copy the edit into your profile and switch again: Marrow accepts the changed copy once the profile provides the same bytes. A generation whose files were edited is no longer valid for `rollback`.

#### Per-target and per-host sections

- `[target.<target>.packages]`, `.env`, `.files` and `.shell.init` apply when `<target>` is the active target, such as `darwin-arm64` or `linux-x86_64`.
- `[host.<hostname>.packages]`, `.env` and `.files` apply on the named host, ignoring case. Quote names that contain dots: `[host."mac.example.com".env]`. The host name is `MARROW_HOSTNAME` if set, then the system host name (`uname -n`), then `/etc/hostname`. The whole name must match, so `mac` does not match `mac.local`.
- Host entries override target entries, which override base entries, wherever they appear in the file. An override replaces the whole entry: a package pin with its aliases and source, a variable, a file, or one shell's snippet.
- Unknown targets, malformed host names and any other section under `[target]` or `[host]` are errors. Sections that do not apply are still validated. If a profile has `[host.*]` sections and no host name can be found, the command fails.

#### `[activation.<name>]`

- `cmd` is a command for `/bin/sh -c`. `when` is `"changed"` (the default) or `"always"`. Names use ASCII letters, digits, `-` and `_`.
- Only `marrow profile switch` runs steps. `plan`, `sync` and `rollback` never do. `changed` steps run when the switch activates a generation; `always` steps run after every successful switch. Steps are part of the fingerprint, so editing one creates a new generation.
- Steps run in name order, in the manifest's directory, after the switch is complete and its lock is released. The generation's `bin/` comes first on `PATH`, and the profile's `[env]` is applied. `[shell.init]` is not.
- The first step that fails stops the rest, and `switch` exits with its code. The new generation stays active. The next `switch` runs that generation's `changed` steps again until they all succeed, so make them safe to repeat.

`marrow profile sync [path] [--offline]` explicitly prepares pinned prebuilt host packages in the normal content-addressed store without activating them:

- Enforces the host target (rejects `--target`) and reuses the same scoped profile-only recipe discovery and exact version/SHA-256 pin validation as `profile plan` (no project files, no CWD `./packages` fallback, no `marrow.lock` or `envs/` generation).
- Preflights all recipes, exact pins, SHA-256 digests, download URLs (HTTPS-only), binary names, exact and case-insensitive binary collisions, and real store directory types before performing any network download or extraction.
- Treats already-installed real store package directories as warm cache hits with no artifact I/O, no blob reads or rehashing, and no network requests.
- In `--offline` mode, restores missing store packages strictly from regular-file cached blobs whose bytes match the pinned SHA-256, failing closed on missing or corrupt blobs without network activity.
- In online mode, reuses verified cached blobs or downloads pinned prebuilt artifacts using Marrow's existing HTTPS-only and GitHub-only `GITHUB_TOKEN` protections, verifying SHA-256 digests before atomic store extraction.
- Never runs hooks, source builds, or installed tools, and never writes shell rc files or flips `current` (leaving any active `current` generation untouched on success or failure). For a package-only profile it writes no profile state directories or generations.
- For a profile with `[env]`, `[shell.init]` or `[files]`, resolves the state directory and reads file sources before any network access. After the store is ready, it stages a *prepared* generation using the same validation, writer lock, and staging path as `switch`: bins plus the shell snapshots and managed files, with `prev` set to the active generation. It does not flip `current` or touch `$HOME`. Re-running sync reuses a matching prepared generation, and does nothing when the active generation already matches.

`marrow profile switch [path]` activates an immutable bin generation for already-installed pinned packages on the host target only:

- Uses the same scoped recipe discovery as `profile plan`, performs no network requests and executes no recipes or target artifacts. Outside the state directory it changes only the links declared in `[files]`, then runs `[activation]` steps. It never writes shell rc files; shell state changes only through the generation's snapshots.
- Fails before creating or changing `current` if any pinned package is absent from the store (reporting what is missing), if a package root in the store is a symlink (including a symlink to a sibling package) rather than a direct real directory, if any declared binary name is unsafe or collides (exact or case-insensitive), if any declared binary is missing, dangling, escapes its package directory, is not a regular file, or is not effectively executable for the current user, or if `current` is a foreign or corrupt entry. Valid internal symlinks that resolve to an effectively executable regular file inside the same package directory (such as `npm`) are retained.
- Stages immutable generations under `$XDG_STATE_HOME/marrow/profile/gen-<N>` (falling back to `$HOME/.local/state/marrow/profile/gen-<N>`; the selected base variable must be an absolute path) using exclusive temporary staging paths (never wiping preexisting foreign paths) and atomically replaces the relative `current` symlink only after every declared binary passes validation.
- When the profile has `[env]`, `[shell.init]` or `[files]`, a valid prepared generation newer than `current` is adopted instead of staging another. To qualify, it must pass full generation validation, match the fingerprint, bin list, recorded snapshot digests and file list, and record the active generation as `prev`. Otherwise `switch` stages and activates a new generation directly, so `sync` is not required first.
- Serializes concurrent `profile sync` generation preparation, `profile switch`, and `profile rollback` writers per profile state directory via a non-blocking exclusive OS file lock (`flock`) on `<state_dir>/.lock` held from before reading `current` through commit/flip; concurrent contenders fail clearly as busy without altering `current` or generation history. The OS releases the lock automatically on writer exit or crash, while foreign non-regular entries at `<state_dir>/.lock` (symlinks, directories, special files) fail closed without deletion (safe recovery: confirm no `marrow profile` writer is running, then inspect and move or remove the foreign entry manually).
- Repeat `switch` calls on the same valid inputs are a no-op (no new generation is created and `current` is untouched) only when the active generation passes validation, has well-formed unique metadata headers, its recorded bin list matches the planned binaries, and any launchers, snapshots and managed files match their recorded digests and the plan; malformed, mismatched, or modified state is rejected.
- Generations with launchers or managed files write metadata `version=2`. All others still write `version=1`, byte for byte as before, and existing generations stay valid. Marrow releases that predate version 2 refuse those generations instead of misreading them.

`marrow profile rollback` restores the previous generation recorded in the active generation's immutable metadata without reading the current source manifest:

- Performs no network requests and never executes target artifacts.
- Acquires the same per-state-directory `<state_dir>/.lock` writer lock before reading `current` (failing clearly as busy on contention and creating no state on a cold missing profile state directory).
- Validates that `current` is a managed symlink to a real `gen-<M>` directory with well-formed unique metadata headers (never following foreign links), revalidates the previous generation's metadata, `bin/` entries, direct real store package roots (rejecting sibling package-root symlinks), canonical store targets inside each package directory, effective executable permissions, and launchers, shell snapshots and managed files against their recorded digests (missing, edited, non-regular, or unexpected `shell.*` files fail), leaving `current` unchanged on any validation failure.
- Points `[files]` links back at the previous generation's copies and removes links only the rolled-back generation had, with the same conflict checks as `switch`. Runs no activation steps.
- Atomically flips `current` back to `gen-<M>` using an exclusive temporary symlink without wiping preexisting foreign staging paths. Fresh shells then load that generation's snapshots. If it is a package-only generation, they load none.

Root keys, unknown keys or sections, and invalid or unavailable pins are rejected with an explicit error.

---

## 5. `marrow.machine.toml` (Tier 3 — Machine Configuration)

Describes pinned tools, background services and system settings for one macOS or Linux machine. Marrow reads the explicit `[path]` argument, then `$MARROW_MACHINE_CONFIG`, then `/etc/marrow/marrow.machine.toml`.

```toml
[machine]
hostname = "workstation-01"
target = "darwin-arm64"

[registries]
default = "packages"

[packages]
ripgrep = "16.0.0"
neovim = { version = "0.13.0", aliases = { vim = "nvim" } }

[services.caddy]
cmd = "caddy run --config /etc/caddy/Caddyfile"
restart = "on-failure"
cwd = "/srv/www"
env = { XDG_DATA_HOME = "/var/lib/caddy" }

[darwin.defaults."com.apple.dock"]
autohide = true
tilesize = 40

[darwin.casks]
install = ["ghostty", "raycast"]

[linux.sysctl]
"fs.inotify.max_user_watches" = 524288
```

Parsing is strict. Root keys, unknown sections and keys, duplicate tables and keys, array tables, and floating package versions fail the whole command before anything changes. Errors name the key and never print `cmd`, `env` or preference values.

### Sections

| Section | Keys |
| --- | --- |
| `[machine]` | `hostname` labels the plan; Marrow does not rename the host. `target` must match the host for `sync` and `switch`. Both are optional. |
| `[registries]`, `[packages]` | The same exact pins, `source`, `aliases` and local registries as [`marrow.profile.toml`](#4-marrowprofiletoml-tier-2--user-profile). Remote registries, `repo` and `from_source` are rejected. |
| `[services.<name>]` | See below. Names use letters, digits, `-` and `_`. |
| `[darwin.defaults.<domain>]` | Preference keys with a boolean, integer or string value, written with `defaults write`. |
| `[darwin.casks]` | `install` lists Homebrew casks. Missing ones are installed. Marrow never uninstalls a cask. |
| `[linux.sysctl]` | Kernel settings with an integer or string value. |

#### `[services.<name>]`

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `cmd` | `string` | required | Command run with `/bin/sh -c`. |
| `enabled` | `bool` | `true` | A disabled service appears in `plan` only. Switching to `false` stops and removes its unit. |
| `restart` | `string` | `"on-failure"` | `"no"`, `"on-failure"` or `"always"`. |
| `cwd` | `string` | none | Absolute working directory. |
| `env` | inline table | none | String variables. Do not put secrets here: installed unit files are world-readable. |
| `label` | `string` | `com.marrow.<name>` (launchd), `marrow-<name>` (systemd) | Unit name for both systems, without an extension. |

A service's `PATH` starts with the active generation's `bin` directory, followed by the system directories, unless `env` sets `PATH`. Control characters are rejected in every string.

### Commands

`marrow machine plan [path] [--target <triple>]` is read-only. It validates the manifest and lists packages with their state (`cached (store)`, `cached (blob)` or `download`), services, preference count, casks and sysctl entries. Without `--target` it uses `[machine].target`, then the host. It runs no host tools and uses no network.

`marrow machine sync [path] [--offline]` prepares the pinned packages in the store with the same checks as `marrow profile sync`. It activates nothing.

`marrow machine switch [path] [--dry-run]` activates the manifest. Packages must already be in the store, so run `sync` first. `--dry-run` prints the changes without making them.

`marrow machine rollback` returns to the previous generation without reading the manifest.

### Generations

The state directory is `$MARROW_MACHINE_STATE_DIR`, then `$XDG_STATE_HOME/marrow/machine`, then `$HOME/.local/state/marrow/machine`. Add its `current/bin` to your `PATH` to use the tools.

```text
<state>/
├── .lock                        # Writer lock (flock)
├── current -> gen-2
└── gen-2/
    ├── bin/                     # Links to store binaries and aliases, or `[wrap]` launchers
    ├── services/                # launchd .plist and systemd .service for each service
    ├── sysctl.conf              # With [linux.sysctl]
    ├── darwin-defaults-prev.txt # On macOS: preference values before this switch
    └── generation               # Headers, scope, file digests and bins
```

The `generation` file uses the profile format (`version=1`, or `version=2` with launchers, then `target=`, `fingerprint=`, `prev=`, then bins), with `scope=`, one `unit.<file>=<sha256>` per service file, `sysctl=<sha256>` and `defaults=<sha256>` between them. Every load checks that the recorded files, and only those, are present and match.

### Applying changes

- **Scope** — Root manages system services. Other users manage their own. A generation records its scope, and the other scope cannot switch or roll it back.

  | | System (root) | User | Override |
  | --- | --- | --- | --- |
  | launchd | `/Library/LaunchDaemons` | `~/Library/LaunchAgents` | `MARROW_LAUNCHD_DIR` |
  | systemd | `/etc/systemd/system` | `$XDG_CONFIG_HOME/systemd/user` or `~/.config/systemd/user` | `MARROW_SYSTEMD_DIR` |
  | sysctl | `/etc/sysctl.d/99-marrow-machine.conf` | requires root or the override | `MARROW_SYSCTL_DIR` |

- **Other platform** — macOS sections are skipped with a note on Linux, and `[linux.sysctl]` is skipped on macOS.
- **Foreign files** — Marrow replaces or removes only regular files that carry its own marker comment. Anything else at a unit or sysctl path stops the command before the host changes.
- **Services** — New and changed units are restarted. A change to any pinned package also restarts services. Unchanged services keep running, and units that left the manifest are stopped and removed.
- **Order** — `switch` records current preference values, installs casks, stages the generation, writes preferences and sysctl, flips `current` atomically, then updates services. A repeated `switch` with the same inputs does nothing and does not check the host for drift.
- **Failure** — If a step fails, Marrow restores the previous generation and reports the error. Installed casks stay. A `.pending` marker covers interruptions: the next `switch` or `rollback` first finishes undoing the interrupted generation.
- **Rollback** — Both generations are validated first. Marrow then restores the recorded preference values, sysctl file and service units, and flips `current`. Keys that did not exist before are deleted.

### Limits

- A preference that currently holds an array, dictionary, date or data value stops `switch`, because it could not be restored.
- Preferences belong to the user who runs the command. Some apps read them only after a restart (`killall Dock`).
- Removing a preference from the manifest leaves its value in place. Removing a sysctl entry leaves the running kernel value until reboot.
- Homebrew refuses to run as root, so `[darwin.casks]` needs a user-scope switch.
