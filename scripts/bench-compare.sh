#!/usr/bin/env bash
# Reproducible 3-way performance comparison: Marrow vs Plain Nix (flake.nix) vs DevEnv.
# Measures warm shell entry, single-tool exec (including binary alias), custom script run,
# script-edit turnaround, adding a package (with per-iteration nonce), first setup on warm
# caches, and shell-script / disk-closure footprint using hyperfine.
set -euo pipefail

usage() {
  cat <<'EOF'
usage: scripts/bench-compare.sh [--marrow-bin PATH] [--out-dir DIR]

Compares Marrow against Plain Nix (`nix develop` / `nix print-dev-env`) and DevEnv
(native `devenv shell` and `direnv`) on an equivalent 6-package project (jq 1.8.2 + alias,
ripgrep 16.0.0, fd 10.5.2, Node.js 24.22.3, pnpm 12.9.0, shellcheck 0.11.0, plus
hyperfine 2.0.0 for the add-package scenario).

Requires: nix, devenv, direnv, hyperfine, git, curl, tar, unzip, and a Marrow release binary.
EOF
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
MARROW_BIN=""
OUT_DIR=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --marrow-bin) MARROW_BIN="$2"; shift 2 ;;
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ -z "$MARROW_BIN" ]; then
  if [ -x "$REPO_ROOT/target/release/marrow" ]; then
    MARROW_BIN="$REPO_ROOT/target/release/marrow"
  elif command -v marrow >/dev/null 2>&1; then
    MARROW_BIN="$(command -v marrow)"
  else
    echo "error: pass --marrow-bin PATH or build marrow first" >&2
    exit 1
  fi
fi

if [ -z "$OUT_DIR" ]; then
  OUT_DIR="$REPO_ROOT/target/bench-compare"
fi
RES_DIR="$OUT_DIR/raw"
mkdir -p "$OUT_DIR" "$RES_DIR"

OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
case "$OS_NAME:$ARCH_NAME" in
  Darwin:arm64) NIX_SYSTEM="aarch64-darwin" ;;
  Darwin:x86_64) NIX_SYSTEM="x86_64-darwin" ;;
  Linux:x86_64) NIX_SYSTEM="x86_64-linux" ;;
  Linux:aarch64|Linux:arm64) NIX_SYSTEM="aarch64-linux" ;;
  *) echo "unsupported platform: $OS_NAME:$ARCH_NAME" >&2; exit 1 ;;
esac

for dep in nix devenv direnv hyperfine git curl tar unzip; do
  if ! command -v "$dep" >/dev/null 2>&1; then
    echo "error: required tool '$dep' not found on PATH" >&2
    exit 1
  fi
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/marrow-nix-devenv-compare-XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'chmod -R u+w "$WORK" 2>/dev/null || true; rm -rf "$WORK"' EXIT

BENCH_HOME="$WORK/home"
MARROW_HOME="$WORK/marrow-home"
MW_PROJ="$WORK/marrow-proj"
NIX_PROJ="$WORK/nix-proj"
DV_PROJ="$WORK/devenv-proj"
HOST_BIN="$WORK/hostbin"
CMD_DIR="$WORK/cmd"
mkdir -p "$BENCH_HOME" "$MARROW_HOME" "$MW_PROJ" "$NIX_PROJ" "$DV_PROJ" "$HOST_BIN" "$CMD_DIR" "$WORK/dist/bin"

cp "$MARROW_BIN" "$WORK/dist/bin/marrow"
chmod +x "$WORK/dist/bin/marrow"
cp -R "$REPO_ROOT/packages" "$WORK/dist/packages"

NIX_BASH="$(command -v bash)"
SYS_BASH="/bin/bash"
[ -x "$SYS_BASH" ] || SYS_BASH="$NIX_BASH"
SYS_ZSH="/bin/zsh"
[ -x "$SYS_ZSH" ] || SYS_ZSH="$(command -v zsh || echo "$SYS_BASH")"

