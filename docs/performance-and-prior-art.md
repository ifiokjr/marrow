# Performance & Prior Art

Marrow exists because developer environment activation should feel like changing directories, not running a build system. This document compares Marrow honestly against existing tools, measures it against both plain Nix flakes and DevEnv on macOS Apple Silicon and Linux x86_64, and defines the measurable performance budgets Marrow must hold.

---

## 1. Honest Comparison with Prior Art

| Tool | Language | Config Format | Artifact Model | Shell Activation Model | Runtime Exec Overhead | Scope |
| --- | --- | --- | --- | --- | --- | --- |
| **Nix** | C++ | Nix (lazy functional DSL) | Content/input-addressed `/nix/store` + binary caches | `nix develop` evaluates flake/derivation, dumps shell env | ~0 ms (direct store `PATH`) | Project, User (via HM), OS (NixOS) |
| **Lix** | C++ / Rust | Nix DSL | Compatible `/nix/store` + binary caches | Same evaluation model as Nix, cleaner daemon/CLI | ~0 ms | Project, User, OS |
| **Snix** (formerly Tvix) | Rust | Nix DSL (re-implemented evaluator) | Content-addressed / Nix-compatible store | Faster evaluator than C++ Nix, still evaluates nixpkgs graph | ~0 ms | Nix ecosystem replacement |
| **DevEnv** | Rust (CLI) + Nix | `devenv.nix` + `devenv.yaml` | Nix store via flake/module evaluation | Evaluates NixOS-style module system + `print-dev-env` | ~0 ms inside the shell (entry is measured in §2) | Project dev shells, processes, scripts |
| **Mise** | Rust | `mise.toml` | Prebuilt binaries / backends (aqua, ubi, cargo, asdf) | `PATH` mutation via shell hook (or optional shims) | ~0 ms with `PATH` mode; 10–30 ms with shims | Project & user runtimes/tools/tasks |
| **Pixi** | Rust | `pixi.toml` | Conda-forge binary packages (prefix environments) | Subshell / activation scripts per prefix | ~0 ms (direct prefix `PATH`) | Project & global (strongest in Python/scientific) |
| **Thorn** (Anomaly) | Blood / Rust ecosystem | Declarative Bloodline tooling | Native prebuilt & store-backed artifacts | Tightly integrated workspace/toolchain activation | ~0 ms | Bloodline ecosystem experiments |
| **Marrow** | **Blood (`v0.0.28`)** | **Flat TOML (`marrow.toml`)** | **Attested upstream GitHub releases + SHA-256 store** | **Pre-rendered snapshot + `<env-key>/bin` OS symlinks** | **~0 ms (direct OS symlinks, no shims)** | **Project → User Profile → Machine (3-tier unified)** |

### What Each Prior Tool Gets Right (and Where It Hurts)

- **Nix / Lix / Snix**: Unmatched reproducibility and deep C/system-library dependency graphs (e.g., pinning exact `glibc`, OpenSSL, and LLVM patches together). **Trade-off**: Evaluating `nixpkgs` for a typical web/Rust/CLI repo parses tens of thousands of lines of lazy functional code just to place 12 static binaries on `PATH`. Snix and Lix improve C++ Nix's internals and ergonomics, but they intentionally preserve the Nix language and `nixpkgs` evaluation model—the exact source of complexity most application repos do not need.
- **DevEnv**: Great developer UX on top of Nix (declarative `languages.*`, `scripts`, `git-hooks`, `enterShell`). **Trade-off**: Layers the NixOS module system on top of Nix evaluation, so changing the environment means evaluating it again, and each shell entry does more work than setting `PATH`. Section 2 measures both.
- **Mise**: Proved that flat TOML + upstream prebuilt binaries (`aqua`/`ubi` style) + direct `PATH` activation beats Nix by orders of magnitude for CLI tools and language runtimes. **Trade-off**: Tasks still require `mise run <task>` (or non-isolated aliases), multi-backend resolution can have inconsistent trust/checksum guarantees across plugins, and it does not aim to unify user dotfiles + machine-level atomic generations.
- **Pixi**: Fast Rust SAT solver (`rattler`) and solid lockfile story. **Trade-off**: Tied primarily to the Conda package ecosystem, which lags upstream releases for Rust/Go/JS developer CLIs and adds Conda prefix relocation complexity.
- **Thorn (Anomaly)**: Shares Bloodline's conviction that modern developer tooling should abandon heavy dynamic evaluation in favor of native, verifiable, low-latency binaries. Marrow builds on those lessons specifically for cross-language project environments, zero-prefix scripts, and the 3-tier Project/Profile/Machine model.

