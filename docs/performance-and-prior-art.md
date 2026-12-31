# Performance & Prior Art

Marrow exists because developer environment activation should feel like changing directories, not running a build system. This document compares Marrow honestly against existing tools, identifies why Nix/DevEnv shells are structurally slow, and defines the measurable performance budgets Marrow must hold.

---

## 1. Honest Comparison with Prior Art

| Tool | Language | Config Format | Artifact Model | Shell Activation Model | Runtime Exec Overhead | Scope |
| --- | --- | --- | --- | --- | --- | --- |
| **Nix** | C++ | Nix (lazy functional DSL) | Content/input-addressed `/nix/store` + binary caches | `nix develop` evaluates flake/derivation, dumps shell env | ~0 ms (direct store `PATH`) | Project, User (via HM), OS (NixOS) |
| **Lix** | C++ / Rust | Nix DSL | Compatible `/nix/store` + binary caches | Same evaluation model as Nix, cleaner daemon/CLI | ~0 ms | Project, User, OS |
| **Snix** (formerly Tvix) | Rust | Nix DSL (re-implemented evaluator) | Content-addressed / Nix-compatible store | Faster evaluator than C++ Nix, still evaluates nixpkgs graph | ~0 ms | Nix ecosystem replacement |
| **DevEnv** | Rust (CLI) + Nix | `devenv.nix` + `devenv.yaml` | Nix store via flake/module evaluation | Evaluates NixOS-style module system + `print-dev-env` | ~0 ms (after slow shell entry) | Project dev shells, processes, scripts |
| **Mise** | Rust | `mise.toml` | Prebuilt binaries / backends (aqua, ubi, cargo, asdf) | `PATH` mutation via shell hook (or optional shims) | ~0 ms with `PATH` mode; 10–30 ms with shims | Project & user runtimes/tools/tasks |
| **Pixi** | Rust | `pixi.toml` | Conda-forge binary packages (prefix environments) | Subshell / activation scripts per prefix | ~0 ms (direct prefix `PATH`) | Project & global (strongest in Python/scientific) |
| **Thorn** (Anomaly) | Blood / Rust ecosystem | Declarative Bloodline tooling | Native prebuilt & store-backed artifacts | Tightly integrated workspace/toolchain activation | ~0 ms | Bloodline ecosystem experiments |
| **Marrow** | **Blood (`v0.0.28`)** | **Flat TOML (`marrow.toml`)** | **Attested upstream GitHub releases + SHA-256 store** | **Pre-rendered snapshot + `<env-key>/bin` OS symlinks** | **~0 ms (direct OS symlinks, no shims)** | **Project → User Profile → Machine (3-tier unified)** |

### What Each Prior Tool Gets Right (and Where It Hurts)

- **Nix / Lix / Snix**: Unmatched reproducibility and deep C/system-library dependency graphs (e.g., pinning exact `glibc`, OpenSSL, and LLVM patches together). **Trade-off**: Evaluating `nixpkgs` for a typical web/Rust/CLI repo parses tens of thousands of lines of lazy functional code just to place 12 static binaries on `PATH`. Snix and Lix improve C++ Nix's internals and ergonomics, but they intentionally preserve the Nix language and `nixpkgs` evaluation model—the exact source of complexity most application repos do not need.
- **DevEnv**: Great developer UX on top of Nix (declarative `languages.*`, `scripts`, `git-hooks`, `enterShell`). **Trade-off**: Layers the NixOS module system on top of Nix evaluation. Cold activation frequently takes 10–60+ seconds; even cached `direnv` reloads pay hundreds of milliseconds to seconds checking store paths, evaluating module options, and sourcing huge `print-dev-env` scripts.
- **Mise**: Proved that flat TOML + upstream prebuilt binaries (`aqua`/`ubi` style) + direct `PATH` activation beats Nix by orders of magnitude for CLI tools and language runtimes. **Trade-off**: Tasks still require `mise run <task>` (or non-isolated aliases), multi-backend resolution can have inconsistent trust/checksum guarantees across plugins, and it does not aim to unify user dotfiles + machine-level atomic generations.
- **Pixi**: Fast Rust SAT solver (`rattler`) and solid lockfile story. **Trade-off**: Tied primarily to the Conda package ecosystem, which lags upstream releases for Rust/Go/JS developer CLIs and adds Conda prefix relocation complexity.
- **Thorn (Anomaly)**: Shares Bloodline's conviction that modern developer tooling should abandon heavy dynamic evaluation in favor of native, verifiable, low-latency binaries. Marrow builds on those lessons specifically for cross-language project environments, zero-prefix scripts, and the 3-tier Project/Profile/Machine model.

### Where Marrow Explicitly Does *Not* Compete with Nix