ln -s "$WORK/dist/bin/marrow" "$HOST_BIN/marrow"
ln -s "$(command -v nix)" "$HOST_BIN/nix"
ln -s "$(command -v devenv)" "$HOST_BIN/devenv"
ln -s "$(command -v direnv)" "$HOST_BIN/direnv"
ln -s "$(command -v git)" "$HOST_BIN/git"
ln -s "$SYS_BASH" "$HOST_BIN/bash"
ln -s "$SYS_ZSH" "$HOST_BIN/zsh"
ln -s "$(command -v curl)" "$HOST_BIN/curl"
ln -s "$(command -v tar)" "$HOST_BIN/tar"
ln -s "$(command -v unzip)" "$HOST_BIN/unzip"
if command -v shasum >/dev/null 2>&1; then
  ln -s "$(command -v shasum)" "$HOST_BIN/shasum"
elif command -v sha256sum >/dev/null 2>&1; then
  ln -s "$(command -v sha256sum)" "$HOST_BIN/sha256sum"
fi

CLEAN_PATH="$HOST_BIN:/usr/bin:/bin"
run_clean() {
  env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C TERM=dumb "$@"
}

read_loadavg() {
  if [ "$OS_NAME" = "Darwin" ]; then
    /usr/sbin/sysctl -n vm.loadavg
  else
    awk '{print $1, $2, $3}' /proc/loadavg
  fi
}

NIXPKGS_REV="b85fb0e0ef73cf33bd9411b5cb0329e107265c8d"
GIT_HOOKS_REV="98ad280009bf252197b1ea9f47830b1792c48659"

LOAD_BEFORE="$(read_loadavg)"
echo "[1/7] Setting up matched Marrow, Nix flake, and DevEnv projects ($NIX_SYSTEM, loadavg=$LOAD_BEFORE)..."

write_marrow_toml() {
  local script_tag="$1"
  local include_extra="$2"
  local nonce="$3"
  cat > "$MW_PROJ/marrow.toml" <<EOF
[project]
name = "compare-bench"

[isolation]
mode = "overlay"
restore = true

[packages]
jq = { version = "1.8.2", aliases = { json = "jq" } }
ripgrep = "16.0.0"
fd = "10.5.2"
node = "24.22.3"
pnpm = "12.9.0"
shellcheck = "0.11.0"
EOF
  if [ "$include_extra" = "1" ]; then
    echo 'hyperfine = "2.0.0"' >> "$MW_PROJ/marrow.toml"
  fi
  cat >> "$MW_PROJ/marrow.toml" <<EOF

[env]
APP_MODE = "bench"
BENCH_NONCE = "$nonce"
PROJECT_ROOT_REF = "{root}"

[scripts]
"lint:check" = 'printf "mode=%s tag=%s jq=%s\n" "\$APP_MODE" "$script_tag" "\$(jq --version)"'
EOF
}

write_nix_flake() {
  local script_tag="$1"
  local include_extra="$2"
  local nonce="$3"
  local extra_pkg=""
  if [ "$include_extra" = "1" ]; then
    extra_pkg="pkgs.hyperfine"
  fi
  cat > "$NIX_PROJ/flake.nix" <<EOF
{
  description = "compare-bench";
  inputs.nixpkgs.url = "github:cachix/devenv-nixpkgs/$NIXPKGS_REV";
  outputs = { self, nixpkgs }:
    let
      system = "$NIX_SYSTEM";
      pkgs = import nixpkgs { inherit system; };
      lintCheck = pkgs.writeShellScriptBin "lint:check" ''
        printf "mode=%s tag=%s jq=%s\n" "\$APP_MODE" "$script_tag" "\$(jq --version)"
      '';
      jsonAlias = pkgs.runCommand "json-alias" {} ''
        mkdir -p \$out/bin
        ln -s \${pkgs.jq}/bin/jq \$out/bin/json
      '';
    in {
      devShells.\${system}.default = pkgs.mkShell {
        packages = [
          pkgs.jq
          pkgs.ripgrep
          pkgs.fd
          pkgs.nodejs_24
          pkgs.pnpm
          pkgs.shellcheck
          lintCheck
          jsonAlias
          $extra_pkg
        ];
        APP_MODE = "bench";
        BENCH_NONCE = "$nonce";
      };
    };
}
EOF
}