### Where Marrow Explicitly Does *Not* Compete with Nix

Honesty matters: Marrow is **not** a source-level C/C++ shared-library distribution builder like NixOS's `nixpkgs`. If a workflow needs custom-patched `glibc`, cross-compiled kernel modules, or hermetic C++ ABI graphs across 400 dynamic `.so` libraries, Nix/Lix/Snix remain the right tool. Marrow targets the 95% case—modern CLI tools, static/self-contained language toolchains (Rust, Deno, Bun, pnpm, uv, Go, Blood), project scripts, dotfiles, and host configuration—where prebuilt attested binaries and flat TOML eliminate 99% of the latency and complexity.

---

## 2. Marrow Against Nix and DevEnv, Measured

Two reproducible harnesses compare Marrow on equivalent six-tool projects (`jq 1.8.2`, `ripgrep 16.0.0`, `fd 10.5.2`, `Node.js 24.22.3`, `pnpm 12.9.0`, `shellcheck 0.11.0`, plus `hyperfine 2.0.0` for the add-package scenario):

- `scripts/bench-compare.sh` — 3-way comparison of **Marrow**, **Plain Nix (`flake.nix` + `nix develop` / `nix print-dev-env`)**, and **DevEnv (`devenv.nix` native shell + `direnv`)**, including a binary alias (`json -> jq`), `[env]` variables, and a namespaced script (`lint:check`).
- `scripts/bench-devenv.sh` — 2-way **Marrow vs DevEnv** comparison with a Git pre-commit hook on Linux x86_64.

### 2.1 Apple Silicon (`darwin-arm64`) — Marrow vs Plain Nix vs DevEnv

Measured on an idle Apple M4 (10 cores, Darwin 27.0.1, load average `1.61 → 2.11`). Tool versions: Marrow 0.1.1 at commit `0587562` built with Blood 0.0.28, Nix 2.36.1 (Determinate Nix 3.26.0), DevEnv 2.4.1, direnv 2.38.2, and hyperfine 2.0.0. Warm scenarios take 21 measured runs after 3 warmups; mutation scenarios (`edit_script`, `add_package`, `first_setup`) take 5 measured runs after 1 warmup with a fresh per-iteration nonce so neither evaluator can reuse a prior iteration's cache.

