<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/lockup-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/lockup-light.svg">
    <img alt="marrow" src="assets/lockup-light.svg" width="284" height="64">
  </picture>
</p>

<p align="center">
  <strong>Project environments and version-pinned packages, built with Blood.</strong>
</p>

<p align="center">
  <a href="docs/architecture.md">Architecture</a> ·
  <a href="docs/manifest-spec.md">Manifest Spec</a> ·
  <a href="docs/performance-and-prior-art.md">Performance &amp; Prior Art</a> ·
  <a href="docs/migration-from-devenv.md">Migrate from DevEnv</a> ·
  <a href="packages/index.toml">Package Catalog</a>
</p>

---

**marrow** reads a project’s `marrow.toml`, locks package versions and checksums, and builds a directory of tools and scripts. A shell hook adds them to `PATH` when you enter a synced project.

[Blood](https://github.com/anomalyco/blood) (`v0.0.28`) compiles the CLI to a single native binary. Release builds are about 1.9 MB on macOS arm64 and 2.1 MB on Linux x86_64. Package recipes and downloaded tools are separate.

## Why marrow

- **Directory activation** — The hook calls `marrow env --synced-only`. The snapshot must match the project root, manifest, lockfile and host target. By default, leaving or entering an unsynced project restores the previous `PATH` and managed variables.
- **Direct commands** — Run package binaries and project scripts by name. Use `marrow run` for scripts that share a name with a shell builtin. You can also expose `node_modules/.bin` and Deno bin directories.
- **Cached downloads** — Marrow checks prebuilt artifacts against locked SHA-256 digests before extraction. Recipes can specify mirrors. Source builds require explicit opt-in.
- **Local activation** — Marrow parses the manifest and reads a saved shell snapshot without downloading or installing tools.
- **Scope** — Projects, user profiles and machine configuration are available on macOS and Linux. A [user profile](docs/manifest-spec.md#4-marrowprofiletoml-tier-2--user-profile) manages packages, environment variables, shell setup and dotfiles, with per-machine overrides and rollback. A [machine manifest](docs/manifest-spec.md#5-marrowmachinetoml-tier-3--machine-configuration) manages packages, services and system settings, also with rollback. Package coverage varies by target. Windows support is planned.

## Install

On Linux (x86_64 or arm64) or Apple silicon macOS, pipe the installer into `sh`.

```sh
curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh | sh
```

To pin a release, end the command with `sh -s -- 0.1.0`. The installer always checks SHA-256. It also verifies build provenance when [`gh`](https://cli.github.com) is installed and logged in, and otherwise says that it skipped that check. Put `~/.local/bin` on your `PATH` and add the printed hook line to your shell configuration.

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
./target/marrow lock
./target/marrow sync
./target/marrow run check
./target/marrow run lint
./target/marrow run test
./target/marrow run build
```

### Use in a project

```sh
# Start in an empty directory with marrow on PATH.
marrow init --template pnpm

# Review the starter versions. The first lock needs network access.
marrow lock
marrow sync

# Activate in Bash. The hook also runs at the next prompt after a directory change.
eval "$(marrow hook bash)"
jq --version
```

The templates pin versions matching the bundled recipes, declare the tools their scripts call (including `pnpm` in the pnpm template), and each include a `check` script that runs in an empty project right after `marrow sync`. For an existing DevEnv project, see [migration](docs/migration-from-devenv.md) before creating a manifest.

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

## Use with a coding agent

[`skills/marrow`](skills/marrow/SKILL.md) is an [Agent Skill](https://agentskills.io) that teaches an agent to install Marrow, set up a project, migrate one from DevEnv and recover when something fails. Copy the directory to where your agent reads skills, for example `.claude/skills/` in a project. It relies on `marrow help --json` and `marrow doctor --json`, so it stays short. [`evals/`](evals/README.md) measures whether agents succeed with it.

## CLI overview

| Command | Description |
| --- | --- |
| `marrow help [command\|manifest] [--json]` | Show help for Marrow, one command or the `marrow.toml` tables. `--json` prints the same as data. |
| `marrow init [--template rust\|deno\|pnpm\|minimal] [--force]` | Create `marrow.toml` (default `minimal`). Use `--force` to overwrite it. |
| `marrow lock [--offline] [--target <triple>]` | Resolve versions and digests into `marrow.lock` for one target. Standalone tools require the native host. Verifies build provenance for recipes that pin a signer. |
| `marrow sync [--offline\|--from-source] [--target <triple>]` | Prepare packages and the project environment. Offline mode requires local artifacts or installations. |
| `marrow deps [npm [--offline]\|pnpm\|deno\|cargo [--offline]\|go [--offline]]` | Install frozen dependencies with scripts disabled or fetch locked Cargo or [Go dependencies](docs/manifest-spec.md#go-modules). |
| `marrow env [--shell sh\|zsh\|bash\|fish\|nu\|json] [--synced-only]` | Print activation or deactivation code, or use `--json` for state. |
| `marrow hook <zsh\|bash\|fish\|nu>` | Print the shell’s directory hook. |
| `marrow exec -- <cmd...>` | Run a command in the project environment from the current directory. |
| `marrow run <script> [args...]` | Run a declared script from the project root. |
| `marrow setup [--check \| --force] [name...]` | Run due `[setup]` steps to prepare a fresh checkout. |
| `marrow up [name...]` | Start all [project processes](docs/manifest-spec.md#processesname) or the named processes and their dependencies in the foreground. |
| `marrow which <tool>` | Search project bin directories, then the system paths allowed by the isolation mode. |
| `marrow status [--json]` | Show project, lock and environment state, and the command to run next. |
| `marrow pkg <list\|info <name>\|search <query>> [--json]` | Inspect local package recipes. |
| `marrow cache <status\|path\|verify\|gc> [--json]` | Inspect the cache, verify blobs or remove temporary entries, incomplete environments and corrupt blobs. |
| `marrow profile <plan\|sync\|switch\|rollback>` | Plan packages with `plan [path] [--target <triple>]`, prepare them with `sync [path] [--offline]`, activate packages, environment and dotfiles with `switch [path]`, which then runs any `[activation]` steps, or restore the previous generation with `rollback`. |
| `marrow machine <plan\|sync\|switch\|rollback>` | Preview pinned tools, services and system settings with `plan [path] [--target <triple>]`, prepare packages with `sync [path] [--offline]`, apply everything with `switch [path] [--dry-run]` or return to the previous generation with `rollback`. |
| `marrow hooks <install [--force]\|uninstall>` | Install one shim per `[hooks]` entry where Git reads hooks, leaving any hook Marrow did not write alone unless `--force` saves it, or remove the shims and restore what was saved. |
| `marrow migrate devenv [path] [--write] [--target <triple>] [--json] [--check]` | Print a starter manifest or overwrite `./marrow.toml` with `--write`, then report every DevEnv construct and what happened to it. `--json` prints the report as data; `--check` exits 1 when anything was not translated. |
| `marrow bench [--iterations N] [--json]` | Time manifest parsing, key computation and snapshot lookup in a project. |
| `marrow doctor [--json]` | Report the target, host tools, project setup and cache integrity, with a fix for each unfinished or failed check. |

`marrow <command> --help` shows the same help as `marrow help <command>`. Use `marrow --help` (`-h`) for the command list and `marrow --version` (`-V`) for the version. Short options include `-t` for `--template`, `-f` for `--force`, `-s` for `--shell`, `-w` for `--write` and `-n` for `--iterations`.

## Package catalog

The [catalog](packages/index.toml) contains 104 packages, including compilers, runtimes, package managers, search tools, formatters, linters and CI utilities. Each recipe lists the available targets and release artifacts.

## Docs & identity

- [Architecture](docs/architecture.md)
- [Manifest & Catalog Spec](docs/manifest-spec.md)
- [Performance & Prior Art](docs/performance-and-prior-art.md)
- [Migration from DevEnv](docs/migration-from-devenv.md)
- [Brand Identity Sheet](docs/branding/identity.html) (`assets/icon.svg`, `assets/mark*.svg`, `assets/lockup*.svg`)
- Example drop-in configs: [`examples/rust-project`](examples/rust-project/marrow.toml), [`examples/deno-project`](examples/deno-project/marrow.toml), [`examples/pnpm-project`](examples/pnpm-project/marrow.toml), [`examples/npm-project`](examples/npm-project/marrow.toml)

## License

[Apache-2.0](LICENSE)