write_devenv_files() {
  local script_tag="$1"
  local include_extra="$2"
  local nonce="$3"
  local extra_pkg=""
  if [ "$include_extra" = "1" ]; then
    extra_pkg="pkgs.hyperfine"
  fi
  cat > "$DV_PROJ/devenv.yaml" <<EOF
inputs:
  nixpkgs:
    url: github:cachix/devenv-nixpkgs/$NIXPKGS_REV
  git-hooks:
    url: github:cachix/git-hooks.nix/$GIT_HOOKS_REV
    inputs:
      nixpkgs:
        follows: nixpkgs
EOF
  cat > "$DV_PROJ/devenv.nix" <<EOF
{ pkgs, ... }:
{
  packages = [
    pkgs.jq
    pkgs.ripgrep
    pkgs.fd
    pkgs.nodejs_24
    pkgs.pnpm
    pkgs.shellcheck
    $extra_pkg
  ];
  env.APP_MODE = "bench";
  env.BENCH_NONCE = "$nonce";
  scripts."lint:check".exec = ''
    printf "mode=%s tag=%s jq=%s\n" "\$APP_MODE" "$script_tag" "\$(jq --version)"
  '';
}
EOF
  cat > "$DV_PROJ/.envrc" <<'EOF'
#!/usr/bin/env bash
eval "$(devenv direnvrc)"
use devenv
EOF
}

for d in "$MW_PROJ" "$NIX_PROJ" "$DV_PROJ"; do
  (cd "$d" && run_clean git init -q && run_clean git config user.email bench@example.invalid && run_clean git config user.name bench)
done

echo "[2/7] Warming 6-package base first for clean footprint measurement..."
write_marrow_toml "v1" "0" "n0"
(cd "$MW_PROJ" && run_clean marrow lock --dangerously-skip-attestation-verification >/dev/null && run_clean marrow sync >/dev/null)
cp "$MW_PROJ/marrow.toml" "$WORK/marrow.toml.base"
cp "$MW_PROJ/marrow.lock" "$WORK/marrow.lock.base"

write_nix_flake "v1" "0" "n0"
(cd "$NIX_PROJ" && run_clean git add -A)
NIX_OUT="$(cd "$NIX_PROJ" && run_clean nix develop --command lint:check)"
echo "  Nix verify:    $NIX_OUT"

write_devenv_files "v1" "0" "n0"
(cd "$DV_PROJ" && run_clean git add -A && run_clean direnv allow . >/dev/null)
DV_OUT="$(cd "$DV_PROJ" && run_clean devenv shell -- lint:check)"
echo "  DevEnv verify: $DV_OUT"
DIRENV_OUT="$(cd "$DV_PROJ" && run_clean direnv exec . lint:check)"
echo "  Direnv verify: $DIRENV_OUT"

MW_OUT="$(cd "$MW_PROJ" && run_clean marrow run lint:check)"
echo "  Marrow verify: $MW_OUT"
MW_ALIAS_OUT="$(cd "$MW_PROJ" && run_clean marrow exec -- json --version)"
echo "  Marrow alias:  $MW_ALIAS_OUT"
DIRECT_JQ="$(cd "$MW_PROJ" && run_clean marrow which jq)"
echo "  Direct jq:     $DIRECT_JQ"

echo "[3/7] Measuring 6-package footprint..."
MW_BASH_BYTES="$(cd "$MW_PROJ" && run_clean marrow env --synced-only --shell bash 2>/dev/null | wc -c | tr -d ' ')"
MW_ZSH_BYTES="$(cd "$MW_PROJ" && run_clean marrow env --synced-only --shell zsh 2>/dev/null | wc -c | tr -d ' ')"
NIX_BASH_BYTES="$(cd "$NIX_PROJ" && run_clean nix print-dev-env 2>/dev/null | wc -c | tr -d ' ')"
DV_BASH_BYTES="$(cd "$DV_PROJ" && run_clean devenv print-dev-env 2>/dev/null | wc -c | tr -d ' ')"
MW_ENV_KB="$(du -sk "$MARROW_HOME/envs" | awk '{print $1}')"
DV_STATE_KB="$(du -sk "$DV_PROJ/.devenv" | awk '{print $1}')"
MW_STORE_KB="$(du -sk "$MARROW_HOME/store" | awk '{print $1}')"
MW_BLOBS_KB="$(du -sk "$MARROW_HOME/blobs" | awk '{print $1}')"

