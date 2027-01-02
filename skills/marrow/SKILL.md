---
name: marrow
description: Install Marrow and use it to manage pinned project environments (marrow.toml), user profiles (marrow.profile.toml), and machine configs (marrow.machine.toml). Use when a project has a marrow.toml or marrow.lock, when asked to set up, lock, sync or fix a Marrow environment, to pin tools without Nix, or to move a project off devenv.
---

# Marrow

Marrow reads `marrow.toml`, pins every tool in `marrow.lock`, verifies digests (and build provenance for recipes with `[provenance]`), installs into a shared store and puts them on `PATH` inside the project. Nothing is installed globally unless you opt into Tier 2 (`marrow profile`) or Tier 3 (`marrow machine`).

Use it for exact-version CLI tools, Rust/Go/JS/Flutter toolchains, project scripts, environment variables, setup steps, Git hooks, development processes, user profiles and machine configs on macOS and Linux. Project manifests have no ready-made services such as `services.postgres`, no containers and no Nix modules.

The CLI describes itself. Ask it instead of guessing. Releases up to 0.1.1 do not have `marrow help --json`: use `marrow --help` there, or build from source.

- `marrow help --json`: every command, flag, exit code and `marrow.toml` table. `marrow help manifest` is the short list of tables.
- `marrow doctor --json`: what is unfinished or broken here (including `[host]` requirements). Each check has a `fix`, and `next` is the first one to run.
- `marrow pkg search <word>`, `marrow pkg info <name>`, and `--source <name>`: what the catalog or a named `[registries]` source has, and at which version.

## The loop

Every change follows the same steps:

```sh
marrow lock           # after any edit to marrow.toml (verifies [provenance] attestations)
marrow sync           # installs what marrow.lock pins and verifies [host] requirements
marrow status --json  # want "lock_state":"current","env_ready":true,"next":""
```

The lock covers the whole manifest. Editing even a script makes it stale, and a stale project does not activate. Commit `marrow.toml` and `marrow.lock` together. One lock covers one system, such as `darwin-arm64`: mention that when a team uses several.

- **Attestations**: `marrow lock` verifies GitHub build provenance for recipes with `[provenance]` via a pinned `gh` and records `attestation_*` in `marrow.lock`. Pass `--dangerously-skip-attestation-verification` to record `skipped` (never carried forward). Set `[project] require_attestations = true` to fail lock unless every `[packages]` entry has a verified record.
- **Groups**: activate `[groups.<name>]` with repeatable `--group <name>` or `MARROW_GROUPS=a,b` on `lock`, `sync`, `env`, `exec`, `run`, `which`, `status`, and `up`.

Run tools with `marrow exec -- <tool>` and scripts with `marrow run <script>`. Your shell has no hook loaded, so a bare `jq` may be the machine's own copy. To prove which one the project uses, run `marrow which jq` or `marrow exec -- jq --version`.

## Start a project

Run `marrow init`, or write `marrow.toml` yourself:

```toml
[project]
name = "my-app"
# require_attestations = true

[registries]
# Optional named sources for `marrow pkg --source <name>` and `source = "<name>"`:
# team = "../team-packages"                # or "github:org/repo@v1.0.0" or "https://..."

[packages]            # from the catalog, exact versions
jq = "1.8.2"
ripgrep = "16.0.0"    # the package is ripgrep, the command is rg
shellcheck = "0.12.0"
# Per-package binary aliases, source/repo overrides, or FVM-pinned Flutter:
# ripgrep = { version = "16.0.0", aliases = { rga = "rg" } }
# fork = { version = "1.0.0", source = "team", repo = "org/fork" }
# flutter = "fvm"     # reads exact version from .fvmrc or .fvm/fvm_config.json

[groups.docs]         # optional tool group: `--group docs` or `MARROW_GROUPS=docs`
mdbook = "0.4.43"

[host]                # required system tools checked by `marrow sync` and `marrow doctor`
requires = ["pkg-config"]
[host.hints]
pkg-config = "brew install pkg-config"

[tools.npm]           # commands published to npm
cowsay = "1.6.0"

[tools.python]        # commands published to PyPI
httpie = "3.2.4"

[ecosystems.rust]     # pinned Rust toolchain from rust-toolchain.toml
enabled = false       # set true + toolchain = "rust-toolchain.toml"

[env]
APP_ENV = "development"
DATA_DIR = "{root}/data"   # {root} and {package:<name>} expand, $VARS do not

[scripts]
hello = "echo hello"

[setup.env]           # optional checkout prep steps: `marrow setup [--check|--force]`
run = "test -f .env || cp .env.example .env"

[hooks]
"pre-commit" = ["hello", { run = 'shellcheck "$@"', files = "*.sh" }]

[processes."db:start"]     # colon names + readiness probes for `marrow up`
cmd = "echo db ready && sleep 60"
ready_cmd = "true"
ready_interval_ms = 200
ready_timeout_ms = 30000

[processes."server:up"]
cmd = "echo serving"
depends_on = ["db:start"]
```

