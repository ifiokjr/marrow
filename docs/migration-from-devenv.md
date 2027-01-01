# Migration from DevEnv

This guide walks through replacing `devenv.nix` + `devenv.yaml` (and `devenv.lock` / `.envrc`) with a single `marrow.toml` + `marrow.lock` across Rust, Deno, pnpm/Node, and polyglot repositories.

---

## Concept Mapping

| DevEnv (`devenv.nix` / `devenv.yaml`) | Marrow (`marrow.toml`) | Notes |
| --- | --- | --- |
| `devenv.yaml` inputs (`nixpkgs`, `fenix`, etc.) | `[registries]` + `marrow.lock` | No Nix flake input graph; pinned upstream GitHub releases with SHA-256 digests. |
| `packages = [ pkgs.ripgrep pkgs.jq ];` | `[packages]` (`ripgrep = "16.0.0"`) | Exact pinned versions, direct OS symlinks in `<env-key>/bin`. |
| `languages.rust.enable = true;` | `[ecosystems.rust]` (`enabled = true`) | Integrates with host/project Rust toolchain without re-downloading `rustc` via Nix store. |
| `languages.deno.enable = true;` | `[packages]` (`deno = "2.9.10"`) + `[ecosystems.deno]` | Official Deno release zip + optional bin exposure. |
| `languages.javascript.pnpm.enable = true;` | `[packages]` (`pnpm = "12.31.0"`) + `[ecosystems.pnpm]` | Official pnpm release + automatic `node_modules/.bin` exposure. |
| `languages.javascript.npm.enable = true;` | `[ecosystems.npm]` (`enabled = true`, `expose_bins = true`) | Automatic `node_modules/.bin` exposure for npm projects. |
| `env.RUST_LOG = "info";` | `[env]` (`RUST_LOG = "info"`) | Exported on `cd` in, cleanly restored on `cd` out (`restore = true`). |
| `scripts.test.exec = "cargo nextest run";` | `[scripts]` (`test = "cargo nextest run"`) | Materialized directly as `<env-key>/bin/test` (zero prefix, no Nix rebuild on edit). |
| `git-hooks.hooks.*` / `pre-commit.hooks.*` | `[hooks]` (`"pre-commit" = "lint:format"`) | Invokes materialized scripts using the exact repo-pinned tool versions. |
| `.envrc` (`use devenv`) | Shell hook (`eval "$(marrow hook zsh)"`) or `eval "$(marrow direnv)"` | Sub-5 ms warm activation instead of seconds of Nix evaluation. |

---

## 1. Rust Project

### Before (`devenv.nix` + `devenv.yaml`)

```nix
# devenv.nix
{ pkgs, ... }: {
  languages.rust.enable = true;

  packages = with pkgs; [
    cargo-nextest
    dprint
    taplo
    hyperfine
    ripgrep
    gitleaks
  ];

  env.RUST_BACKTRACE = "1";

  scripts = {
    "test:unit".exec = "cargo nextest run --workspace";
    "lint:format".exec = "dprint check && taplo fmt --check";
    "lint:secrets".exec = "gitleaks detect --no-git";
  };

  git-hooks.hooks.dprint = {
    enable = true;
    entry = "dprint check";
  };
}
```

### After (`marrow.toml`)

```toml
[project]
name = "my-rust-service"
description = "Rust workspace with nextest, formatting, and secret scanning"

[isolation]
mode = "overlay"
restore = true

[registries]
default = "packages"
mirrors = []

[packages]
cargo-nextest = "0.9.155"
dprint = "0.67.2"
taplo = "0.10.0"
hyperfine = "2.0.0"
ripgrep = "16.0.0"
gitleaks = "8.30.1"

[ecosystems.pnpm]
enabled = false
expose_bins = false

[ecosystems.npm]
enabled = false
expose_bins = false

[ecosystems.deno]
enabled = false
expose_bins = false

[ecosystems.rust]
enabled = true

[env]
RUST_BACKTRACE = "1"

[scripts]
"test:unit" = { cmd = "cargo nextest run --workspace", shell = "sh", description = "Run Rust workspace tests with nextest" }
"lint:format" = { cmd = "dprint check && taplo fmt --check", shell = "sh", description = "Check code and TOML formatting" }
"lint:secrets" = { cmd = "gitleaks detect --no-git", shell = "sh", description = "Scan working tree for secrets" }
bench = { cmd = "hyperfine 'cargo test --no-run'", shell = "sh", description = "Benchmark incremental test compilation" }

[hooks]
"pre-commit" = "lint:format"
"pre-push" = "test:unit"
```