NIX_TOOL_PATHS="$(cd "$NIX_PROJ" && run_clean nix eval --raw --impure --expr "
  let
    f = builtins.getFlake \"path:$NIX_PROJ\";
    pkgs = import f.inputs.nixpkgs { system = \"$NIX_SYSTEM\"; };
  in builtins.concatStringsSep \" \" [
    \"\${pkgs.jq}\" \"\${pkgs.ripgrep}\" \"\${pkgs.fd}\" \"\${pkgs.nodejs_24}\" \"\${pkgs.pnpm}\" \"\${pkgs.shellcheck}\"
  ]
")"
# shellcheck disable=SC2086
NIX_RUNTIME_INFO="$(run_clean nix path-info -r -S $NIX_TOOL_PATHS 2>/dev/null | awk '{s+=$2; c++} END {printf "%d %d", int(s/1024), c}')"
NIX_DRV="$(cd "$NIX_PROJ" && run_clean nix eval --raw ".#devShells.${NIX_SYSTEM}.default.drvPath")"
NIX_DRV_INFO="$(cd "$NIX_PROJ" && run_clean nix path-info -r -S "$NIX_DRV" 2>/dev/null | awk '{s+=$2; c++} END {printf "%d %d", int(s/1024), c}')"

cat > "$OUT_DIR/footprint.json" <<EOF
{
  "marrow_env_bash_bytes": $MW_BASH_BYTES,
  "marrow_env_zsh_bytes": $MW_ZSH_BYTES,
  "nix_print_dev_env_bytes": $NIX_BASH_BYTES,
  "devenv_print_dev_env_bytes": $DV_BASH_BYTES,
  "marrow_env_state_kib": $MW_ENV_KB,
  "devenv_project_state_kib": $DV_STATE_KB,
  "marrow_store_6pkg_kib": $MW_STORE_KB,
  "marrow_blobs_6pkg_kib": $MW_BLOBS_KB,
  "nix_runtime_6pkg_kib": $(echo "$NIX_RUNTIME_INFO" | awk '{print $1}'),
  "nix_runtime_6pkg_paths": $(echo "$NIX_RUNTIME_INFO" | awk '{print $2}'),
  "nix_devshell_drv_kib": $(echo "$NIX_DRV_INFO" | awk '{print $1}'),
  "nix_devshell_drv_paths": $(echo "$NIX_DRV_INFO" | awk '{print $2}')
}
EOF
cat "$OUT_DIR/footprint.json"

echo "  Pre-warming hyperfine cache for add_package scenario..."
write_marrow_toml "v1" "1" "n0"
cp "$MW_PROJ/marrow.toml" "$WORK/marrow.toml.with-extra"
(cd "$MW_PROJ" && run_clean marrow lock --dangerously-skip-attestation-verification >/dev/null && run_clean marrow sync >/dev/null)
cp "$MW_PROJ/marrow.lock" "$WORK/marrow.lock.with-extra"

write_nix_flake "v1" "1" "n0"
cp "$NIX_PROJ/flake.nix" "$WORK/flake.nix.with-extra"
(cd "$NIX_PROJ" && run_clean nix develop --command hyperfine --version >/dev/null)

write_devenv_files "v1" "1" "n0"
cp "$DV_PROJ/devenv.nix" "$WORK/devenv.nix.with-extra"
(cd "$DV_PROJ" && run_clean devenv shell -- hyperfine --version >/dev/null)