- Look in the catalog first. During online `marrow lock` or `marrow pkg info`, missing default-catalog recipes fall back to GitHub (`MARROW_CATALOG_REF` overrides the default `v<marrow-version>` ref) and cache locally. Use `[tools.npm]`, `[tools.python]` or `[tools.go]` only for tools the catalog lacks; Marrow brings its own Node/Python for them.
- Prefer the version the catalog pins. Another version needs the GitHub API to resolve and can fail.
- For Flutter/Dart in CI, set `MARROW_USE_CI_SDK=1` with `FLUTTER_ROOT` or `DART_SDK` to reuse an exact-version preinstalled SDK (fails closed on version mismatch).
- **Rust toolchains**: set `[ecosystems.rust]` `enabled = true`, `toolchain = "rust-toolchain.toml"`. Supports 16 pinned channels (stable `1.88.0`, `1.90.0`, `1.95.0`, `1.96.0`, `1.98.0`, `1.98.1`, `1.99.1`; dated nightlies `nightly-2023-04-25` through `nightly-2026-10-21`), `default` or `minimal` profiles, plus optional `components` and cross-compilation `targets`.
- The first lock with an npm or Python tool can take two minutes. Let it finish. Python tools cannot be locked behind an HTTP proxy: a "dns error" means `marrow lock` needs direct network access.
- A hook check with `files` gets the matching staged names as `"$@"`. Write `"$@"` in the command, or it runs without them. `files` works for `pre-commit` only. After adding `[hooks]`, run `marrow hooks install` once per clone.
- `marrow up` starts `[processes.<name>]` in the foreground (supports colon names, `depends_on`, and `ready_cmd` / `ready_interval_ms` / `ready_timeout_ms`). Nothing starts when someone enters the directory.
- `[tools.go]` takes a quoted GitHub import path and a `v`-prefixed tag, e.g. `"github.com/google/yamlfmt/cmd/yamlfmt" = "v0.21.0"`.

## Add a package the catalog lacks

If the tool has prebuilt release archives on GitHub, write a recipe in the project as `packages/<name>.toml`, then pin it under `[packages]`:

```toml
name = "just"
version = "1.43.0"
tag = "1.43.0"
repo = "casey/just"
source_kind = "github-release"
bins = ["just"]           # paths inside the archive, without bin/
strip_components = 0      # 1 when the archive has a top-level directory

[assets]
darwin-arm64 = "just-{version}-aarch64-apple-darwin.tar.gz"
linux-x86_64 = "just-{version}-x86_64-unknown-linux-musl.tar.gz"
```

Schema-2 recipes (`schema_version = 2`) replace `[assets]`/`[sha256]` with per-target `[target.<triple>]` tables, support explicit `bins = ["name=rel/path"]` and `[wrap]` env-setting sh launchers, and work across projects, profiles, and machines.

`marrow lock` downloads the archive and pins its SHA-256. Tell the user where it comes from. With a server packaged this way, a `[processes.<name>]` entry can run it.

## User profiles and machines (Tier 2 & Tier 3)

