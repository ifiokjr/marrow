---
name: marrow
description: Install Marrow and use it to give a project pinned command line tools, scripts, Git hooks and processes. Use when a project has a marrow.toml or marrow.lock, when asked to set up, lock, sync or fix a Marrow environment, to pin tools for a project without Nix, or to move a project off devenv.
---

# Marrow

Marrow reads `marrow.toml`, pins every tool in `marrow.lock`, installs them in a shared store and puts them on `PATH` inside the project. Nothing is installed globally.

Use it for command line tools at exact versions, project scripts, environment variables, Git hooks and development processes, on macOS and Linux. It has no ready-made services such as `services.postgres`, no containers and no Nix modules.

The CLI describes itself. Ask it instead of guessing. Releases up to 0.1.1 do not have `marrow help --json`: use `marrow --help` there, or build from source.

- `marrow help --json`: every command, flag, exit code and `marrow.toml` table. `marrow help manifest` is the short list of tables.
- `marrow doctor --json`: what is unfinished or broken here. Each check has a `fix`, the command to run. `next` is the first one to run.
- `marrow pkg search <word>`, `marrow pkg info <name>`, and `--source <name>`: what the catalog or a named `[registries]` source has, and at which version.

## The loop

Every change follows the same steps:

```sh
marrow lock           # after any edit to marrow.toml
marrow sync           # installs what marrow.lock pins
marrow status --json  # want "lock_state":"current","env_ready":true,"next":""
```

The lock covers the whole manifest. Editing even a script makes it stale, and a stale project does not activate. Commit `marrow.toml` and `marrow.lock` together. One lock covers one system, such as `darwin-arm64`: mention that when a team uses several.

Run tools with `marrow exec -- <tool>` and scripts with `marrow run <script>`. Your shell has no hook loaded, so a bare `jq` may be the machine's own copy. To prove which one the project uses, run `marrow which jq` or `marrow exec -- jq --version`.

## Start a project

Run `marrow init`, or write `marrow.toml` yourself:

```toml
[project]
name = "my-app"

[packages]            # from the catalog, exact versions
jq = "1.8.2"
ripgrep = "16.0.0"    # the package is ripgrep, the command is rg
shellcheck = "0.12.0"
# Per-package binary aliases and source/repo overrides:
# rg_alt = { version = "16.0.0", aliases = ["rga"] }
# fork = { version = "1.0.0", source = "team", repo = "org/fork" }

[registries]
# Optional named sources for `marrow pkg --source <name>` and `source = "<name>"`:
# sources = { team = { path = "../team-packages" } }

[tools.npm]           # commands published to npm
cowsay = "1.6.0"

[tools.python]        # commands published to PyPI
httpie = "3.2.4"

[env]
APP_ENV = "development"
DATA_DIR = "{root}/data"   # {root} and {package:<name>} expand, $VARS do not

[scripts]
hello = "echo hello"

[setup.env]           # optional checkout prep steps: `marrow setup [--check|--force]`
run = "test -f .env || cp .env.example .env"

[hooks]
"pre-commit" = ["hello", { run = 'shellcheck "$@"', files = "*.sh" }]

[processes.web]
cmd = "echo serving"
```

- Look in the catalog first. Use `[tools.npm]`, `[tools.python]` or `[tools.go]` only for a tool that the catalog lacks. Marrow brings its own Node and Python for these, so do not add them or run `npm install` or `pip install`.
- Prefer the version the catalog pins. Another version needs the GitHub API to resolve and can fail.
- The first lock with an npm or Python tool can take two minutes. Let it finish. Python tools cannot be locked behind an HTTP proxy, which includes some agent sandboxes: a "dns error" means that `marrow lock` needs direct network access.
- A hook check with `files` gets the matching staged names as `"$@"`. Write `"$@"` in the command, or it runs without them. `files` works for `pre-commit` only.
- After adding `[hooks]`, run `marrow hooks install` once per clone. It works from linked worktrees and stops if another tool's hook is in the way.
- `marrow up` starts every `[processes.<name>]` entry in the foreground. Nothing starts when someone enters the directory.
- `[tools.go]` takes a quoted GitHub import path and a tag, such as `"github.com/google/yamlfmt/cmd/yamlfmt" = "v0.21.0"`. The project must publish release archives for your system.

## Add a package the catalog lacks

If the tool has prebuilt release archives on GitHub, write a recipe in the project as `packages/<name>.toml`, then pin it under `[packages]` like any other:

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

`marrow lock` downloads the archive and pins its SHA-256. This makes the project trust whoever built it, so tell the user where it comes from. With a server packaged this way, a `[processes.<name>]` entry can run it.

## Migrate from devenv

`marrow migrate devenv` prints a manifest. `marrow migrate devenv --write` writes it to `marrow.toml`, replacing one that exists. Exit code 1 means incomplete, not failed: the manifest is there and stderr lists the packages it could not translate.

It drops services and Git hooks without a message, even with exit code 0. Read `devenv.nix` from top to bottom and account for every line:

- `services.*`: no equivalent. Report it, and offer a recipe with a `[processes.<name>]` entry if the user wants one.
- `git-hooks.hooks.*`: write `[hooks]` by hand and put the tool in `[packages]`.
- `enterShell`: no equivalent. Nothing runs on entry. Move what it does into a script, or report it.
- `languages.*`: add the tool itself, such as `pnpm` or `deno`, to `[packages]`.

Then run the loop, try each script, and tell the user everything that did not carry over.

## When something fails

Run `marrow doctor --json` and then the `fix` it names. Errors name the next command too.

- Tools missing after a pull or an edit: the lock is stale. Run `marrow lock`, then `marrow sync`.
- "ignored by Marrow": that table does nothing. Remove it. Do not leave it as if it worked.
- Unknown package: search the catalog, then npm, PyPI or Go releases, then consider a recipe.

Marrow cannot run a command on entering a directory, start a container or work on Windows. When the request needs one of these, say so plainly. Do not invent a table, a key or a package name to make it look done.

## Install on a machine

Check first: `marrow --version`.

**Installer.** It installs under `~/.local/share/marrow/<version>`, links `~/.local/bin/marrow` and verifies the SHA-256. If `gh` is logged in, it also checks where the archive was built.

```sh
curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh | sh     # to pin a version: | sh -s -- 0.1.0
```

**From source.** This needs Blood 0.0.28. For another system, take the archive name and SHA-256 from `packages/blood.toml`.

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

**Shell hook.** Add one line to the user's shell startup file, after asking. It activates a synced project on `cd`. There is a hook for `zsh`, `bash`, `fish` and `nu`.

```sh
eval "$(marrow hook zsh)"     # in ~/.zshrc; for bash: eval "$(marrow hook bash)" in ~/.bashrc
```