---

## 2. Deno Project

### Before (`devenv.nix`)

```nix
# devenv.nix
{ pkgs, ... }: {
  languages.deno.enable = true;

  packages = with pkgs; [
    dprint
    jq
    ripgrep
    actionlint
  ];

  env.DENO_NO_UPDATE_CHECK = "1";

  scripts = {
    dev.exec = "deno task dev";
    test.exec = "deno test --allow-read --allow-env";
    "lint:format".exec = "deno fmt --check && dprint check";
  };
}
```

### After (`marrow.toml`)

```toml
[project]
name = "my-deno-app"
description = "Deno TypeScript service and CLI"

[isolation]
mode = "overlay"
restore = true

[registries]
default = "packages"
mirrors = []

[packages]
deno = "2.9.10"
dprint = "0.67.2"
jq = "1.8.2"
ripgrep = "16.0.0"
actionlint = "1.7.12"

[ecosystems.pnpm]
enabled = false
expose_bins = false

[ecosystems.npm]
enabled = false
expose_bins = false

[ecosystems.deno]
enabled = true
expose_bins = true

[ecosystems.rust]
enabled = false

[env]
DENO_NO_UPDATE_CHECK = "1"

[scripts]
dev = { cmd = "deno task dev", shell = "sh", description = "Start Deno dev watcher" }
test = { cmd = "deno test --allow-read --allow-env", shell = "sh", description = "Run Deno test suite" }
"lint:format" = "deno fmt --check && dprint check"
"lint:ci" = "actionlint"

[hooks]
"pre-commit" = "lint:format"
"pre-push" = "test"
```

---

## 3. pnpm / Node Project

### Before (`devenv.nix`)

```nix
# devenv.nix
{ pkgs, ... }: {
  languages.javascript = {
    enable = true;
    pnpm.enable = true;
  };

  packages = with pkgs; [
    biome
    jq
    fd
    ripgrep
  ];

  scripts = {
    dev.exec = "pnpm run dev";
    "lint:check".exec = "biome check .";
    test.exec = "pnpm test";
  };
}
```

### After (`marrow.toml`)

```toml
[project]
name = "my-web-monorepo"
description = "TypeScript monorepo using pnpm and Biome"

[isolation]
mode = "overlay"
restore = true

[registries]
default = "packages"
mirrors = []

[packages]
pnpm = "12.31.0"
biome = "2.6.12"
jq = "1.8.2"
fd = "10.5.2"
ripgrep = "16.0.0"

[ecosystems.pnpm]
enabled = true
expose_bins = true

[ecosystems.npm]
enabled = false
expose_bins = false

[ecosystems.deno]
enabled = false
expose_bins = false

[ecosystems.rust]
enabled = false

[env]
CI_PNPM_FROZEN = "true"

[scripts]
dev = { cmd = "pnpm run dev", shell = "sh", description = "Start local dev server" }
"lint:check" = "biome check ."
test = { cmd = "pnpm test", shell = "sh", description = "Run workspace tests" }

[hooks]
"pre-commit" = "lint:check"
"pre-push" = "test"
```

Because `[ecosystems.pnpm]` sets `expose_bins = true`, project-local binaries in `node_modules/.bin` (such as `tsc`, `vitest`, or `vite`) are available directly on `PATH` without typing `pnpm exec`.

---

## 4. Polyglot Monorepo (Rust + TypeScript + Python + CI Hygiene)

A common DevEnv pain point is combining Rust, pnpm, Python (`uv`), and CI linters—pulling multiple Nix overlays and huge `nixpkgs` closures. With Marrow, every tool is one flat entry in `[packages]`:

