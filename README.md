<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/lockup-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/lockup-light.svg">
    <img alt="marrow" src="assets/lockup-light.svg" width="284" height="64">
  </picture>
</p>

<p align="center">
  <strong>Fast, deterministic development environments and version-pinned prebuilt packages, built with Blood.</strong>
</p>

<p align="center">
  <a href="docs/architecture.md">Architecture</a> ·
  <a href="docs/manifest-spec.md">Manifest Spec</a> ·
  <a href="docs/performance-and-prior-art.md">Performance &amp; Prior Art</a> ·
  <a href="docs/migration-from-devenv.md">Migrate from DevEnv</a> ·
  <a href="packages/index.toml">Package Catalog</a>
</p>

---

**marrow** replaces Nix/DevEnv-style project environments with a simpler TOML manifest, prebuilt cached GitHub Release artifacts, and zero-prefix isolated environment activation when you `cd` into a project.

Built in [Blood](https://github.com/anomalyco/blood) (`v0.0.28`), marrow compiles to a single sub-megabyte native binary with explicit capability services and deterministic offline tests.

## Why marrow

- **Instant isolated environment view on `cd`** — `marrow hook` runs `marrow env --synced-only` to activate only a previously explicitly synced `~/.cache/marrow/envs/<env-key>/` snapshot for that exact project root, manifest, lockfile, and host target, cleanly restoring your previous `PATH` and env vars when leaving or entering an unsynced/modified project.
- **Zero-prefix tools and scripts** — project binaries, `[scripts]` (shell, bash, nu, deno), and ecosystem bins (`node_modules/.bin` for `pnpm`/`npm`, Deno bin dirs) run directly by name without `pnpm`, `npx`, or `marrow run` prefixes.
- **Prebuilt artifacts by default** — resolves upstream GitHub Releases with pinned SHA-256 checksums and provenance metadata (`github-provenance` / `checksum`), caches blobs content-addressed under `~/.cache/marrow/blobs/sha256`, and falls back to mirrors or explicit `--from-source` builds only when requested.
- **Flat TOML, zero expression evaluation** — no lazy Nix evaluation, no daemon IPC, no massive `print-dev-env` shell dumps. Warm activation hashes `marrow.toml` + `marrow.lock` + target and reads a pre-rendered shell snapshot.
- **One coherent roadmap** — project environments (`marrow.toml`, replacing DevEnv) first, extending to user profiles (`marrow.profile.toml`, replacing Home Manager) and machine configs (`marrow.machine.toml`, replacing nix-darwin / NixOS). Linux (`x86_64`, `arm64`) and macOS (`arm64`) first; Windows planned.

## Install

On Linux (x86_64 or arm64) or Apple silicon macOS, run the installer with `sh`.

```sh
curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh -o install-marrow.sh &&
  sh install-marrow.sh
```

Pass a version such as `sh install-marrow.sh 0.1.0` to pin a release. The installer checks SHA-256 and verifies build provenance if `gh` is installed. Put `~/.local/bin` on your `PATH` and add the printed hook line to your shell configuration.

## Quickstart

### Build from source (Blood `v0.0.28`)

Bootstrap the initial `marrow` binary using a verified Blood `v0.0.28` release archive (matching the SHA-256 digests in [`packages/blood.toml`](packages/blood.toml)), or an already-installed Blood `0.0.28`:

```sh
# Bootstrap once with a verified Blood 0.0.28 toolchain (example: macOS arm64)
mkdir -p .blood/bootstrap target && \
  curl -fsSL -o .blood/bootstrap/blood-0.0.28-macos-arm64.tar.gz \
    https://github.com/anomalyco/blood/releases/download/v0.0.28/blood-0.0.28-macos-arm64.tar.gz && \
  echo "67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1  .blood/bootstrap/blood-0.0.28-macos-arm64.tar.gz" | shasum -a 256 -c - && \
  tar -xzf .blood/bootstrap/blood-0.0.28-macos-arm64.tar.gz -C .blood/bootstrap && \
  .blood/bootstrap/blood build marrow.main -o target/marrow
```

Once a `marrow` binary exists, Marrow provisions its own pinned Blood `0.0.28` (with `std-store/` and `share/`) alongside the rest of `[packages]`:

```sh
./target/marrow lock --offline
./target/marrow sync
./target/marrow run check
./target/marrow run lint
./target/marrow run test
./target/marrow run build
```

### Use in a project

```sh
# 1. Initialize a manifest (templates: rust, deno, pnpm, minimal)
marrow init --template pnpm

# Or migrate an existing DevEnv project
marrow migrate devenv ./devenv.nix > marrow.toml

# 2. Lock and sync prebuilt release artifacts into ~/.cache/marrow
marrow lock
marrow sync

# 3. Enable automatic zero-prefix activation on cd (zsh, bash, fish, or nu)
eval "$(marrow hook zsh)"

# 4. Run tools, project scripts, and node_modules/.bin directly — no prefix needed
lint:format
jq --version
```

### Run npm and Python commands in an empty folder

Start in Bash or Zsh outside a Marrow project with `marrow` on `PATH` and its matching `packages/` directory beside the binary or one level above it. The first lock and sync need network access. Marrow supplies private runtimes. The parentheses keep the hook local to this demo.

```sh
(
set -e
mkdir marrow-demo
cd marrow-demo
cat > marrow.toml <<'TOML'
[tools.npm]
cowsay = "1.6.0"

[tools.python]
httpie = "3.2.4"
TOML
marrow lock
marrow sync
cd ..

if [ -n "${ZSH_VERSION:-}" ]; then
  eval "$(marrow hook zsh)"
else
  eval "$(marrow hook bash)"
fi

cd marrow-demo
[ -z "${BASH_VERSION:-}" ] || _marrow_hook
cowsay hello
cowthink hello
http --version
marrow sync --offline
cd ..
[ -z "${BASH_VERSION:-}" ] || _marrow_hook
)
```

Zsh activates on `cd`. Bash runs the hook at the next prompt, so the explicit `_marrow_hook` calls also make pasted blocks and scripts work. Expect `< hello >` from `cowsay`, `( hello )` from its `cowthink` alias and `3.2.4` from `http`. Leaving restores your previous `PATH`. See [standalone tools](docs/manifest-spec.md#standalone-npm-and-python-tools) for package limits and offline reuse.

### Example `marrow.toml`

```toml
[project]
name = "my-app"
description = "TypeScript monorepo with isolated zero-prefix tooling"

[isolation]
mode = "overlay" # or "strict"
restore = true

[registries]
default = "packages"
mirrors = []

[packages]
pnpm = "12.31.0"
biome = "2.6.12"
jq = "1.8.2"
ripgrep = "16.0.0"

[ecosystems.pnpm]
enabled = true
expose_bins = true # puts ./node_modules/.bin directly on PATH

[env]
NODE_ENV = "development"

[scripts]
"lint:format" = { cmd = "biome check .", shell = "sh", description = "Check formatting and lint rules" }
dev = "pnpm run dev"

[hooks]
"pre-commit" = "lint:format"
```

## CLI overview

| Command | Description |
| --- | --- |
| `marrow init [--template rust\|deno\|pnpm\|minimal]` | Scaffold a starter `marrow.toml` |
| `marrow lock [--offline]` | Resolve pinned versions and SHA-256 digests into `marrow.lock` |
| `marrow sync [--offline] [--from-source]` | Download, verify, extract, and materialize the isolated env (`--offline` reconstructs strictly from verified local cache without network or source builds) |
| `marrow deps [npm [--offline]\|pnpm\|deno\|cargo [--offline]\|go [--offline]]` | Install frozen dependencies with scripts disabled or fetch locked Cargo or [Go dependencies](docs/manifest-spec.md#go-modules). Use `--offline` with npm, Cargo or Go to require cached dependencies. |
| `marrow env [--shell sh\|zsh\|bash\|fish\|nu\|json] [--synced-only]` | Emit activation or restore script (`--synced-only` restricts to synced local snapshots) |
| `marrow hook <zsh\|bash\|fish\|nu>` | Print shell hook for automatic `cd` activation |
| `marrow exec -- <cmd...>` | Execute a command inside the isolated environment |
| `marrow run <script> [args...]` | Execute a declared `[scripts]` entry |
| `marrow which <tool>` | Resolve a tool inside the active project environment |
| `marrow status [--json]` | Show current project, env key, and cache readiness |
| `marrow pkg <list\|info\|search> [...] [--json]` | Inspect the package catalog |
| `marrow cache <status\|path\|verify\|gc> [--json]` | Inspect, verify SHA-256 integrity, or garbage-collect cache |
| `marrow hooks install` | Install executable `.git/hooks/*` from `[hooks]` |
| `marrow migrate devenv [path]` | Convert a `devenv.nix` file into a starter `marrow.toml` |
| `marrow bench [--iterations N] [--json]` | Measure manifest/lock hash and warm env activation latency |
| `marrow doctor [--json]` | Verify host target, store health, and required OS tools |

## Package catalog

`packages/` ships with live-verified GitHub Release manifests indexed in [`packages/index.toml`](packages/index.toml), covering the Blood compiler (`blood`, `0.0.28` across `darwin-arm64`, `linux-x86_64`, and `linux-arm64`) and core developer tools (`ripgrep`, `fd`, `bat`, `jq`, `ast-grep`, `hyperfine`, `dprint`, `gitleaks`, `shfmt`, `taplo`, `actionlint`, `zizmor`, `gh`, `biome`, `deno`, `bun`, `pnpm`, `uv`, `starship`, `atuin`, `cargo-nextest`, `mdt`, `monosecret`, `monostyle`).

## Docs & identity

- [Architecture](docs/architecture.md)
- [Manifest & Catalog Spec](docs/manifest-spec.md)
- [Performance & Prior Art](docs/performance-and-prior-art.md)
- [Migration from DevEnv](docs/migration-from-devenv.md)
- [Brand Identity Sheet](docs/branding/identity.html) (`assets/icon.svg`, `assets/mark*.svg`, `assets/lockup*.svg`)
- Example drop-in configs: [`examples/rust-project`](examples/rust-project/marrow.toml), [`examples/deno-project`](examples/deno-project/marrow.toml), [`examples/pnpm-project`](examples/pnpm-project/marrow.toml), [`examples/npm-project`](examples/npm-project/marrow.toml)

## License

[Apache-2.0](LICENSE)