| Scenario | Contender | Runs | Mean ± σ (ms) | Min … Max (ms) | Peak RSS (MiB) | vs Marrow |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Warm shell entry (`cd`) | Marrow `marrow env` (direct CLI) | 21 | 5.2 ± 0.1 | 5.0 … 5.4 | 3.1 | — |
| Warm shell entry (`cd`) | **Marrow hook (`/bin/zsh`)** | 21 | **7.9 ± 0.2** | 7.6 … 8.3 | 3.1 | **1×** |
| Warm shell entry (`cd`) | Marrow hook (`/bin/bash`) | 21 | 7.9 ± 0.2 | 7.6 … 8.4 | 3.1 | 1.0× |
| Warm shell entry (`cd`) | Plain Nix (`nix print-dev-env` + eval) | 21 | 274.2 ± 3.4 | 265.0 … 277.5 | 36.1 | **35×** |
| Warm shell entry (`cd`) | Plain Nix (`nix develop`) | 21 | 279.3 ± 2.2 | 274.2 … 282.3 | — | **35×** |
| Warm shell entry (`cd`) | DevEnv (native `devenv shell`) | 21 | 175.4 ± 1.5 | 172.9 … 179.8 | — | **22×** |
| Warm shell entry (`cd`) | DevEnv + `direnv export bash` | 21 | 296.9 ± 2.4 | 292.9 … 301.4 | 44.5 | **38×** |
| Warm shell entry (`cd`) | Baseline: `/bin/zsh -f` only | 21 | 5.6 ± 0.1 | 5.4 … 5.9 | 2.5 | 0.71× |
| Warm shell entry (`cd`) | Baseline: `/bin/bash --norc` only | 21 | 5.4 ± 0.1 | 5.2 … 5.7 | 2.1 | 0.68× |
| Run one pinned tool | **Marrow `marrow exec -- jq`** | 21 | **6.7 ± 0.4** | 6.2 … 8.1 | 3.3 | **1×** |
| Run one pinned tool | Marrow `marrow exec -- json` (alias) | 21 | 6.8 ± 0.6 | 6.4 … 9.0 | 3.3 | 1.0× |
| Run one pinned tool | Plain Nix (`nix develop -c jq`) | 21 | 279.2 ± 1.9 | 275.3 … 282.6 | — | **42×** |
| Run one pinned tool | DevEnv (`devenv shell -- jq`) | 21 | 172.9 ± 2.0 | 170.1 … 177.5 | — | **26×** |
| Run one pinned tool | DevEnv (`direnv exec . jq`) | 21 | 295.3 ± 2.1 | 290.7 … 298.3 | — | **44×** |
| Run one pinned tool | Baseline: direct store `jq --version` | 21 | 5.6 ± 1.2 | 4.8 … 9.2 | 1.8 | 0.84× |
| Run custom script (`lint:check`) | **Marrow `marrow run lint:check`** | 21 | **10.6 ± 0.6** | 9.9 … 12.6 | 3.4 | **1×** |
| Run custom script (`lint:check`) | Plain Nix (`nix develop -c lint:check`) | 21 | 280.3 ± 2.4 | 275.0 … 283.8 | 6.0 | **26×** |
| Run custom script (`lint:check`) | DevEnv (`devenv shell -- lint:check`) | 21 | 183.6 ± 0.8 | 182.2 … 185.4 | 6.3 | **17×** |
| Run custom script (`lint:check`) | DevEnv (`direnv exec . lint:check`) | 21 | 304.4 ± 2.2 | 300.7 … 308.0 | 6.4 | **29×** |
| Edit script body → re-run | **Marrow (`sync --offline` + `run`)** | 5 | **26.7 ± 1.4** | 25.8 … 29.2 | 8.1 | **1×** |
| Edit script body → re-run | Plain Nix (`flake.nix` → `nix develop`) | 5 | 1,911.3 ± 172.9 | 1,763.9 … 2,204.1 | 8.1 | **72×** |
| Edit script body → re-run | DevEnv (`devenv.nix` → `devenv shell`) | 5 | 3,301.3 ± 59.4 | 3,235.9 … 3,381.0 | 8.1 | **124×** |
| Add package (`hyperfine`) | **Marrow (`lock --offline` + `sync` + `exec`)** | 5 | **37.5 ± 6.4** | 34.4 … 49.0 | 8.1 | **1×** |
| Add package (`hyperfine`) | Plain Nix (`flake.nix` → `nix develop`) | 5 | 1,433.0 ± 76.7 | 1,361.6 … 1,553.7 | 8.1 | **38×** |
| Add package (`hyperfine`) | DevEnv (`devenv.nix` → `devenv shell`) | 5 | 2,696.1 ± 173.3 | 2,544.5 … 2,926.0 | 8.1 | **72×** |
| First setup (warm caches) | **Marrow (store warm, new env)** | 5 | **17.6 ± 0.5** | 17.2 … 18.5 | 8.0 | **1×** |
| First setup (warm caches) | Marrow (re-extract all 6 tarballs) | 5 | 899.1 ± 32.9 | 854.4 … 944.5 | 8.0 | 51× |
| First setup (warm caches) | Plain Nix (store warm, cold eval cache) | 5 | 1,684.0 ± 86.6 | 1,585.3 … 1,816.2 | 8.0 | **96×** *(1.9× vs re-extract)* |
| First setup (warm caches) | DevEnv (store warm, fresh `.devenv`) | 5 | 2,616.4 ± 58.9 | 2,571.6 … 2,719.5 | 8.0 | **148×** *(2.9× vs re-extract)* |

