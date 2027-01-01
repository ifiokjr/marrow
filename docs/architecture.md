# Marrow Architecture

Marrow is a single-binary, declarative environment, package, and configuration manager written in [Blood](https://blood-lang.org) (`v0.0.28`), part of the **Bloodline** toolchain ecosystem. It replaces slow, expression-evaluated developer shells and host configurators with flat TOML manifests, content-addressed prebuilt artifacts, and pre-materialized zero-prefix environment views.

---

## 1. Product Vision & Blood Foundation

Modern developer toolchains split a single concern—making the right binaries, environment variables, scripts, and configs active in the right scope—across half a dozen overlapping tools: Nix + DevEnv for project shells, Home Manager for dotfiles, nix-darwin / NixOS for host state, Mise/asdf for version shims, and custom Makefiles or `package.json` scripts for tasks.

Marrow collapses that stack onto one coherent primitive: **a deterministic, content-addressed environment view computed from flat TOML and materialized as direct OS symlinks.**

### Why Blood (`v0.0.28`)

Marrow is implemented in Blood (`v0.0.28`) rather than an interpreted language or a GC-managed runtime:

- **Native single binary, zero GC pauses**: Blood compiles ahead-of-time to native machine code with zero-reference-counted 24-byte owned buffers (`Vec<T>`, `str` with inline small-string storage) and linear ownership (`move`/`mut`/borrow). Shell hook execution (`marrow hook`) starts, reads pre-rendered snapshot state, and exits in single-digit milliseconds without warming a VM or waking a background daemon.
- **Explicit capability services**: Side effects are typed in function signatures via Blood's effect/service system (`needs { std.sys.Fs, std.sys.Env, std.sys.Clock, std.sys.Process, ... }`). Pure resolution, lockfile hashing, and manifest parsing declare no host capabilities and cannot accidentally touch disk or network.
- **Deterministic in-memory testing**: Because filesystem, clock, and host services are injected via `provide { ... }`, the core resolver, store layout planner, symlink materializer, and shell hook diff engine run deterministically against `std.sys.MemFs` and `std.sys.Clock.Fixed` without spawning subprocesses or polluting `$HOME`.
- **Bloodline ecosystem alignment**: Marrow serves as the reproducible environment and tool layer for Bloodline projects—pairing naturally with Blood's store-backed compilation model (`blood build`, `blood test`, `blood pkg`) while remaining language-agnostic for Rust, Deno, Node/pnpm, Python, and Go repositories.

---

## 2. Isolated Environment View (Zero-Prefix Workflow)

Most environment managers force a bad trade-off:
1. **Slow subshells / `print-dev-env` dumps** (Nix/DevEnv): re-evaluate expressions or spawn subshells on every `cd`.
2. **Runtime shim binaries** (asdf / older Mise): intercept every command invocation with a dispatcher process, adding tens of milliseconds to every tool call.
3. **Prefixed task runners** (`npm run lint:format`, `deno task dev`, `just test`, `devenv tasks run`): break muscle memory and leak runner syntax across polyglot repos.

Marrow uses a **pre-materialized Isolated Environment View** that eliminates both runtime shims and task-runner prefixes.

```mermaid
flowchart LR
    CD["cd /repo"] --> HOOK["marrow hook (zsh/bash/fish/nu/direnv)"]
    HOOK --> KEY["env-key = hash(marrow.toml + marrow.lock + target)"]
    KEY --> VIEW["~/.cache/marrow/envs/<env-key>/"]
    VIEW --> BIN["bin/ (OS symlinks -> store binaries)"]
    VIEW --> SCRIPTS["bin/<script> (materialized script wrappers)"]
    VIEW --> ECO["Ecosystem bins (node_modules/.bin, deno, pnpm, cargo)"]
    VIEW --> SNAP["env.snapshot (pre-rendered PATH & env diff)"]
    SNAP --> SHELL["Shell applies diff + records restore state"]
```

### How Activation Works

1. **Shell hook trigger**: Entering a directory invokes a lightweight shell hook installed for `zsh`, `bash`, `fish`, `nu`, or via `direnv` (`eval "$(marrow hook zsh)"`). Automatic directory hooks always pass `--synced-only` to `marrow env`.
2. **Constant-time environment keying**: Marrow locates the nearest `marrow.toml` (and optional `marrow.lock`), hashes their exact bytes together with the absolute project root and host target triple (`darwin-arm64`, `linux-x86_64`, `linux-arm64`, `windows-x86_64`), and produces `env-key`.
3. **Pre-materialized view lookup**:
   - **Synced hit (warm path)**: `~/.cache/marrow/envs/<env-key>/ready` matches the exact `env-key` and absolute project root, and the pre-rendered shell snapshot (`env.<shell>`) is valid. Marrow emits the pre-rendered shell delta for `PATH`, `[env]` exports, and previous-state restoration markers—zero TOML evaluation, zero network calls, zero filesystem traversal.
   - **Unsynced / changed / malformed miss**: Automatic hooks (`marrow env --synced-only`) never parse or trust a cold manifest on `cd`. If another environment was previously active, Marrow emits the deactivation script to restore prior state; otherwise it emits a no-op. Run `marrow sync` explicitly to fetch artifacts, verify SHA-256 digests (for downloaded/cached prebuilt blobs), extract binaries into `~/.cache/marrow/store/`, and atomically build `~/.cache/marrow/envs/<env-key>/`. Manual `marrow env` (without `--synced-only`) retains direct cold rendering when explicitly invoked.
4. **Zero-prefix executables in `<env-key>/bin`**:
   - **Package binaries**: Direct OS symlinks pointing straight into `~/.cache/marrow/store/<pkg>-<ver>-<target>-<hash>/...`. When the shell executes `rg` or `jq`, the kernel resolves the symlink directly—Marrow is not in the execution path at all (`~0ms` runtime overhead).
   - **Materialized `[scripts]`**: Every entry in `[scripts]` is materialized as an executable file inside `<env-key>/bin/` (for example, `<env-key>/bin/lint:format`, `<env-key>/bin/dev`, `<env-key>/bin/test`). Because `<env-key>/bin` is at the front of `PATH`, developers run `lint:format`, `dev`, or `test` directly with **no `marrow run` prefix**. Scripts can target `sh`, `bash`, `nu`, or `deno` explicitly.
   - **Ecosystem binary exposure**: When enabled under `[ecosystems.<name>]` (`expose_bins = true`), Marrow prepends or links project-local ecosystem paths (`node_modules/.bin`, Deno bin dir, pnpm store bins, Cargo `bin` dirs) in a deterministic order.
5. **Isolation modes & clean restoration**:
   - `mode = "overlay"` (default): Prepends `<env-key>/bin` and enabled ecosystem bin paths to the user's `PATH`, layering project tools cleanly over user/system tools.
   - `mode = "strict"`: Replaces `PATH` with only `<env-key>/bin`, enabled ecosystem bins, and minimal OS POSIX utilities (`/usr/bin:/bin`), catching undeclared host dependencies immediately.
   - `restore = true`: Marrow snapshots the previous values of every mutated variable (including `PATH` and `[env]` keys) into an internal shell state variable. Leaving the project directory cleanly restores the prior shell state without leaking stale variables or tools.

### Git Hooks Integration

Entries under `[hooks]` (`"pre-commit"`, `"pre-push"`, etc.) bind Git hooks directly to project scripts or commands. `marrow sync` installs thin hook shims under `.git/hooks/` (or respects `core.hooksPath`) that execute inside the repository's materialized `<env-key>/bin` view, ensuring hooks run the exact pinned formatter/linter versions even when triggered from GUI Git clients or editors outside an interactive shell.

---

## 3. Unified 3-Tier Scope

Marrow scales the same manifest format, content-addressed store, and atomic view switching from a single repository up to an entire workstation:

```mermaid
flowchart TD
    M["Tier 3: Machine (marrow.machine.toml)\nReplaces nix-darwin & NixOS\nSystem packages, daemons, sysctl/defaults, atomic generations"]
    U["Tier 2: User Profile (marrow.profile.toml)\nReplaces Home Manager\nGlobal CLI tools, shell init, dotfiles, editor/git config"]
    P["Tier 1: Project (marrow.toml)\nReplaces DevEnv / direnv / mise\nRepo-pinned packages, ecosystems, env, scripts, git hooks"]

    M --> U
    U --> P
```

| Tier | Manifest | Replaces | Activation Scope | Switch Semantics |
| --- | --- | --- | --- | --- |
| **1. Project** | `marrow.toml` + `marrow.lock` | DevEnv, Mise, direnv, Nix devShells | Directory tree (via shell hook) | Instant `env-key` swap + `restore` on `cd` out |
| **2. User Profile** | `marrow.profile.toml` + `marrow.profile.lock` | Home Manager, Homebrew Bundle | User login session (`~/.local/state/marrow/profile/current`) | Atomic symlink flip across numbered generations + instant rollback |
| **3. Machine** | `marrow.machine.toml` + `marrow.machine.lock` | nix-darwin, NixOS | Host system (`/var/lib/marrow/system/current`) | Atomic generation switch (services, launchd/systemd units, system defaults) + rollback |

Each higher tier composes downward cleanly:
- **Project** views override **User Profile** tools when `isolation.mode = "overlay"`, or hide them entirely when `isolation.mode = "strict"`.
- **User Profile** and **Machine** tiers share the exact same package catalog, content-addressed blob cache, and SHA-256 verification pipeline—no second DSL, no separate daemon, and no Nix expression evaluation.

---

## 4. Artifact Sourcing & Trust Hierarchy

Marrow prioritizes fast, SHA-256-verified prebuilt binaries over local compilation, with three sourcing paths (see [manifest-spec.md](manifest-spec.md#2-marrowlock-deterministic-lockfile) for the exact digest-resolution and offline rules):

1. **Tier 1 — Upstream GitHub Releases (Default & Preferred)**
   - Fetched over HTTPS (`curl --proto =https --proto-redir =https`). `GITHUB_TOKEN` is sent only to `github.com` / `api.github.com` on port 443.
   - During `sync`, prebuilt artifacts missing from `store/` must match the 64-hex SHA-256 digest in `marrow.lock` before extraction. Warm real `store/` directories are reused without reading or rehashing cached blobs.
   - **Provenance in CI**. The [Verify Rust releases workflow](../.github/workflows/verify-rust-releases.yml) runs manually and on pull requests changing either covered recipe, the package index, the verifier, or the verification workflow. Each archive must match its SHA-256 and a verified GitHub SLSA v1 subject with the same filename and digest. Missing attestations fail the check.
     - For [fd](../packages/fd.toml), CI checks all five archives against the recipe pins and requires `sharkdp/fd` (repository ID `90793418`), `CICD.yml`, and the recipe's release tag as the source ref.
     - For [cargo-run-bin](../packages/cargo-run-bin.toml) 1.7.5, Marrow distributes `cargo-bin` at the archive root on macOS and Linux for both Arm64 and x86-64. The [verifier](../scripts/verify-rust-releases.sh) independently pins the target filenames and digests, checks the index and recipe, and compares each `.sha256` sidecar with the expected digest and filename. The tag `cargo-run-bin-v1.7.5` locates the downloads. The [build workflow](../.github/workflows/prebuilt-cargo-run-bin.yml) signs before publication in `ifiokjr/marrow` (repository ID `1519113648`). CI requires GitHub-hosted runners and pins both signer and source to the same commit on `refs/heads/main` for each target.
       - `darwin-arm64` and `linux-x86_64` require `28cbed83d826ad9f85559253613e5d96304d9d25`.
       - `darwin-x86_64` and `linux-arm64` require `1a13e5c2c668876368e37ee96e25be6932ee5215`.
   - **Runtime boundary**. These checks cover the reviewed catalog releases only. Version overrides do not inherit their pins. `marrow pkg info` displays `attestation` as metadata. With a matching lock, `sync` uses the lock digest and does not verify provenance or sidecars.
   - Run `./scripts/verify-rust-releases.sh` from the repository root with Bash, curl, cmp, sha256sum, timeout, yq v4, jq, and gh. It fetches public assets and bundles without credentials or executing the archives. To cover another tool, review its upstream identity and asset names, add a policy to the verifier, and include the recipe in the workflow paths.
   - **Rust toolchains** use [generated offline pins](../pkg/registry/rust_dist_pins.blood). Run `./scripts/verify-rust-dist.sh --check` with Bash, curl, GNU coreutils, GnuPG (gpg and gpgv), yq v4 and jq. It verifies the pinned release key, detached signatures and exact dated manifest digests before parsing. No component archives are downloaded. Use `--write` to regenerate, then review the diff. Independently review any key or manifest digest change in the [verifier](../scripts/verify-rust-dist.sh).
   - **Trusted inputs**: Review `marrow.toml`, package recipes (`packages/<name>.toml`), committed `marrow.lock`, and upstream HTTPS endpoints (especially when locking without an existing pin or falling back to download-and-hash).
2. **Tier 2 — Ecosystem-Maintained & Mirrored GitHub Releases**
   - Configured via `[registries]` (`default` + `mirrors`) and per-package `mirrors`.
   - During `sync`, mirrors must still match the SHA-256 digest in `marrow.lock` before extraction. During `lock`, mirrors are tried if upstream download fails during the download-and-hash fallback.
3. **Tier 3 — Explicit Opt-In `--from-source` Secondary Path**
   - Packages may declare a `[source_build]` recipe with a `kind` and a `cmd`. Commands without `{version}` or `{tag}` accept only the recipe version. For `cargo-run-bin`, the opt-in command is `cargo install --locked --version =1.7.5 cargo-run-bin`.
   - Source builds require `marrow sync --from-source` or per-package `from_source = true` in `marrow.toml`. `marrow sync --offline` rejects the flag. With per-package opt-in, it reuses a valid local installation or fails without building.
   - Source-build lock entries record a synthetic `sha256` and `attestation = "none"`; `sync` verifies the lock command still matches the recipe before running `sh -c <cmd>`, and outputs are not content-hashed afterward.

---

## 5. Cache & Store Layout

All downloaded artifacts, unpacked store trees, and materialized environment views live under `$MARROW_CACHE_DIR` (defaulting to `~/.cache/marrow` on Linux/macOS and `%LOCALAPPDATA%\marrow\cache` on Windows):

```text
~/.cache/marrow/
├── blobs/
│   └── sha256/
│       └── <64-hex-sha256>                 # Immutable raw downloaded archive/binary
├── store/
│   └── <pkg>-<ver>-<target>-<short-hash>/  # Read-only extracted package tree
│       ├── rg                              # Direct binary (strip_components applied)
│       └── ...                             # Companion files (manpages, completions, dist/)
├── envs/
│   └── <env-key>/                          # Pre-materialized environment view
│       ├── bin/
│       │   ├── rg -> ../../../store/.../rg # Direct OS symlinks (0ms exec overhead)
│       │   ├── jq -> ../../../store/.../jq
│       │   └── lint:format                 # Materialized executable script wrapper
│       ├── env.zsh                         # Pre-rendered shell activation script
│       ├── env.bash
│       ├── env.fish
│       ├── env.nu
│       └── meta.json                       # Manifest digest, target, creation timestamp
├── registries/
│   └── <registry-id>/                      # Cached package registry index & TOML files
└── state/
    ├── gc-roots/                           # Active project/profile pointers for safe GC
    └── profiles/                           # Atomic generation symlinks (Tier 2)
```

### Key Properties of the Store

- **Content-addressed downloads (`blobs/sha256/`)**: Multiple projects pinning the same package version share a single cached archive and store entry via hardlinks/symlinks.
- **Atomic writes**: Downloads write to a temporary file via `curl`, then Marrow reads the file, verifies its SHA-256 digest against the expected value, and `rename()`s it atomically into `blobs/sha256/<digest>` (removing the temp file on mismatch). Store extraction and `<env-key>` view materialization likewise build in a sibling staging directory and swap atomically so concurrent shells never observe a half-populated `bin/`.
- **Garbage collection**: `marrow gc` walks `state/gc-roots/` to preserve active projects and profile generations while reclaiming unreferenced `envs/`, `store/` trees, and `blobs/`.

---

## 6. Platform Roadmap

Marrow targets deterministic cross-platform parity in two focused milestones:

| Milestone | Targets | Scope |
| --- | --- | --- |
| **Milestone 1 (Primary)** | `linux-x86_64`, `linux-arm64`, `darwin-arm64` | Full CLI (`init`, `lock`, `sync`, `hook`, `run`, `doctor`, `gc`), POSIX symlink views, `zsh`/`bash`/`fish`/`nu`/`direnv` hooks, GitHub release + SHA-256 verification (provenance verification planned), starter 24-package catalog, project + user profile tiers. |
| **Milestone 2 (Windows & Machine Tier)** | `windows-x86_64`, `windows-arm64`, plus Linux/macOS machine tier | PowerShell (`pwsh`) & Nushell hooks, `.exe`/`.cmd` shimless hardlink/symlink views (with Developer Mode / junction fallback), `.zip` extraction parity, `marrow.machine.toml` atomic system generations (`systemd` / `launchd`). |

Catalog manifests already track `windows-x86_64` assets and SHA-256 digests wherever upstream releases publish them so Milestone 2 requires no catalog redesign.