cp "$WORK/marrow.toml.base" "$MW_PROJ/marrow.toml"
cp "$WORK/marrow.lock.base" "$MW_PROJ/marrow.lock"
(cd "$MW_PROJ" && run_clean marrow sync --offline >/dev/null)
write_nix_flake "v1" "0" "n0"
cp "$NIX_PROJ/flake.nix" "$WORK/flake.nix.base"
write_devenv_files "v1" "0" "n0"
cp "$DV_PROJ/devenv.nix" "$WORK/devenv.nix.base"
(cd "$NIX_PROJ" && run_clean nix develop --command jq --version >/dev/null)
(cd "$DV_PROJ" && run_clean devenv shell -- jq --version >/dev/null && run_clean direnv exec . jq --version >/dev/null)

export BENCH_HOME MARROW_HOME CLEAN_PATH MW_PROJ NIX_PROJ DV_PROJ DIRECT_JQ WORK NIX_BASH SYS_BASH SYS_ZSH

# Scenario 1 scripts
cat > "$CMD_DIR/s1_mw_direct.sh" <<'EOF'
#!/bin/sh
cd "$MW_PROJ" && exec env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow env --synced-only --shell zsh >/dev/null
EOF
cat > "$CMD_DIR/s1_mw_zsh.sh" <<'EOF'
#!/bin/sh
exec env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C "$SYS_ZSH" -f -c 'cd "$1" && eval "$(marrow env --synced-only --shell zsh)" && test "$APP_MODE" = bench' _ "$MW_PROJ"
EOF
cat > "$CMD_DIR/s1_mw_bash.sh" <<'EOF'
#!/bin/sh
exec env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C "$SYS_BASH" --noprofile --norc -c 'cd "$1" && eval "$(marrow env --synced-only --shell bash)" && test "$APP_MODE" = bench' _ "$MW_PROJ"
EOF
cat > "$CMD_DIR/s1_nix_print.sh" <<'EOF'
#!/bin/sh
exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C "$NIX_BASH" --noprofile --norc -c 'cd "$1" && eval "$(nix print-dev-env 2>/dev/null)" && test "$APP_MODE" = bench' _ "$NIX_PROJ"
EOF
cat > "$CMD_DIR/s1_nix_dev.sh" <<'EOF'
#!/bin/sh
cd "$NIX_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C nix develop --command /bin/sh -c 'test "$APP_MODE" = bench'
EOF
cat > "$CMD_DIR/s1_dv_shell.sh" <<'EOF'
#!/bin/sh
cd "$DV_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C devenv shell -- /bin/sh -c 'test "$APP_MODE" = bench'
EOF
cat > "$CMD_DIR/s1_dv_direnv.sh" <<'EOF'
#!/bin/sh
exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C "$SYS_BASH" --noprofile --norc -c 'cd "$1" && eval "$(direnv export bash 2>/dev/null)" && test "$APP_MODE" = bench' _ "$DV_PROJ"
EOF
cat > "$CMD_DIR/s1_base_zsh.sh" <<'EOF'
#!/bin/sh
exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C "$SYS_ZSH" -f -c 'cd "$1" && true' _ "$MW_PROJ"
EOF
cat > "$CMD_DIR/s1_base_bash.sh" <<'EOF'
#!/bin/sh
exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C "$SYS_BASH" --noprofile --norc -c 'cd "$1" && true' _ "$MW_PROJ"
EOF
chmod +x "$CMD_DIR"/s1_*.sh
for f in "$CMD_DIR"/s1_*.sh; do "$f" || { echo "FAILED preflight: $f" >&2; exit 1; }; done

echo "[4/7] Scenario 1: Warm shell entry (nothing changed)..."
hyperfine -N --warmup 3 --runs 21 --export-json "$RES_DIR/enter_unchanged.json" \
  -n "Marrow env (direct CLI)" "$CMD_DIR/s1_mw_direct.sh" \
  -n "Marrow hook (zsh)" "$CMD_DIR/s1_mw_zsh.sh" \
  -n "Marrow hook (bash)" "$CMD_DIR/s1_mw_bash.sh" \
  -n "Nix (print-dev-env + eval)" "$CMD_DIR/s1_nix_print.sh" \
  -n "Nix (nix develop)" "$CMD_DIR/s1_nix_dev.sh" \
  -n "DevEnv (native shell)" "$CMD_DIR/s1_dv_shell.sh" \
  -n "DevEnv + direnv" "$CMD_DIR/s1_dv_direnv.sh" \
  -n "Baseline (zsh only)" "$CMD_DIR/s1_base_zsh.sh" \
  -n "Baseline (bash only)" "$CMD_DIR/s1_base_bash.sh"