Key observations on Apple Silicon:
- **Net shell activation overhead is 2.3 ms** (`7.9 ms` for `/bin/zsh` + Marrow hook vs `5.6 ms` for bare `/bin/zsh -f`), and net `marrow exec` overhead over executing `jq` directly is **1.1 ms** (`6.7 ms` vs `5.6 ms`). Adding a binary alias (`json -> jq`) adds ~0.1 ms.
- **Even full tarball re-extraction beats warm Nix/DevEnv**: wiping Marrow's extracted store and re-extracting all six packages from cached blobs takes **899 ms**—still **1.9× faster** than plain Nix (`1.68 s`) and **2.9× faster** than DevEnv (`2.62 s`) with their Nix store paths already present.
- **macOS `/bin/bash` compatibility**: `nix print-dev-env` emits a **75.2 KiB** (2,000+ line) Bash 4+ script using `;&` case fallthrough that fails with a syntax error under macOS's stock `/bin/bash` 3.2 (requiring a Nix-installed Bash 5 to evaluate). Marrow's generated activation script is **2.5 KiB** of POSIX-compatible shell and works out of the box in stock `/bin/bash` and `/bin/zsh`.

Footprint on Apple Silicon (`darwin-arm64`) for the same 6-package project:

| Metric | Marrow | Plain Nix (`flake.nix`) | DevEnv (`devenv.nix`) |
| --- | ---: | ---: | ---: |
| Generated activation script | **2.5 KiB** (`2,591 B` bash / `2,594 B` zsh) | 75.2 KiB (`76,984 B`) | 80.6 KiB (`82,517 B`) |
| Per-project state on disk | **32 KiB** (`envs/<env-key>`) | — | 312 KiB (`.devenv`) |
| Installed 6-tool runtime closure | **313.6 MiB** (6 store dirs) | 1,393.0 MiB (38 Nix store paths) | shares Nix store |
| DevShell `.drv` closure | **none** | 7.16 GiB (2,394 Nix store paths) | shares Nix store |
| Download cache | 87.3 MiB (`blobs/`) | Nix store / tarball cache | Nix store / tarball cache |
| Peak RSS during warm `eval` entry | **3.1 MiB** | 36.1 MiB (`print-dev-env`) | 44.5 MiB (`direnv`) |

Note on `nix develop` / `devenv shell` Peak RSS: `hyperfine` measures the direct child process RSS; `nix develop` and `devenv shell` delegate evaluation to the background `nix-daemon`, so their client-side RSS excludes daemon memory.

### 2.2 Linux x86_64 — Marrow vs DevEnv

`scripts/bench-devenv.sh` builds two equivalent projects in a scratch directory and times both tools on them. Each project declares the same six tools, one script, one environment variable and one git pre-commit hook. Both sides resolved identical versions: jq 1.8.2, ripgrep 16.0.0, fd 10.5.2, Node.js 24.22.3 with npm 11.19.1, pnpm 12.9.0 and shellcheck 0.11.0.

#### Results (Linux x86_64)

Measured on an Intel Xeon at 2.20GHz with 8 logical CPUs and 31 GiB of memory, running Linux 7.0.0-1021-gcp on x86_64. Tool versions: Marrow 0.1.1 at commit `8cd9b8d62bc7` built with Blood 0.0.28, DevEnv 2.4.1, Determinate Nix 3.26.0, Nix 2.36.1, direnv 2.38.2 and hyperfine 2.0.0.

Times are milliseconds of wall time. `vs Marrow` divides each median by the median of the scenario's first row. `CPU` is the median user plus system time. Load is the 1 minute average before and after the scenario.