```toml
[project]
name = "polyglot-platform"
description = "Rust backend, pnpm frontend, Python data tooling, and CI hygiene"

[isolation]
mode = "overlay"
restore = true

[registries]
default = "packages"
mirrors = []

[packages]
cargo-nextest = "0.9.155"
pnpm = "12.31.0"
uv = "0.14.0"
biome = "2.6.12"
dprint = "0.67.2"
taplo = "0.10.0"
shfmt = "3.15.0"
actionlint = "1.7.12"
zizmor = "1.34.0"
gitleaks = "8.30.1"
ast-grep = "0.51.4"
mdt = "0.9.11"
monosecret = "0.5.5"

[ecosystems.pnpm]
enabled = true
expose_bins = true

[ecosystems.npm]
enabled = false
expose_bins = false

[ecosystems.deno]
enabled = false
expose_bins = false

[ecosystems.rust]
enabled = true

[env]
RUST_BACKTRACE = "1"
UV_NO_SYNC = "0"

[scripts]
"lint:format" = { cmd = "dprint check && biome check web/ && taplo fmt --check && shfmt -d scripts/", shell = "sh", description = "Run all formatters across Rust, TS, TOML, and shell" }
"lint:ci" = { cmd = "actionlint && zizmor .github/workflows", shell = "sh", description = "Audit GitHub Actions workflows" }
"lint:docs" = { cmd = "mdt check", shell = "sh", description = "Verify synchronized markdown blocks" }
"test:rust" = { cmd = "cargo nextest run --workspace", shell = "sh", description = "Run Rust tests" }
"test:web" = { cmd = "pnpm --dir web test", shell = "sh", description = "Run web tests" }
"test:py" = { cmd = "uv run pytest", shell = "sh", description = "Run Python tests" }
test = { cmd = "test:rust && test:web && test:py", shell = "sh", description = "Run all test suites" }

[hooks]
"pre-commit" = "lint:format"
"pre-push" = "test"
```

---

## Automated Starter Migration (`marrow migrate devenv`)

Generate a starter `marrow.toml` from an existing `devenv.nix` without network access or evaluating/executing Nix:

```sh
marrow migrate devenv ./devenv.nix > marrow.toml
# or write directly to ./marrow.toml:
marrow migrate devenv ./devenv.nix --write
# or resolve platform-conditional package lists for a specific target:
marrow migrate devenv ./devenv.nix --target linux-x86_64
```

### Package Pinning from Local Registry

`packages` bindings are matched lexically—comments, strings, environment values, and unrelated dotted or nested attributes are skipped. Top-level `packages` (and `config.packages`) support literal lists, `++` list concatenation, parenthesized list operands, and static platform conditionals using `lib.optionals` or `pkgs.lib.optionals` with `stdenv.isDarwin`, `pkgs.stdenv.isDarwin`, `stdenv.isLinux`, or `pkgs.stdenv.isLinux` (resolved for `--target <triple>`, or the host target when omitted).

When platform conditionals are used, the generated `marrow.toml` includes explicit header and `[packages]` comments naming the selected target and which conditional branches were included or skipped, and marks conditional-only packages inline (`# from stdenv.isDarwin` / `# from stdenv.isLinux`) so cross-target reuse is never silently wrong.

Top-level DevEnv `profiles.<name>.module.{packages,env,scripts,enterShell}` declarations (dotted, grouped attribute sets, and mixed nested forms, including quoted static or dynamic profile names, `env.*`, `scripts.*`, and `config.profiles` / `config = { profiles ... }` forms) are detected statically, never flattened into the default `marrow.toml` (`[packages]`, `[env]`, `[scripts]`, or `enterShell` hints), and never evaluated. Each such declaration—including unsupported expression values and profiles with no `packages`—emits a static `# UNRESOLVED:` diagnostic with its source line (without echoing profile names, env keys/values, script names/bodies, private expressions, or dynamic payloads) so `marrow migrate devenv` reports an incomplete migration and exits `1` while preserving resolved top-level entries.

Versions are pinned exclusively from recipes discovered in your local registry (`MARROW_REGISTRY`, `<project_root>/<registries.default>`, `<marrow_exe_dir>/../packages`, or `./packages`). Only exact recipe names and established aliases (`pkgs.<name>`, `rg` -> `ripgrep`, `fdfind` -> `fd`, `yq-go` -> `yq`, `nodePackages.pnpm` -> `pnpm`) resolve automatically.

Unknown predicates, unsupported expressions, unavailable packages, invalid tokens, and unsupported `packages` bindings are never silently dropped, imported unconditionally, mapped to `"latest"`, or given guessed versions. Unsupported expressions are not evaluated and arbitrary string or shell contents are not echoed as package names or diagnostics. Instead, the importer:

1. Keeps all resolved entries in a valid partial `marrow.toml`.
2. Adds a `# WARNING: Incomplete migration` header and `# UNRESOLVED:` comments under `[packages]`.
3. Prints every unresolved item and reason to `stderr`.
4. Exits with status `1` so scripts and CI cannot mistake partial output for parity.

Resolve any `# UNRESOLVED:` lines manually before running `marrow lock`.

### Supported `languages` / Ecosystem Forms