- **User profile (`marrow profile <plan|sync|switch|rollback> [path]`)**: reads `~/.config/marrow/marrow.profile.toml`. Supports `[profile]`, `[registries]`, `[packages]` (exact pins, local sources, aliases, schema-2 `[wrap]` launchers), `[env]`, `[shell.init]` (sourced once at shell startup by `marrow hook`), `[files]` (managed `$HOME` symlinks with conflict protection), per-target `[target.<triple>.*]`, per-host `[host.<name>.*]`, and `[activation.<name>]` (`when = "changed"|"always"`). Generations switch and roll back atomically.
- **Machine config (`marrow machine <plan|sync|switch|rollback> [path]`)**: reads `$MARROW_MACHINE_CONFIG` or `/etc/marrow/marrow.machine.toml`. Supports `[machine]`, `[registries]`, `[packages]`, `[services.<name>]` (launchd/systemd units), `[darwin.defaults.<domain>]`, `[darwin.casks]`, and `[linux.sysctl]`. Use `marrow machine switch --dry-run` to preview host changes; `rollback` restores the previous generation, units, defaults and sysctl.

## Migrate from devenv

`marrow migrate devenv` prints a manifest and migration report; `--write` writes `marrow.toml`, `--json` emits structured JSON, `--check` exits 1 if anything did not translate. Exit code 1 without `--check` means incomplete, not failed: the manifest is still produced and stderr lists unresolved items.

Read `devenv.nix` from top to bottom and account for every line:

- `services.*`: no project equivalent. Report it, and offer a recipe with a `[processes.<name>]` entry if the user wants one.
- `git-hooks.hooks.*`: write `[hooks]` by hand and put the tool in `[packages]`.
- `enterShell`: no equivalent. Nothing runs on entry. Move what it does into a script or `[setup.*]`, or report it.
- `languages.*`: add the tool itself (e.g. `pnpm`, `deno`) to `[packages]`, or configure `[ecosystems.rust]`.

Then run the loop, try each script, and tell the user everything that did not carry over.

## When something fails

Run `marrow doctor --json` and then the `fix` it names. Errors name the next command too.

- Tools missing after a pull or an edit: the lock is stale. Run `marrow lock`, then `marrow sync`.
- Missing required host tool: install it using the `[host.hints]` command from `marrow doctor --json`.
- "ignored by Marrow": that table does nothing. Remove it. Do not leave it as if it worked.
- Unknown package: search the catalog, then npm, PyPI or Go releases, then consider a recipe.

Marrow cannot run a command on entering a directory, start a container or work on Windows. When the request needs one of these, say so plainly. Do not invent a table, a key or a package name to make it look done.

## Install on a machine

Check first: `marrow --version`.

**Installer.** Installs under `~/.local/share/marrow/<version>`, links `~/.local/bin/marrow` and verifies the SHA-256 (plus provenance if `gh` is logged in).

```sh
curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh | sh     # pin a version: | sh -s -- 0.1.0
```

**From source.** Needs Blood 0.0.28 (check `packages/blood.toml` for other targets' archive names and SHA-256):

```sh
git clone https://github.com/ifiokjr/marrow.git && cd marrow
a=blood-0.0.28-macos-arm64.tar.gz
mkdir -p .blood/bootstrap target ~/.local/bin
curl -fsSL -o .blood/bootstrap/$a https://github.com/anomalyco/blood/releases/download/v0.0.28/$a
echo "67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1  .blood/bootstrap/$a" | shasum -a 256 -c -
tar -xzf .blood/bootstrap/$a -C .blood/bootstrap
.blood/bootstrap/blood build marrow.main --release -o target/marrow
ln -s "$PWD/target/marrow" ~/.local/bin/marrow
```

Keep the clone: the binary finds its package catalog beside it.

**Shell hook.** Add one line to the user's shell startup file, after asking. It loads any profile snapshot once and activates synced projects on `cd` (`zsh`, `bash`, `fish`, `nu`):

```sh
eval "$(marrow hook zsh)"     # in ~/.zshrc; for bash: eval "$(marrow hook bash)" in ~/.bashrc
```