| Scenario | Contender | Runs | Median | Min | p95 | Std dev | CPU | vs Marrow | Load before, after | Attempts |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| First setup | Marrow, packages re-extracted from cached downloads | 5 | 3593 | 3171 | 4711 | 623 | 4047 | 1x | 32.30, 14.96 | 1 |
| First setup | Marrow, packages already extracted | 5 | 49.6 | 48.3 | 49.7 | 0.71 | 9.04 | 0.01x | 32.30, 14.96 | 1 |
| First setup | DevEnv, store paths already in the Nix store | 5 | 6710 | 5650 | 9084 | 1363 | 4284 | 1.87x | 32.30, 14.96 | 1 |
| Enter, nothing changed | Marrow hook | 21 | 3.72 | 3.5 | 5.32 | 0.94 | 3.75 | 1x | 14.72, 12.17 | 3 |
| Enter, nothing changed | DevEnv native hook | 21 | 269 | 245 | 476 | 81.8 | 233 | 72x | 14.72, 12.17 | 3 |
| Enter, nothing changed | DevEnv direnv | 21 | 340 | 324 | 584 | 95.5 | 327 | 91x | 14.72, 12.17 | 3 |
| Enter, nothing changed | Baseline: bash with no tool | 21 | 2.38 | 2.28 | 3.19 | 0.46 | 2.36 | 0.64x | 14.72, 12.17 | 3 |
| Run one tool from outside | Marrow `marrow exec` | 21 | 2.28 | 2.11 | 3 | 0.26 | 2.17 | 1x | 14.50, 12.42 | 3 |
| Run one tool from outside | DevEnv `devenv shell --` | 21 | 274 | 238 | 354 | 36.4 | 227 | 120x | 14.50, 12.42 | 3 |
| Run one tool from outside | DevEnv `direnv exec` | 21 | 384 | 343 | 449 | 38.4 | 349 | 169x | 14.50, 12.42 | 3 |
| Run one tool from outside | Baseline: the tool itself | 21 | 0.84 | 0.77 | 1.15 | 0.34 | 0.74 | 0.37x | 14.50, 12.42 | 3 |
| Run the declared script | Marrow `marrow run` | 21 | 5.1 | 4.91 | 5.46 | 0.3 | 5.07 | 1x | 12.42, 11.05 | 1 |
| Run the declared script | DevEnv `devenv shell --` | 21 | 243 | 231 | 288 | 18.9 | 210 | 48x | 12.42, 11.05 | 1 |
| Run the declared script | DevEnv `direnv exec` | 21 | 356 | 328 | 426 | 32.1 | 339 | 70x | 12.42, 11.05 | 1 |
| Enter after a source edit | Marrow hook | 21 | 3.85 | 3.52 | 4.38 | 0.26 | 3.88 | 1x | 11.05, 8.97 | 1 |
| Enter after a source edit | DevEnv native hook | 21 | 268 | 251 | 311 | 17.7 | 232 | 69x | 11.05, 8.97 | 1 |
| Enter after a source edit | DevEnv direnv | 21 | 357 | 340 | 393 | 26 | 340 | 93x | 11.05, 8.97 | 1 |
| Enter after a source edit | Baseline: bash with no tool | 21 | 2.42 | 2.3 | 2.78 | 0.2 | 2.39 | 0.63x | 11.05, 8.97 | 1 |
| Enter after adding a package | Marrow `marrow sync` then hook | 5 | 79.8 | 78.2 | 83.8 | 2.28 | 37.6 | 1x | 8.97, 6.17 | 1 |
| Enter after adding a package | DevEnv native hook | 5 | 5941 | 5547 | 6817 | 485 | 4249 | 74x | 8.97, 6.17 | 1 |
| Enter after adding a package | DevEnv direnv | 5 | 6163 | 5356 | 8700 | 1347 | 4481 | 77x | 8.97, 6.17 | 1 |

Marrow was faster than DevEnv in every scenario, by the least in first setup when it has to extract every package again. Unchanged entry took Marrow about 1.3 ms more than starting bash alone.

The script ran twice from scratch on the same commit, and the table shows the second, quieter run. The first ran under loads between 8 and 39 and gave the same order. The medians on DevEnv's two paths were 60 to 116 times Marrow's in the four warm scenarios and 100 to 115 times after adding a package, against 48 to 169 and 74 to 77 here. First setup was 2.0 times Marrow's re-extraction row, against 1.9 here. The ratios shift with load, so read them as orders of magnitude.

Disk used for this project:

| What | Marrow | DevEnv |
| --- | ---: | ---: |
| Manifest and lock files in the project | 2.7 KiB | 3.6 KiB |
| Other per-project state | 72 KiB (`envs/<env-key>`) | 1428 KiB (`.devenv`, `.direnv`) |
| Installed tools | 297.5 MiB (6 store directories) | 328 MiB (73 Nix store paths) |
| Shell build environment | none | 445.1 MiB (62 more Nix store paths) |
| Download cache | 91.3 MiB (`blobs/`) | 77.7 MiB (`~/.cache/nix`) |

Each tool installs the packages once per machine. Marrow projects that pin the same package version share its store directory, and each project adds one `envs/<env-key>` directory. DevEnv projects share Nix store paths when they resolve to the same ones, usually because they use the same nixpkgs revision. DevEnv's tools bring their own C library and other dependencies, where Marrow's are static or use the host's. Marrow sizes are disk blocks and Nix sizes are archive sizes, so small differences mean nothing. DevEnv's per-project state grows with use because it keeps recent shell scripts.

### Method