echo "[5/7] Scenario 2 & 3: Run one pinned tool (exec) & custom script (lint:check)..."
cat > "$CMD_DIR/s2_mw_jq.sh" <<'EOF'
#!/bin/sh
cd "$MW_PROJ" && exec env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow exec -- jq --version >/dev/null
EOF
cat > "$CMD_DIR/s2_mw_alias.sh" <<'EOF'
#!/bin/sh
cd "$MW_PROJ" && exec env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow exec -- json --version >/dev/null
EOF
cat > "$CMD_DIR/s2_nix_jq.sh" <<'EOF'
#!/bin/sh
cd "$NIX_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C nix develop --command jq --version >/dev/null
EOF
cat > "$CMD_DIR/s2_dv_jq.sh" <<'EOF'
#!/bin/sh
cd "$DV_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C devenv shell -- jq --version >/dev/null
EOF
cat > "$CMD_DIR/s2_direnv_jq.sh" <<'EOF'
#!/bin/sh
cd "$DV_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C direnv exec . jq --version >/dev/null
EOF
cat > "$CMD_DIR/s2_direct_jq.sh" <<'EOF'
#!/bin/sh
exec env -i PATH="$CLEAN_PATH" "$DIRECT_JQ" --version >/dev/null
EOF
cat > "$CMD_DIR/s3_mw_script.sh" <<'EOF'
#!/bin/sh
cd "$MW_PROJ" && exec env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow run lint:check >/dev/null
EOF
cat > "$CMD_DIR/s3_nix_script.sh" <<'EOF'
#!/bin/sh
cd "$NIX_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C nix develop --command lint:check >/dev/null
EOF
cat > "$CMD_DIR/s3_dv_script.sh" <<'EOF'
#!/bin/sh
cd "$DV_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C devenv shell -- lint:check >/dev/null
EOF
cat > "$CMD_DIR/s3_direnv_script.sh" <<'EOF'
#!/bin/sh
cd "$DV_PROJ" && exec env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C direnv exec . lint:check >/dev/null
EOF
chmod +x "$CMD_DIR"/s2_*.sh "$CMD_DIR"/s3_*.sh

hyperfine -N --warmup 3 --runs 21 --export-json "$RES_DIR/exec_tool.json" \
  -n "Marrow exec (jq)" "$CMD_DIR/s2_mw_jq.sh" \
  -n "Marrow exec (alias json)" "$CMD_DIR/s2_mw_alias.sh" \
  -n "Nix develop -c jq" "$CMD_DIR/s2_nix_jq.sh" \
  -n "DevEnv shell -- jq" "$CMD_DIR/s2_dv_jq.sh" \
  -n "DevEnv direnv exec jq" "$CMD_DIR/s2_direnv_jq.sh" \
  -n "Direct binary (baseline)" "$CMD_DIR/s2_direct_jq.sh"

hyperfine -N --warmup 3 --runs 21 --export-json "$RES_DIR/run_script.json" \
  -n "Marrow run lint:check" "$CMD_DIR/s3_mw_script.sh" \
  -n "Nix develop -c lint:check" "$CMD_DIR/s3_nix_script.sh" \
  -n "DevEnv shell -- lint:check" "$CMD_DIR/s3_dv_script.sh" \
  -n "DevEnv direnv exec lint:check" "$CMD_DIR/s3_direnv_script.sh"