Honesty matters: Marrow is **not** a source-level C/C++ shared-library distribution builder like NixOS's `nixpkgs`. If a workflow needs custom-patched `glibc`, cross-compiled kernel modules, or hermetic C++ ABI graphs across 400 dynamic `.so` libraries, Nix/Lix/Snix remain the right tool. Marrow targets the 95% case—modern CLI tools, static/self-contained language toolchains (Rust, Deno, Bun, pnpm, uv, Go, Blood), project scripts, dotfiles, and host configuration—where prebuilt attested binaries and flat TOML eliminate 99% of the latency and complexity.

---

## 2. Why Nix & DevEnv Are Structurally Slow

Entering a Nix/DevEnv shell triggers a chain of work that scales with `nixpkgs` size rather than project size:

1. **Lazy expression evaluation**: Even with eval caches, Nix must resolve flake inputs, import `nixpkgs` (and module systems like `devenv`'s NixOS modules), merge option sets, and compute derivation hashes.
2. **Daemon IPC & store queries**: Every activation round-trips through `nix-daemon` over a Unix socket to query path validity and closure metadata.
3. **`print-dev-env` shell dump**: Nix generates a large bash script exporting build-system hooks (`stdenv`, `setupHook`, dozens of `NIX_*` variables) that the interactive shell must parse and `eval` on every directory transition.
4. **Prefixed or shell-function scripts**: Scripts defined in `devenv.nix` generate wrapper derivations inside the Nix store; editing a one-line script forces a full Nix re-evaluation and derivation rebuild just to update a 3-line shell command.

---

## 3. How Marrow Eliminates Every Bottleneck

Marrow designs each hot path to do strictly `O(1)` or `O(manifest bytes)` work:

| Bottleneck in Nix/DevEnv/Shims | Marrow Design | Result |
| --- | --- | --- |
| Lazy DSL + module evaluation | **Zero-eval flat TOML** (`marrow.toml` + `marrow.lock`) | Lockfile + manifest parse in `< 1 ms`; no Turing-complete evaluator. |
| Runtime dispatcher shims (`asdf`/shim mode) | **Direct OS symlinks** in `~/.cache/marrow/envs/<env-key>/bin` | Kernel resolves `execve()` straight to the store binary (`~0 ms` overhead). |
| `print-dev-env` shell script generation | **Pre-rendered shell activation snapshots** (`env.zsh`, `env.bash`, `env.fish`, `env.nu`) | On `cd`, `marrow hook` hashes manifest + lockfile, matches `env-key`, and emits the cached snapshot verbatim. |
| Re-evaluating graph on script edits | **Materialized `[scripts]` executables** inside `<env-key>/bin` | Updating a script rewrites one tiny executable file in `< 2 ms` and stays zero-prefix (`lint:format`, `dev`). |
| Daemon IPC & SQLite lock contention | **Daemonless native Blood binary** reading immutable files directly | Zero background processes, zero socket round-trips, zero cold VM startup. |
| Slow directory-tree diffing | **BLAKE3 / SHA-256 `env-key`** over exact manifest + lock bytes + target | Single fast hash decides whether `<env-key>` is already materialized. |

---

## 4. Measurable Performance Budgets

All budgets below are measured end-to-end on the shipped native Blood release binary (never mocked or unit-test-only estimates) on warm local cache (`darwin-arm64` and `linux-x86_64`):

| Operation | Budget (p95) | Measurement Method |
| --- | --- | --- |
| **Warm env activation** (`marrow hook zsh` on cached `env-key`) | **< 5 ms** | `hyperfine --warmup 10 'marrow hook zsh'` inside a synced repo |
| **Cached tool execution overhead** (`rg --version` via `<env-key>/bin/rg` vs direct store path) | **~0 ms** (< 0.2 ms delta) | `hyperfine` comparing symlinked `<env-key>/bin/rg` against `~/.cache/marrow/store/.../rg` |
| **Lockfile + manifest parse** (24 packages, 10 scripts, 4 ecosystems) | **< 1 ms** | Native Blood benchmark (`blood bench`) parsing full `marrow.toml` + `marrow.lock` |
| **No-op `marrow sync`** (all blobs + store entries + `<env-key>` present) | **< 15 ms** | `hyperfine 'marrow sync'` on an already-synced project |
| **Script edit re-materialization** (edit `[scripts]` entry + `marrow sync`) | **< 20 ms** | End-to-end wall time updating `<env-key>/bin/<script>` without re-extracting packages |
| **Cold 6-tool sync** (network-excluded, blobs cached in `blobs/sha256/`) | **< 250 ms** | Parallel extraction + SHA-256 verification + view creation across 6 packages |

If a change regresses any budget above its ceiling, it is treated as a performance bug—profiled with `blood profile` and `hyperfine` before merging.