- Every command runs with a fixed minimal environment and a private `HOME`. Both download caches are filled before any timing.
- Each sample is one `hyperfine` run. Contenders take turns, and the order rotates every iteration. Warm scenarios take 21 measured runs after 3 warmups. First setup and adding a package take 5 after 1, so their p95 is the slowest run.
- Every run must print the expected output. A scenario repeats when a Marrow or DevEnv standard deviation exceeds 25% of its median, up to three attempts for warm scenarios and two for the others. The table shows the attempt with the narrowest spread, and the JSON report keeps them all.
- DevEnv runs as its documentation recommends, with the evaluation cache on and its native hook starting `devenv shell` in a trusted project. The direnv integration, now deprecated in those docs, is included because it changes the current shell in place as Marrow does.
- First setup and adding a package give every sample a new environment variable value, so neither tool can reuse an environment from an earlier sample.

### What DevEnv Does in That Time

- It notices a changed `devenv.nix` and rebuilds the shell by itself. Marrow stays inactive until `marrow sync` runs, so its time for adding a package includes the sync.
- Each `devenv shell` also runs tasks that write generated files and install git hooks. Marrow installs hooks only on `marrow hooks install`, which its first setup time includes.
- It provides a full Nix build environment, and nixpkgs can build packages from source. Marrow sets `PATH` and the declared variables, and installs upstream release binaries from a much smaller catalog.
- Its pre-commit hook checks staged files through a hook framework. Marrow's runs one shell command.

### Caveats

- The Linux run in §2.2 used a busy x86_64 host (load 6–33 on 8 logical CPUs); see §2.1 for idle Apple Silicon (`darwin-arm64`) results.
- The projects are small. DevEnv configurations that enable languages, services or processes were not measured.
- Downloading from a cold network is not compared. Emptying the Nix store needs a garbage collection, which the script never runs. The first Marrow row, which extracts every package again, therefore does work that DevEnv skips, and the second is the closer match.
- DevEnv's hook is timed through a command in the shell it starts, not an interactive prompt.
- DevEnv 2.4.1 was installed. Version 2.5.0 was available and was not measured.

### Where DevEnv's Time Goes

- **Changed `devenv.nix`**: DevEnv evaluates the configuration again. Its own log put 85% to 95% of the time after a change in `Evaluating shell`. Editing only a script's body took this path too.
- **Nothing changed**: the evaluation cache applies, but each entry still contacts the Nix daemon, runs the entry tasks and loads a generated bash script of about 78 KB. Marrow's bash snapshot for the same project is about 2 KB.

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
  - **Warm mixed-tools fixture** uses a fresh strict disposable project containing only `marrow.toml` and `marrow.lock` (no `package.json`, `package-lock.json`, `pyproject.toml`, `requirements.txt`, `uv.lock`, or `node_modules`) declaring mixed `[tools.npm]` (`@scope/bench-npm`, exporting `bench-npm` and `bench-npm-alias` with transitive dependency `bench-npm-dep`) and `[tools.python]` (`bench-py`, exporting `bench-py` with transitive dependency `bench-py-dep`). Each release CLI runs beside the `uv`, `python`, and `node` recipes from its own worktree. The harness checks the head recipes against its embedded copies, and each CLI verifies its own pins. Prebuilt binaries use the embedded recipes unless both `--base-catalog` and `--head-catalog` point to packages directories. Both sides share the project when their generated locks match and use separate projects otherwise. Each isolated `MARROW_HOME` is pre-seeded with deterministic offline runtime stubs and SHA-256 wheel blobs so real `marrow lock --offline` and `marrow sync --offline` materialize the private tool caches, wrappers, and activation snapshots with zero external downloads or live registries. Outside timing, the harness verifies direct private wrapper execution with an empty `PATH`, confirms no hidden runtime directories or transitive tools leak into `PATH`, `env.*` snapshots, `marrow which`, or `<env-key>/bin`, proves exit-0 inactive fast returns fail closed, and verifies tampering wrappers, activation records, planted transitive bins, underlying npm/Python tool files, or catalog recipes is denied even when `ready` and `env.json` remain intact.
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

The Performance workflow and the trusted publisher on `main` require `schema_version: 2` with exactly nine timed scenarios. The `warm_mixed_tools_env_json` scenario measures activation with both npm and Python tools. The publisher marks schema 1 reports as failures and posts a generic invalid-report comment on the pull request.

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