Top-level `languages` bindings (and `config.languages` / `config = { languages ...; }`) are parsed lexically across dotted, grouped, and `rec` attribute-set forms (including quoted static segments and comments/whitespace around `.`, `=`, and booleans) for:

- `languages.rust.enable` -> `[ecosystems.rust]` (`enabled = true`)
- `languages.deno.enable` -> `[ecosystems.deno]` (`enabled = true`, `expose_bins = true`)
- `languages.javascript.pnpm.enable` -> `[ecosystems.pnpm]` (`enabled = true`, `expose_bins = true`)
- `languages.javascript.npm.enable` -> `[ecosystems.npm]` (`enabled = true`, `expose_bins = true`)

A real selected `nodePackages.pnpm` (or `pkgs.nodePackages.pnpm`) entry in `packages` also enables `[ecosystems.pnpm]` unless `languages.javascript.pnpm.enable` is explicitly `false` (or unresolved/conflicting); explicit `false` never enables an ecosystem. Comments, strings, `let` bindings, unrelated nested sets, script bodies, profile-only `languages.*`, untracked languages or sub-attributes (such as `languages.javascript.enable` or `languages.javascript.pnpm.install.enable`), and `==` comparisons never enable ecosystems. Dynamic, non-boolean, duplicate/conflicting, or malformed declarations on tracked paths (including relevant `inherit`, dynamic keys, trailing expressions, and unclosed blocks) emit static line-numbered `# UNRESOLVED: ecosystem-...:<line>` diagnostics without echoing expression text, suppress uncertain ecosystem flags and `nodePackages.pnpm` inference for that affected scope (including root `languages`) while preserving the `pnpm` package pin and unrelated valid siblings, and exit `1`.

### Supported `env` Forms

Top-level `env` bindings (dotted `env.FOO = "...";`, grouped `env = { ... };` / `env = rec { ... };`, `config.env`, and `config = { env ...; }`) import only safe static string literals, preserving empty strings (`env.EMPTY = "";`), ordinary quoted or indented literals, and decoded Nix escapes (`\n`, `\r`, `\t`, `\"`, `\\`, `\${...}`, `''${...}`, `'''`).

Static target-specific `env` bindings are also supported using `lib.optionalAttrs` or `pkgs.lib.optionalAttrs` with `stdenv.isDarwin`, `pkgs.stdenv.isDarwin`, `stdenv.isLinux`, `pkgs.stdenv.isLinux`, `stdenv.hostPlatform.isDarwin`, `pkgs.stdenv.hostPlatform.isDarwin`, `stdenv.hostPlatform.isLinux`, or `pkgs.stdenv.hostPlatform.isLinux` (the same exact predicate helper is shared by `packages` and `enterShell`; `buildPlatform`, `targetPlatform`, lookalikes, and dynamic segments are rejected)—both standalone (`env = lib.optionalAttrs pkgs.stdenv.isLinux { ... };`) and as `//` overlays (`env = { ... } // lib.optionalAttrs stdenv.isDarwin { ... };`), including repeated `// optionalAttrs` chains, `config.env` / `config = { env = ...; }` equivalents, `rec { ... }`, nested `optionalAttrs`, and common parentheses/comments. Active branches are selected using `--target <triple>` (or the host target when omitted), exact active literal values are preserved, inactive literal entries are skipped without leaking keys or values, and the generated `marrow.toml` includes a header `# NOTE:` and an `[env]` `# Target-specific selection for <target>` review notice listing included/skipped predicates (including when all conditional branches were skipped). Malformed conditional groups (including missing closing `}` or `)`) and conditional groups followed by unsupported trailing expressions (such as `// { ... }` or `// expr`) publish no entries from those conditional groups while preserving valid unrelated base entries.

Unsupported expressions (such as `toString pkgs.foo`, concatenation, numbers, booleans, `with`, `inherit`, `let ... in { ... }` inside `optionalAttrs`, conditional `env = if ...` / `lib.mkIf`, unknown predicates, or `lib.optionalAttrs` when no target is supplied), dynamic `${...}` interpolation, unsafe or reserved keys (non-`[A-Za-z_][A-Za-z0-9_]*`, nested paths, dynamic keys, `PATH`, `PWD`, `OLDPWD`, `MARROW_ACTIVE_ENV`, `MARROW_PROJECT_ROOT`, `MARROW_ISOLATION_MODE`, `MARROW_MANAGED_VARS`, `MARROW_PREV_*`), active duplicate or conflicting keys (including duplicate keys across active `// optionalAttrs` overlays or earlier dotted bindings), plain trailing `// { ... }` merges or other trailing expressions after grouped blocks, malformed/unclosed groups, and unrepresentable control characters are never emitted as literals or echoed in diagnostics. Each emits a static line-numbered `# UNRESOLVED:` entry (`unresolved item(s)` in the warning header and stderr) and exits `1` while preserving valid unrelated entries and subsequent bindings.