echo "[6/7] Scenario 4: Edit a project script + re-sync/re-run..."
cat > "$CMD_DIR/edit_mw.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
n=$(($(cat "$WORK/seq_mw" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/seq_mw"
sed "s/\"v[0-9]*\"/\"v$n\"/" "$WORK/marrow.toml.base" > "$MW_PROJ/marrow.toml"
cd "$MW_PROJ"
env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow sync --offline >/dev/null
out="$(env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow run lint:check)"
case "$out" in *"tag=v$n"*) ;; *) echo "mismatch: $out" >&2; exit 1 ;; esac
EOF
cat > "$CMD_DIR/edit_nix.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
n=$(($(cat "$WORK/seq_nix" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/seq_nix"
sed "s/\"v[0-9]*\"/\"v$n\"/" "$WORK/flake.nix.base" > "$NIX_PROJ/flake.nix"
cd "$NIX_PROJ"
out="$(env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C nix develop --command lint:check)"
case "$out" in *"tag=v$n"*) ;; *) echo "mismatch: $out" >&2; exit 1 ;; esac
EOF
cat > "$CMD_DIR/edit_dv.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
n=$(($(cat "$WORK/seq_dv" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/seq_dv"
sed "s/\"v[0-9]*\"/\"v$n\"/" "$WORK/devenv.nix.base" > "$DV_PROJ/devenv.nix"
cd "$DV_PROJ"
out="$(env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C devenv shell -- lint:check)"
case "$out" in *"tag=v$n"*) ;; *) echo "mismatch: $out" >&2; exit 1 ;; esac
EOF
chmod +x "$CMD_DIR/edit_mw.sh" "$CMD_DIR/edit_nix.sh" "$CMD_DIR/edit_dv.sh"

hyperfine -N --warmup 1 --runs 5 --export-json "$RES_DIR/edit_script.json" \
  -n "Marrow (edit script -> sync -> run)" "$CMD_DIR/edit_mw.sh" \
  -n "Nix (edit flake.nix -> nix develop)" "$CMD_DIR/edit_nix.sh" \
  -n "DevEnv (edit devenv.nix -> devenv shell)" "$CMD_DIR/edit_dv.sh"

echo "[7/7] Scenario 5 & 6: Add one package (fresh nonce) & First setup (warm caches, fresh nonce)..."
cat > "$CMD_DIR/add_mw_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cp "$WORK/marrow.toml.base" "$MW_PROJ/marrow.toml"
cp "$WORK/marrow.lock.base" "$MW_PROJ/marrow.lock"
EOF
cat > "$CMD_DIR/add_mw_run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
n=$(($(cat "$WORK/add_mw" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/add_mw"
sed "s/\"n0\"/\"add$n\"/" "$WORK/marrow.toml.with-extra" > "$MW_PROJ/marrow.toml"
cd "$MW_PROJ"
env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow lock --offline --dangerously-skip-attestation-verification >/dev/null
env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow sync --offline >/dev/null
env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow exec -- hyperfine --version >/dev/null
EOF
cat > "$CMD_DIR/add_nix_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cp "$WORK/flake.nix.base" "$NIX_PROJ/flake.nix"
EOF
cat > "$CMD_DIR/add_nix_run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
n=$(($(cat "$WORK/add_nix" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/add_nix"
sed "s/\"n0\"/\"add$n\"/" "$WORK/flake.nix.with-extra" > "$NIX_PROJ/flake.nix"
cd "$NIX_PROJ"
env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C nix develop --command hyperfine --version >/dev/null
EOF
cat > "$CMD_DIR/add_dv_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cp "$WORK/devenv.nix.base" "$DV_PROJ/devenv.nix"
EOF
cat > "$CMD_DIR/add_dv_run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
n=$(($(cat "$WORK/add_dv" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/add_dv"
sed "s/\"n0\"/\"add$n\"/" "$WORK/devenv.nix.with-extra" > "$DV_PROJ/devenv.nix"
cd "$DV_PROJ"
env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C devenv shell -- hyperfine --version >/dev/null
EOF
chmod +x "$CMD_DIR"/add_*.sh

hyperfine -N --warmup 1 --runs 5 --export-json "$RES_DIR/add_package.json" \
  --prepare "$CMD_DIR/add_mw_prep.sh" -n "Marrow (add hyperfine -> lock+sync -> exec)" "$CMD_DIR/add_mw_run.sh" \
  --prepare "$CMD_DIR/add_nix_prep.sh" -n "Nix (add hyperfine -> nix develop)" "$CMD_DIR/add_nix_run.sh" \
  --prepare "$CMD_DIR/add_dv_prep.sh" -n "DevEnv (add hyperfine -> devenv shell)" "$CMD_DIR/add_dv_run.sh"

cat > "$CMD_DIR/setup_mw_store_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
rm -rf "$MARROW_HOME/envs"
n=$(($(cat "$WORK/setup_mws" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/setup_mws"
sed "s/\"n0\"/\"st$n\"/" "$WORK/marrow.toml.base" > "$MW_PROJ/marrow.toml"
cp "$WORK/marrow.lock.base" "$MW_PROJ/marrow.lock"
EOF
cat > "$CMD_DIR/setup_mw_extract_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
rm -rf "$MARROW_HOME/envs" "$MARROW_HOME/store"
n=$(($(cat "$WORK/setup_mwe" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/setup_mwe"
sed "s/\"n0\"/\"ex$n\"/" "$WORK/marrow.toml.base" > "$MW_PROJ/marrow.toml"
cp "$WORK/marrow.lock.base" "$MW_PROJ/marrow.lock"
EOF
cat > "$CMD_DIR/setup_mw_run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$MW_PROJ"
env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow sync --offline >/dev/null
env -i HOME="$BENCH_HOME" MARROW_HOME="$MARROW_HOME" PATH="$CLEAN_PATH" LC_ALL=C marrow exec -- jq --version >/dev/null
EOF
cat > "$CMD_DIR/setup_nix_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
rm -rf "$BENCH_HOME/.cache/nix/eval-cache-v5" "$BENCH_HOME/.cache/nix/eval-cache-v6"
n=$(($(cat "$WORK/setup_nix" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/setup_nix"
sed "s/\"n0\"/\"nx$n\"/" "$WORK/flake.nix.base" > "$NIX_PROJ/flake.nix"
EOF
cat > "$CMD_DIR/setup_nix_run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$NIX_PROJ"
env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C nix develop --command jq --version >/dev/null
EOF
cat > "$CMD_DIR/setup_dv_prep.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
rm -rf "$DV_PROJ/.devenv" "$DV_PROJ/.direnv"
n=$(($(cat "$WORK/setup_dv" 2>/dev/null || echo 0) + 1)); echo "$n" > "$WORK/setup_dv"
sed "s/\"n0\"/\"dv$n\"/" "$WORK/devenv.nix.base" > "$DV_PROJ/devenv.nix"
EOF
cat > "$CMD_DIR/setup_dv_run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$DV_PROJ"
env -i HOME="$BENCH_HOME" PATH="$CLEAN_PATH" LC_ALL=C devenv shell -- jq --version >/dev/null
EOF
chmod +x "$CMD_DIR"/setup_*.sh

hyperfine -N --warmup 1 --runs 5 --export-json "$RES_DIR/first_setup.json" \
  --prepare "$CMD_DIR/setup_mw_store_prep.sh" -n "Marrow (store warm, new env)" "$CMD_DIR/setup_mw_run.sh" \
  --prepare "$CMD_DIR/setup_mw_extract_prep.sh" -n "Marrow (re-extract from blobs)" "$CMD_DIR/setup_mw_run.sh" \
  --prepare "$CMD_DIR/setup_nix_prep.sh" -n "Nix (store warm, cold eval cache)" "$CMD_DIR/setup_nix_run.sh" \
  --prepare "$CMD_DIR/setup_dv_prep.sh" -n "DevEnv (store warm, fresh .devenv)" "$CMD_DIR/setup_dv_run.sh"

LOAD_AFTER="$(read_loadavg)"
cat > "$OUT_DIR/meta.json" <<EOF
{
  "system": "$NIX_SYSTEM",
  "marrow_version": "$("$MARROW_BIN" --version)",
  "nix_version": "$(nix --version)",
  "devenv_version": "$(devenv version)",
  "direnv_version": "$(direnv --version)",
  "hyperfine_version": "$(hyperfine --version)",
  "loadavg_before": "$LOAD_BEFORE",
  "loadavg_after": "$LOAD_AFTER"
}
EOF
echo "Benchmark results saved to $OUT_DIR"
