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

---

## 5. Blocking Performance Gate (CI & Local)

Every pull request runs the blocking **`Performance`** workflow job (`.github/workflows/benchmark.yml`), backed by the native Blood harness in `tools/perf/` (`marrow.perf.main`) and the local runner `scripts/bench.sh`.

### Method

- **Same runner, same fixture, same Blood version**: Both the baseline (`merge-base` against the PR's target branch, including stacked base branches) and the candidate (`HEAD`) are built with `--release` using the exact Blood version pinned in `workspace.blood` and verified via `blood --version` in both worktrees.
- **Read-only CI permissions**: The workflow runs with `permissions: contents: read`, `persist-credentials: false`, and zero secrets or PR writes. Full JSON (including all raw samples) and Markdown reports are published to the job step summary and uploaded as workflow artifacts.
- **Offline deterministic fixtures**:
  - **Warm/activation fixture**: `marrow-perf` materializes an isolated project outside the repository checkout with 8 pinned local recipes, pre-seeded SHA-256 blobs, 5 `[env]` entries, 5 zero-prefix `[scripts]`, `[ecosystems.pnpm]`, and `[hooks]`. Child processes run with a clean environment (`PATH`, `HOME`, `MARROW_HOME`, `SHELL`, `LC_ALL`) so ambient shell state cannot leak in.
  - **Independent cold-sync fixture**: `marrow-perf` materializes a separate 8-pinned-tools local registry (`cold-tool-01` through `cold-tool-08`) with RFC 2606 `.invalid` HTTPS asset URLs, local SHA-256 payloads, and a child-only controlled `PATH` exposing only a fail-closed local fake `curl` (self-dispatched by `marrow-perf` using a deterministic 10 ms OS event/timer wait via `std.sys.Poll`, zero network/credentials/server) and `chmod`. Every warmup and measured sample starts from a verified empty `MARROW_HOME` (no ready marker, no blobs, no store) and removes its temporary store after validation outside the timed window.
  - **Controlled offline transfer budget** (outside timed samples): Reusing the same 8-package cold fixture and fail-closed fake `curl` with per-request exclusive transfer records (`MARROW_PERF_FAKE_CURL_TRANSFER_DIR`), `marrow-perf` measures real requested payload bytes and request counts for both baseline and candidate on:
    - `cold_sync` — fresh empty store `marrow sync` must download **exact** 1 payload per expected package (8 requests and exact sum of the 8 fixture payload byte lengths).
    - `warm_sync_online_repeat` — online repeat `marrow sync` (without `--offline`) against that same populated store must make **0 requests** and transfer **0 bytes**.
    Duplicate, missing, unexpected transfers (including blocked/unallowlisted attempts) and malformed counts fail closed. Base-vs-head totals are recorded additively under `transfer_metrics` in `compare.json` and rendered in `compare.md` without changing the timed scenarios, 2 binary size fields, thresholds, or latency/size regression gate semantics.
  - **Warm Rust fixture** uses a fresh strict project with an explicit `rust-toolchain.toml` pin to Rust `1.98.0` and profile `default`. Both CLIs must produce identical `lock --offline` output files. Each gets its own tiny v1 sysroot with seven executable stubs, a host standard library placeholder, a docs index and a completion marker. The lock supplies the host triple and manifest digest on Linux and macOS. Only `sync --offline` creates the environment and snapshots. No Rust tools run or download. Before timing, removing the `rustc` link must yield inactive JSON even with the ready marker intact. Restoring it must reactivate the environment.
  - **Warm mixed-tools fixture** uses a fresh strict disposable project containing only `marrow.toml` and `marrow.lock` (no `package.json`, `package-lock.json`, `pyproject.toml`, `requirements.txt`, `uv.lock`, or `node_modules`) declaring mixed `[tools.npm]` (`@scope/bench-npm`, exporting `bench-npm` and `bench-npm-alias` with transitive dependency `bench-npm-dep`) and `[tools.python]` (`bench-py`, exporting `bench-py` with transitive dependency `bench-py-dep`). Each release CLI runs beside the `uv`, `python3`, and `node` recipes from its own worktree. The harness checks the head recipes against its embedded copies, and each CLI verifies its own pins. Prebuilt binaries use the embedded recipes unless both `--base-catalog` and `--head-catalog` point to packages directories. Both sides share the project when their generated locks match and use separate projects otherwise. Each isolated `MARROW_HOME` is pre-seeded with deterministic offline runtime stubs and SHA-256 wheel blobs so real `marrow lock --offline` and `marrow sync --offline` materialize the private tool caches, wrappers, and activation snapshots with zero external downloads or live registries. Outside timing, the harness verifies direct private wrapper execution with an empty `PATH`, confirms no hidden runtime directories or transitive tools leak into `PATH`, `env.*` snapshots, `marrow which`, or `<env-key>/bin`, proves exit-0 inactive fast returns fail closed, and verifies tampering wrappers, activation records, planted transitive bins, underlying npm/Python tool files, or catalog recipes is denied even when `ready` and `env.json` remain intact.
- **Verification before and during timing**: Both binaries must pass `marrow --version`, offline `marrow lock`/`sync`, `marrow status --json`, `marrow which` (verifying direct OS symlinks into the store), `marrow env --shell json`, a full POSIX `sh` activation → zero-prefix tool/script/ecosystem execution → deactivation lifecycle, and cold-sync end-to-end tool/script execution on a fresh store. Every warmup and measured iteration also verifies exit code `0` and expected stdout/store/symlink/content invariants outside timing.
- **Measured CLI scenarios** (9 total, 21 measured + 3 warmup runs per side in interleaved alternating pairs):
  - `warm_env_zsh` — actual `marrow env --shell zsh` process on a warm cache hit
  - `warm_env_json` — actual `marrow env --shell json` process on a warm cache hit
  - `cached_tool_exec` — actual `marrow exec -- benchtool probe` invoking a cached symlinked store tool
  - `cached_script_run` — actual `marrow run bench:probe arg1` invoking a cached script that calls the symlinked tool with zero prefix
  - `shell_activate_and_exec` — POSIX `eval "$(marrow env --shell sh)"` followed by direct zero-prefix `benchtool` and `bench:probe` execution
  - `warm_sync_noop` — actual `marrow sync` process when blobs, store entries, and env are already cached
  - `cold_sync` — actual `marrow sync` process from a fresh empty store across 8 pinned tools via the local fail-closed fake `curl` (validating download counts, blobs, store dirs, ready marker, OS symlinks, and materialized payload bytes outside timing)
  - `warm_rust_env_json` — actual `marrow env --synced-only --shell json` process on the synced Rust project. After each invocation the harness checks active strict mode, project and environment identity, PATH, private Cargo and rustup homes, cleared overrides, the ready marker and all seven pinned tool links.
  - `warm_mixed_tools_env_json` — actual `marrow env --synced-only --shell json` process on the synced mixed npm and Python standalone tools project (no native manifests). After each invocation the harness checks active strict mode, project and environment identity, PATH, empty env map, ready/npm/python markers, exact private wrappers (`bench-npm`, `bench-npm-alias`, `bench-py`), npm alias targets, Python venv interpreter link, and zero leaks of hidden runtime directories or transitive tools.
- **Noise-resistant fail-closed thresholds**:
  - **Latency**: fails closed when **both** `median` and `min` exceed **both** `> +15%` relative **and** `> +1.5 ms` absolute delta.
  - **Binary footprint** (`binary_bytes` and `binary_gzip_bytes`): fails closed when **both** `> +5%` relative **and** `> +16384 B` (16 KiB) absolute delta are exceeded.
  - **Fail-closed invariants**: missing/invalid refs, Blood version mismatch, build failure, activation/output mismatch, missing samples, or missing/invalid `compare.json` all fail the `Performance` check.

### Pull request reports

After **Performance** finishes, a separate `workflow_run` publisher runs only default-branch code. It verifies the current PR and run attempt against GitHub, reads bounded `compare.json` data from that attempt, and updates one bot comment. The **Performance report** commit status succeeds on the PR head only after a passing comparison and successful publication. Require both **Performance** and **Performance report** before merging. Merge groups validate their own comparison and receive the status on the queue commit without a PR comment.

Both checks require exactly one `cold_sync` and one `warm_sync_online_repeat` entry in `transfer_metrics`. On both baseline and candidate, cold sync must make eight requests and match the fixture’s positive byte total exactly. Warm repeat must make zero requests and transfer zero bytes. Both entries must report `ok` with zero deltas. Missing, duplicate, malformed or failed budgets fail both checks, including for older reports without transfer data.

Because `workflow_run` executes `.github/scripts/performance-comment.mjs` from the default branch, adding a timed scenario requires landing trusted publisher support on `main` before the benchmark harness emits the new schema. `tools/perf/` and `.github/workflows/benchmark.yml` now emit and validate `schema_version: 2` (all nine scenarios, including `warm_mixed_tools_env_json`), while `.github/scripts/performance-comment.mjs` retains `schema_version: 1` acceptance alongside `schema_version: 2`—enforcing exact scenario names, counts, sample invariants, and regression summaries for the declared schema version—until a separate final rollout removes `schema_version: 1` acceptance once `schema_version: 2` lands on `main`.

Run the offline publisher and workflow validation tests with `node --test .github/scripts/performance-comment.test.mjs` (Node.js, `jq`, `zip` and `unzip`).

### Reproducing Locally

```sh
# Compare HEAD against merge-base with origin/main
./scripts/bench.sh --fail-on-regression

# Compare a specific baseline ref against HEAD and save reports
./scripts/bench.sh \
  --base-ref origin/main \
  --head-ref HEAD \
  --json-out target/perf-compare.json \
  --markdown-out target/perf-compare.md \
  --fail-on-regression

# Compare two prebuilt binaries directly
./scripts/bench.sh \
  --base-bin ./target/marrow-base \
  --head-bin ./target/marrow-head \
  --fail-on-regression
```