### Supported `enterShell` Hints

Top-level `enterShell` bindings (including `config.enterShell` and `config = { enterShell = ...; }`) are preserved only as TOML comments—never evaluated as Nix and never activated as shell hooks. Static `+` string concatenation and recognized OS conditionals using `lib.optionalString` or `pkgs.lib.optionalString` with `stdenv.isDarwin`, `pkgs.stdenv.isDarwin`, `stdenv.isLinux`, or `pkgs.stdenv.isLinux` (including parenthesized operands and comments) are resolved using `--target <triple>` (or the host target when omitted), joining all selected decoded literal text (preserving spaces and actual newlines) before trimming and splitting into comment lines. Target selection annotations (`included`/`skipped`) are placed in a summary header above the hint body so annotation headers never interrupt or misattribute joined commands. Simple string hints and escaped shell interpolation (`''${VAR}`, `''$1`, `\${VAR}`, `\$1`) are preserved cleanly.

Unsupported dynamic tails, unrecognized predicates, unescaped `${...}` Nix interpolations, duplicate top-level `enterShell` bindings, unrepresentable control characters, or invalid syntax omit the partial hint so full capture is never implied, emit a static line-numbered `# UNRESOLVED: enterShell-...:<line>` item without exposing private expressions, and exit `1` while preserving valid following statements. Profile-scoped `profiles.<name>.module.enterShell` declarations remain excluded as described above.

### Project processes

`marrow migrate devenv` converts a static binding such as `processes.web.exec = "pnpm dev";` to a `[processes.web]` table with `cmd = "pnpm dev"`. Dynamic expressions and grouped process definitions require manual translation. Review the command for `/bin/sh` compatibility and add any `cwd`, `env` or `depends_on` options before running `marrow sync` and `marrow up web`.

### Supported `scripts` Forms

- **Grouped attrsets**: `scripts = { "lint:code" = { exec = ''...''; description = "..."; binary = "bash"; }; };` (quoted or unquoted names, nested shell braces, Nix `#` / `/* ... */` comments, quoted `exec`, and dotted entries such as `"test:unit".exec = "...";`).
- **Top-level dotted forms**: `scripts.check.exec = ''...'';`, `scripts."lint:format".exec = "...";`, and matching `.description` / `.binary` attributes.
- **Shell metadata & escaping**: preserves supported POSIX shell `binary` values (`sh`, `bash`, `zsh`, `dash`, `ksh`, `ash`) as `shell = "..."` alongside `description`, and decodes Nix-escaped shell interpolation (`''${VAR}` / `''$1` in `''...''` and `\${VAR}` / `\$1` in `"..."`).

### Diagnostics & Limitations

`marrow migrate devenv` is a static text migrator—it never runs Nix or evaluates dynamic expressions. When a `scripts` entry uses unsupported Nix constructs (such as unescaped `${...}` Nix interpolations, variables, `builtins.readFile`, string concatenation `+`, `inherit`, dynamic attribute names, or non-POSIX `binary` interpreters like `python3`), Marrow omits the broken runnable entry and writes a visible `# Skipped ...` TOML comment under `[scripts]` so you can translate it manually.

---

## Step-by-Step Cutover Checklist

1. **Create `marrow.toml`** at the repo root (or start from `examples/`).
2. **Generate `marrow.lock`**:
   ```sh
   marrow lock
   ```
3. **Sync artifacts & materialize the environment view**:
   ```sh
   marrow sync
   ```
4. **Enable the shell hook** (once per machine in `~/.zshrc`, `~/.bashrc`, `~/.config/fish/config.fish`, or Nushell config):
   ```sh
   eval "$(marrow hook zsh)"
   ```
   Or if your team prefers `direnv`, replace `use devenv` in `.envrc` with:
   ```sh
   eval "$(marrow direnv)"
   ```
5. **Verify zero-prefix commands** by running your scripts directly (`lint:format`, `test`, `dev`) and checking `which rg` points into `~/.cache/marrow/envs/<env-key>/bin/rg`.
6. **Remove legacy Nix/DevEnv files** once CI passes with `marrow sync`:
   ```sh
   git rm devenv.nix devenv.yaml devenv.lock
   ```
