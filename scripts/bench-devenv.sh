#!/bin/sh
# Measure Marrow against DevEnv on two equivalent scratch projects.
#
# Local use only: the script refuses to run in CI. It needs the network once,
# to fill both download caches, and 15 to 35 minutes depending on machine load.
#
# Everything it creates lives in one scratch directory that is removed on exit,
# including a private HOME, so the caller's DevEnv, direnv, Nix and Marrow state
# stay as they were. The Nix store keeps the store paths the DevEnv project
# needs; the script never garbage-collects it.
set -eu

usage() {
  cat <<'USAGE'
Measure Marrow against DevEnv on two equivalent scratch projects.

Usage:
  scripts/bench-devenv.sh [options]

Options:
  --out-dir <dir>         Where to write devenv-compare.json and devenv-compare.md
                          (default: target/bench-devenv)
  --marrow-bin <path>     Use this Marrow binary instead of building a release one
  --catalog <dir>         Package catalog for --marrow-bin (default: ./packages)
  --scenarios <a,b,...>   Only run these scenarios (default: all)
  --warm-runs <n>         Measured runs per contender, warm scenarios (default: 21)
  --warm-warmups <n>      Warmup runs per contender, warm scenarios (default: 3)
  --setup-runs <n>        Measured runs per contender, setup scenarios (default: 5)
  --setup-warmups <n>     Warmup runs per contender, setup scenarios (default: 1)
  --spread-pct <pct>      Rerun a scenario when a Marrow or DevEnv standard deviation
                          exceeds this share of its median (default: 25)
  --warm-attempts <n>     Most attempts at a warm scenario (default: 3)
  --setup-attempts <n>    Most attempts at a setup scenario (default: 2)
  --command-timeout <s>   Timeout for every external command (default: 1800)
  --keep                  Keep the scratch directory and print its path
  -h, --help              Show this help

Scenarios:
  first_setup              fresh clone, download caches warm, no project state
  enter_unchanged          enter the project when nothing changed (the cd case)
  exec_tool                run one tool once from outside an activated shell
  run_script               run the declared script
  enter_after_source_edit  re-enter after editing an unrelated source file
  enter_after_add_package  re-enter after adding one package to the manifest

Requires on PATH: devenv, direnv, nix, hyperfine, jq, git, bash, and blood
(unless --marrow-bin is given).
USAGE
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

log() {
  printf '[bench-devenv] %s\n' "$*" >&2
}

# --- pins -------------------------------------------------------------------
# DevEnv resolves tool versions from this nixpkgs revision; the Marrow manifest
# pins the versions that revision provides. Change both together.
nixpkgs_rev="b85fb0e0ef73cf33bd9411b5cb0329e107265c8d"
git_hooks_rev="98ad280009bf252197b1ea9f47830b1792c48659"
pin_jq="1.8.2"
pin_ripgrep="16.0.0"
pin_fd="10.5.2"
pin_node="24.22.3"
pin_pnpm="12.9.0"
pin_shellcheck="0.11.0"
# The package added by enter_after_add_package. It must exist in both catalogs.
extra_pkg="hyperfine"
extra_version="2.0.0"

# --- options ----------------------------------------------------------------
out_dir=""
marrow_bin=""
catalog_dir=""
scenario_filter=""
warm_runs=21
warm_warmups=3
setup_runs=5
setup_warmups=1
spread_pct=25
warm_attempts=3
setup_attempts=2
command_timeout=1800
keep=false

while [ $# -gt 0 ]; do
  case "$1" in
    --out-dir) out_dir="${2:-}"; shift 2 ;;
    --marrow-bin) marrow_bin="${2:-}"; shift 2 ;;
    --catalog) catalog_dir="${2:-}"; shift 2 ;;
    --scenarios) scenario_filter="${2:-}"; shift 2 ;;
    --warm-runs) warm_runs="${2:-}"; shift 2 ;;
    --warm-warmups) warm_warmups="${2:-}"; shift 2 ;;
    --setup-runs) setup_runs="${2:-}"; shift 2 ;;
    --setup-warmups) setup_warmups="${2:-}"; shift 2 ;;
    --spread-pct) spread_pct="${2:-}"; shift 2 ;;
    --warm-attempts) warm_attempts="${2:-}"; shift 2 ;;
    --setup-attempts) setup_attempts="${2:-}"; shift 2 ;;
    --command-timeout) command_timeout="${2:-}"; shift 2 ;;
    --keep) keep=true; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown option '$1'" ;;
  esac
done

for number in "$warm_runs" "$warm_warmups" "$setup_runs" "$setup_warmups" \
  "$spread_pct" "$warm_attempts" "$setup_attempts" "$command_timeout"; do
  case "$number" in
    '' | *[!0-9]*) die "expected a whole number, got '$number'" ;;
  esac
done
[ "$warm_runs" -ge 1 ] && [ "$setup_runs" -ge 1 ] || die "run counts must be at least 1"
[ "$warm_attempts" -ge 1 ] && [ "$setup_attempts" -ge 1 ] || die "attempt counts must be at least 1"

if [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
  die "this comparison is a local measurement and must not run in CI"
fi

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
[ -n "$out_dir" ] || out_dir="$repo_root/target/bench-devenv"
[ -n "$catalog_dir" ] || catalog_dir="$repo_root/packages"
[ -d "$catalog_dir" ] || die "package catalog not found: $catalog_dir"

# --- host tools -------------------------------------------------------------
host_tool() {
  command -v "$1" 2>/dev/null || die "required tool '$1' not found on PATH"
}

devenv_bin="$(host_tool devenv)"
direnv_bin="$(host_tool direnv)"
nix_bin="$(host_tool nix)"
hyperfine_bin="$(host_tool hyperfine)"
jq_bin="$(host_tool jq)"
git_bin="$(host_tool git)"
bash_bin="$(host_tool bash)"
timeout_bin="$(command -v timeout 2>/dev/null || true)"

scenario_enabled() {
  [ -z "$scenario_filter" ] && return 0
  case ",$scenario_filter," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

# --- scratch directory ------------------------------------------------------
work="$(mktemp -d "${TMPDIR:-/tmp}/marrow-devenv-bench-XXXXXX")"
work="$(cd "$work" && pwd -P)"
case "$work" in
  *[!A-Za-z0-9/._-]*) rmdir "$work"; die "scratch path must not contain spaces or shell metacharacters: $work" ;;
esac

bench_home="$work/home"
marrow_home="$work/marrow-home"
mw_proj="$work/marrow-project"
dv_proj="$work/devenv-project"
cmd_dir="$work/cmd"
host_bin="$work/hostbin"
results_dir="$work/results"
logs_dir="$work/logs"
clean_path="$host_bin:/usr/bin:/bin"
devenv_runtime_dir=""

note_devenv_runtime_dir() {
  # DevEnv keeps a per-project runtime directory outside the project.
  if [ -L "$dv_proj/.devenv/run" ]; then
    devenv_runtime_dir="$(readlink "$dv_proj/.devenv/run" 2>/dev/null || true)"
  fi
}

remove_devenv_runtime_dir() {
  case "$(basename "${devenv_runtime_dir:-none}")" in
    devenv-*) [ ! -d "$devenv_runtime_dir" ] || rm -rf "$devenv_runtime_dir" ;;
  esac
}

cleanup() {
  status=$?
  trap - EXIT INT TERM
  note_devenv_runtime_dir
  if [ "$keep" = true ]; then
    log "kept scratch directory: $work"
  else
    remove_devenv_runtime_dir
    chmod -R u+w "$work" 2>/dev/null || true
    rm -rf "$work"
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$bench_home" "$marrow_home" "$mw_proj/src" "$dv_proj/src" "$cmd_dir" \
  "$host_bin" "$results_dir" "$logs_dir" "$work/dist/bin" "$work/locks" "$out_dir"
out_dir="$(cd "$out_dir" && pwd -P)"

# Every measured and unmeasured child runs with this environment and nothing
# else, so neither side can see the caller's shell state.
run_clean() {
  if [ -n "$timeout_bin" ]; then
    "$timeout_bin" "$command_timeout" env -i HOME="$bench_home" MARROW_HOME="$marrow_home" \
      PATH="$clean_path" LC_ALL=C TERM=dumb "$@"
  else
    env -i HOME="$bench_home" MARROW_HOME="$marrow_home" PATH="$clean_path" LC_ALL=C TERM=dumb "$@"
  fi
}

# quiet <log-name> <dir> <command...>: run an unmeasured step, show its log on failure.
quiet() {
  q_log="$logs_dir/$1.log"
  q_dir=$2
  shift 2
  if ! (cd "$q_dir" && run_clean "$@") >"$q_log" 2>&1; then
    tail -n 40 "$q_log" >&2
    die "step failed in $q_dir: $*"
  fi
}

load_now() {
  uptime | sed -e 's/.*load average[s]*: *//' -e 's/,//g' | awk '{ print $1 }'
}

# --- Marrow binary ----------------------------------------------------------
blood_version="not used (prebuilt binary)"
if [ -n "$marrow_bin" ]; then
  [ -x "$marrow_bin" ] || die "--marrow-bin is not executable: $marrow_bin"
  cp "$marrow_bin" "$work/dist/bin/marrow"
else
  if ! command -v blood >/dev/null 2>&1; then
    [ -x "$HOME/.blood/bin/blood" ] || die "blood compiler not found on PATH or at $HOME/.blood/bin/blood"
    PATH="$HOME/.blood/bin:$PATH"
    export PATH
  fi
  expected_toolchain="$(awk -F'"' '/^[[:space:]]*toolchain:[[:space:]]*"/ { print $2; exit }' "$repo_root/workspace.blood")"
  blood_version="$(blood --version)"
  case "$blood_version" in
    "blood $expected_toolchain"*) ;;
    *) die "Blood version mismatch: workspace.blood pins '$expected_toolchain', found '$blood_version'" ;;
  esac
  log "building the Marrow release binary (BLOOD_JOBS=1)"
  if ! (cd "$repo_root" && BLOOD_JOBS=1 blood build marrow.main --release -o "$work/dist/bin/marrow") \
    >"$logs_dir/build.log" 2>&1; then
    tail -n 40 "$logs_dir/build.log" >&2
    die "building the Marrow release binary failed"
  fi
fi
# The catalog sits one level above the binary, where Marrow looks for it.
cp -R "$catalog_dir" "$work/dist/packages"

ln -s "$work/dist/bin/marrow" "$host_bin/marrow"
ln -s "$devenv_bin" "$host_bin/devenv"
ln -s "$direnv_bin" "$host_bin/direnv"
ln -s "$nix_bin" "$host_bin/nix"
[ -x /usr/bin/git ] || [ -x /bin/git ] || ln -s "$git_bin" "$host_bin/git"
[ -x /usr/bin/bash ] || [ -x /bin/bash ] || ln -s "$bash_bin" "$host_bin/bash"
clean_bash="$(PATH="$clean_path" command -v bash)"

# --- the two projects -------------------------------------------------------
run_id="$(date -u +%Y%m%d%H%M%S)-$$"
run_greeting="hello-$run_id"

# write_marrow_manifest <greeting> <base|plus>
write_marrow_manifest() {
  {
    cat <<EOF
[project]
name = "bench-compare"
description = "Marrow side of the DevEnv comparison"

[isolation]
mode = "overlay"
restore = true

[packages]
jq = "$pin_jq"
ripgrep = "$pin_ripgrep"
fd = "$pin_fd"
nodejs_24 = "$pin_node"
pnpm = "$pin_pnpm"
shellcheck = "$pin_shellcheck"
EOF
    [ "$2" != plus ] || printf '%s = "%s"\n' "$extra_pkg" "$extra_version"
    cat <<EOF

[env]
BENCH_GREETING = "$1"

[scripts]
greet = "jq -rn --arg greeting \"\$BENCH_GREETING\" '\$greeting'"

[hooks]
"pre-commit" = "shellcheck src/app.sh"
EOF
  } >"$mw_proj/marrow.toml"
}

# write_devenv_manifest <greeting> <base|plus>
write_devenv_manifest() {
  wd_extra=""
  [ "$2" != plus ] || wd_extra="
    pkgs.$extra_pkg"
  cat >"$dv_proj/devenv.nix" <<EOF
{ pkgs, ... }:

{
  env.BENCH_GREETING = "$1";

  packages = [
    pkgs.jq
    pkgs.ripgrep
    pkgs.fd
    pkgs.nodejs_24
    pkgs.pnpm
    pkgs.shellcheck$wd_extra
  ];

  scripts.greet.exec = ''
    jq -rn --arg greeting "\$BENCH_GREETING" '\$greeting'
  '';

  git-hooks.hooks.shellcheck.enable = true;
}
EOF
}

write_source_file() {
  printf '#!/bin/sh\necho "source file"\n' >"$1/src/app.sh"
}

create_projects() {
  write_marrow_manifest "$run_greeting" base
  write_source_file "$mw_proj"
  (cd "$mw_proj" && run_clean git init -q .)

  write_devenv_manifest "$run_greeting" base
  write_source_file "$dv_proj"
  cat >"$dv_proj/devenv.yaml" <<EOF
inputs:
  nixpkgs:
    url: github:cachix/devenv-nixpkgs/$nixpkgs_rev
  git-hooks:
    url: github:cachix/git-hooks.nix/$git_hooks_rev
EOF
  # The .envrc DevEnv documents for its direnv integration.
  cat >"$dv_proj/.envrc" <<'EOF'
#!/usr/bin/env bash

eval "$(devenv direnvrc)"

use devenv
EOF
  printf '%s\n' '.devenv*' 'devenv.local.nix' 'devenv.local.yaml' '.direnv' '.pre-commit-config.yaml' \
    >"$dv_proj/.gitignore"
  (cd "$dv_proj" && run_clean git init -q .)
}

# --- measured commands ------------------------------------------------------
# Shell-entry paths need a shell to apply the result, so they are measured as
# tiny bash scripts. The baseline script does the same work with no tool.
write_command() {
  wc_file="$cmd_dir/$1"
  {
    printf '#!%s\n' "$2"
    cat
  } >"$wc_file"
  chmod +x "$wc_file"
}

write_commands() {
  write_command enter-marrow "$clean_bash" <<'EOF'
eval "$(marrow env --synced-only --shell bash)"
[ -n "${MARROW_ACTIVE_ENV:-}" ] || exit 3
printf '%s\n' "${BENCH_GREETING:-}"
EOF
  # DevEnv's own hook: check trust, then start `devenv shell` for the project.
  write_command enter-devenv "$clean_bash" <<'EOF'
project_dir="$(devenv hook-should-activate)" || exit 3
[ -n "$project_dir" ] || exit 3
exec devenv shell -- printenv BENCH_GREETING
EOF
  write_command enter-direnv "$clean_bash" <<'EOF'
eval "$(direnv export bash 2>/dev/null)"
[ -n "${DEVENV_ROOT:-}" ] || exit 3
printf '%s\n' "${BENCH_GREETING:-}"
EOF
  write_command enter-baseline "$clean_bash" <<'EOF'
eval "$(true)"
printf '%s\n' baseline
EOF
  write_command setup-marrow /bin/sh <<'EOF'
set -e
marrow sync >/dev/null
marrow hooks install >/dev/null
exec marrow exec -- jq --version
EOF
  write_command add-marrow "$clean_bash" <<EOF
marrow sync >/dev/null || exit 3
eval "\$(marrow env --synced-only --shell bash)"
[ -n "\${MARROW_ACTIVE_ENV:-}" ] || exit 3
exec $extra_pkg --version
EOF
  write_command add-devenv "$clean_bash" <<EOF
project_dir="\$(devenv hook-should-activate)" || exit 3
[ -n "\$project_dir" ] || exit 3
exec devenv shell -- $extra_pkg --version
EOF
  write_command add-direnv "$clean_bash" <<EOF
eval "\$(direnv export bash 2>/dev/null)"
[ -n "\${DEVENV_ROOT:-}" ] || exit 3
exec $extra_pkg --version
EOF
  # Prints what each side resolved, for the version and path checks.
  write_command probe /bin/sh <<'EOF'
printf 'version.jq=%s\n' "$(jq --version | sed 's/^jq-//')"
printf 'version.ripgrep=%s\n' "$(rg --version | sed -n '1s/^ripgrep \([^ ]*\).*/\1/p')"
printf 'version.fd=%s\n' "$(fd --version | sed 's/^fd //')"
printf 'version.node=%s\n' "$(node --version | sed 's/^v//')"
printf 'version.npm=%s\n' "$(npm --version)"
printf 'version.pnpm=%s\n' "$(pnpm --version)"
printf 'version.shellcheck=%s\n' "$(shellcheck --version | sed -n 's/^version: //p')"
for tool in jq rg fd node npm pnpm shellcheck greet; do
  printf 'path.%s=%s\n' "$tool" "$(command -v "$tool")"
done
printf 'env.BENCH_GREETING=%s\n' "${BENCH_GREETING:-}"
EOF
}

baseline_tool=""

# contender_cmd <scenario> <contender>: the command hyperfine runs (no shell).
contender_cmd() {
  case "$1:$2" in
    first_setup:marrow | first_setup:marrow_store_warm) printf '%s\n' "$cmd_dir/setup-marrow" ;;
    first_setup:devenv) printf '%s\n' "devenv shell -- jq --version" ;;
    enter_unchanged:marrow | enter_after_source_edit:marrow) printf '%s\n' "$cmd_dir/enter-marrow" ;;
    enter_unchanged:devenv | enter_after_source_edit:devenv) printf '%s\n' "$cmd_dir/enter-devenv" ;;
    enter_unchanged:devenv_direnv | enter_after_source_edit:devenv_direnv) printf '%s\n' "$cmd_dir/enter-direnv" ;;
    enter_unchanged:baseline | enter_after_source_edit:baseline) printf '%s\n' "$cmd_dir/enter-baseline" ;;
    exec_tool:marrow) printf '%s\n' "marrow exec -- jq --version" ;;
    exec_tool:devenv) printf '%s\n' "devenv shell -- jq --version" ;;
    exec_tool:devenv_direnv) printf '%s\n' "direnv exec . jq --version" ;;
    exec_tool:baseline) printf '%s\n' "$baseline_tool --version" ;;
    run_script:marrow) printf '%s\n' "marrow run greet" ;;
    run_script:devenv) printf '%s\n' "devenv shell -- greet" ;;
    run_script:devenv_direnv) printf '%s\n' "direnv exec . greet" ;;
    enter_after_add_package:marrow) printf '%s\n' "$cmd_dir/add-marrow" ;;
    enter_after_add_package:devenv) printf '%s\n' "$cmd_dir/add-devenv" ;;
    enter_after_add_package:devenv_direnv) printf '%s\n' "$cmd_dir/add-direnv" ;;
    *) die "no command for scenario '$1' contender '$2'" ;;
  esac
}

# contender_display <scenario> <contender>: the same command as a person types it.
contender_display() {
  case "$1:$2" in
    first_setup:marrow | first_setup:marrow_store_warm)
      printf '%s\n' "marrow sync && marrow hooks install && marrow exec -- jq --version" ;;
    enter_unchanged:marrow | enter_after_source_edit:marrow)
      printf '%s\n' "eval \"\$(marrow env --synced-only --shell bash)\"" ;;
    enter_unchanged:devenv | enter_after_source_edit:devenv)
      printf '%s\n' "devenv hook-should-activate && devenv shell -- printenv BENCH_GREETING" ;;
    enter_unchanged:devenv_direnv | enter_after_source_edit:devenv_direnv)
      printf '%s\n' "eval \"\$(direnv export bash)\"" ;;
    enter_unchanged:baseline | enter_after_source_edit:baseline)
      printf '%s\n' "eval \"\$(true)\"" ;;
    exec_tool:baseline) printf '%s\n' "<env>/bin/jq --version" ;;
    enter_after_add_package:marrow)
      printf '%s\n' "marrow sync && eval \"\$(marrow env --synced-only --shell bash)\" && $extra_pkg --version" ;;
    enter_after_add_package:devenv)
      printf '%s\n' "devenv hook-should-activate && devenv shell -- $extra_pkg --version" ;;
    enter_after_add_package:devenv_direnv)
      printf '%s\n' "eval \"\$(direnv export bash)\" && $extra_pkg --version" ;;
    *) contender_cmd "$1" "$2" ;;
  esac
}

contender_cwd() {
  case "$1" in
    marrow | marrow_store_warm | baseline) printf '%s\n' "$mw_proj" ;;
    *) printf '%s\n' "$dv_proj" ;;
  esac
}

contender_side() {
  case "$1" in
    marrow | marrow_store_warm) printf 'marrow\n' ;;
    devenv | devenv_direnv) printf 'devenv\n' ;;
    *) printf 'baseline\n' ;;
  esac
}

contender_label() {
  case "$1:$2" in
    first_setup:marrow) printf 'Marrow, packages re-extracted from cached downloads\n' ;;
    first_setup:marrow_store_warm) printf 'Marrow, packages already extracted\n' ;;
    first_setup:devenv) printf 'DevEnv, store paths already in the Nix store\n' ;;
    exec_tool:marrow) printf "Marrow \`marrow exec\`\n" ;;
    exec_tool:devenv) printf "DevEnv \`devenv shell --\`\n" ;;
    exec_tool:devenv_direnv) printf "DevEnv \`direnv exec\`\n" ;;
    exec_tool:baseline) printf 'Baseline: the tool itself\n' ;;
    run_script:marrow) printf "Marrow \`marrow run\`\n" ;;
    run_script:devenv) printf "DevEnv \`devenv shell --\`\n" ;;
    run_script:devenv_direnv) printf "DevEnv \`direnv exec\`\n" ;;
    enter_after_add_package:marrow) printf "Marrow \`marrow sync\` then hook\n" ;;
    *:marrow) printf 'Marrow hook\n' ;;
    *:devenv) printf 'DevEnv native hook\n' ;;
    *:devenv_direnv) printf 'DevEnv direnv\n' ;;
    *:baseline) printf 'Baseline: bash with no tool\n' ;;
    *) printf '%s\n' "$2" ;;
  esac
}

# contender_expect <scenario> <contender> <greeting>: the stdout each run must print.
contender_expect() {
  case "$1:$2" in
    first_setup:* | exec_tool:*) printf 'jq-%s\n' "$pin_jq" ;;
    enter_after_add_package:*) printf '%s %s\n' "$extra_pkg" "$extra_version" ;;
    *:baseline) printf 'baseline\n' ;;
    *) printf '%s\n' "$3" ;;
  esac
}

remove_devenv_state() {
  note_devenv_runtime_dir
  remove_devenv_runtime_dir
  rm -rf "$dv_proj/.devenv" "$dv_proj/.direnv" "$dv_proj/.pre-commit-config.yaml" \
    "$dv_proj/.git/hooks/pre-commit"
}

remove_extra_package_from_marrow_store() {
  for extra_dir in "$marrow_home/store/$extra_pkg"-*; do
    [ ! -e "$extra_dir" ] || rm -rf "$extra_dir"
  done
}

edit_counter=0

# prepare_sample <scenario> <contender> <greeting>: unmeasured work before one run.
prepare_sample() {
  case "$1:$2" in
    first_setup:marrow)
      write_marrow_manifest "$3" base
      cp "$work/locks/marrow.lock" "$mw_proj/marrow.lock"
      rm -rf "$marrow_home/store" "$marrow_home/envs" "$mw_proj/.git/hooks/pre-commit"
      ;;
    first_setup:marrow_store_warm)
      write_marrow_manifest "$3" base
      cp "$work/locks/marrow.lock" "$mw_proj/marrow.lock"
      rm -rf "$marrow_home/envs" "$mw_proj/.git/hooks/pre-commit"
      ;;
    first_setup:devenv)
      write_devenv_manifest "$3" base
      remove_devenv_state
      ;;
    enter_after_source_edit:*)
      edit_counter=$((edit_counter + 1))
      printf '# edit %s\n' "$edit_counter" >>"$mw_proj/src/app.sh"
      printf '# edit %s\n' "$edit_counter" >>"$dv_proj/src/app.sh"
      ;;
    enter_after_add_package:marrow)
      write_marrow_manifest "$3" base
      cp "$work/locks/marrow.lock" "$mw_proj/marrow.lock"
      rm -rf "$marrow_home/envs"
      quiet prepare-marrow "$mw_proj" marrow sync
      remove_extra_package_from_marrow_store
      write_marrow_manifest "$3" plus
      ;;
    enter_after_add_package:devenv)
      write_devenv_manifest "$3" base
      quiet prepare-devenv "$dv_proj" devenv shell -- true
      write_devenv_manifest "$3" plus
      ;;
    enter_after_add_package:devenv_direnv)
      write_devenv_manifest "$3" base
      quiet prepare-direnv "$dv_proj" "$cmd_dir/enter-direnv"
      write_devenv_manifest "$3" plus
      ;;
  esac
}

# sample_greeting <scenario> <attempt> <iteration> <contender>
# Scenarios that rebuild the environment use a value no earlier run has seen,
# so neither side can reuse an environment built for a previous iteration.
sample_greeting() {
  case "$1" in
    first_setup) printf 'hello-%s-setup-%s-%s-%s\n' "$run_id" "$2" "$3" "$4" ;;
    enter_after_add_package) printf 'hello-%s-add-%s-%s-%s\n' "$run_id" "$2" "$3" "$4" ;;
    *) printf '%s\n' "$run_greeting" ;;
  esac
}

# sample <scenario> <attempt-dir> <attempt> <iteration> <contender> <yes|no>
sample() {
  s_greeting="$(sample_greeting "$1" "$3" "$4" "$5")"
  prepare_sample "$1" "$5" "$s_greeting"
  s_cmd="$(contender_cmd "$1" "$5")"
  s_cwd="$(contender_cwd "$5")"
  s_expect="$(contender_expect "$1" "$5" "$s_greeting")"
  rm -f "$work/sample.json" "$work/sample.out"
  if ! (cd "$s_cwd" && run_clean "$hyperfine_bin" -N --runs 1 \
    --export-json "$work/sample.json" --output "$work/sample.out" "$s_cmd") \
    >"$logs_dir/hyperfine.log" 2>&1; then
    tail -n 20 "$logs_dir/hyperfine.log" >&2
    (cd "$s_cwd" && run_clean sh -c "$s_cmd") >&2 || true
    die "scenario '$1', contender '$5': measured command failed: $s_cmd"
  fi
  s_got="$(cat "$work/sample.out")"
  [ "$s_got" = "$s_expect" ] ||
    die "scenario '$1', contender '$5': printed '$s_got', expected '$s_expect'"
  if [ "$6" = yes ]; then
    # hyperfine 2 reports per-run measurements; hyperfine 1 reports `times`.
    "$jq_bin" -r '.results[0] | (.measurements[0].time_wall_clock.value? // .times[0]) * 1000' \
      "$work/sample.json" >>"$2/$5.wall"
    "$jq_bin" -r '.results[0] | (.measurements[0].time_cpu.value? // ((.user // 0) + (.system // 0))) * 1000' \
      "$work/sample.json" >>"$2/$5.cpu"
  fi
}

# pick <index> <words...>: print the word at a zero-based index.
pick() {
  shift "$(($1 + 1))"
  printf '%s\n' "$1"
}

write_jq_programs() {
  cat >"$work/contender.jq" <<'EOF'
def stats:
  sort as $s | ($s | length) as $n | ($s | add / $n) as $mean
  | {
      n: $n,
      median_ms: (if $n % 2 == 1 then $s[($n - 1) / 2] else ($s[$n / 2 - 1] + $s[$n / 2]) / 2 end),
      min_ms: $s[0],
      p95_ms: $s[(($n * 0.95) | ceil) - 1],
      mean_ms: $mean,
      stddev_ms: (if $n > 1 then (($s | map((. - $mean) * (. - $mean)) | add) / ($n - 1) | sqrt) else 0 end),
      max_ms: $s[$n - 1]
    }
  | .spread_pct = (if .median_ms > 0 then .stddev_ms / .median_ms * 100 else 0 end);
{
  id: $id,
  side: $side,
  label: $label,
  command: $command,
  wall: ($wall | stats),
  cpu_median_ms: ($cpu | sort | .[((length - 1) / 2) | floor]),
  samples_ms: $wall
}
EOF
  cat >"$work/attempt.jq" <<'EOF'
{
  load_before: ($before | tonumber),
  load_after: ($after | tonumber),
  widest_spread_pct: (map(select(.side != "baseline") | .wall.spread_pct) | max),
  contenders: .
}
EOF
  cat >"$work/scenario.jq" <<'EOF'
{
  id: $id,
  title: $title,
  class: $class,
  runs: $runs,
  warmups: $warmups,
  selected: (to_entries | min_by(.value.widest_spread_pct) | .key),
  attempts: .
}
EOF
  cat >"$work/version.jq" <<'EOF'
{ tool: $tool, marrow: $marrow, devenv: $devenv, match: ($marrow == $devenv) }
EOF
  cat >"$work/wide.jq" <<'EOF'
.widest_spread_pct > $limit
EOF
  cat >"$work/disk.jq" <<'EOF'
{
  marrow: {
    project_files_bytes: $mw_files,
    env_bytes: $mw_env,
    store_bytes: $mw_store,
    store_entries: $mw_entries,
    blobs_bytes: $mw_blobs
  },
  devenv: {
    project_files_bytes: $dv_files,
    project_state_bytes: $dv_state,
    profile_bytes: $profile.bytes,
    profile_paths: $profile.paths,
    closure_bytes: $closure.bytes,
    closure_paths: $closure.paths,
    cache_bytes: $dv_cache
  }
}
EOF
  cat >"$work/report.jq" <<'EOF'
{
  schema_version: 1,
  generated_at: $generated_at,
  machine: { cpu: $cpu, logical_cpus: $logical_cpus, memory_bytes: $memory_bytes, kernel: $kernel, arch: $arch },
  tools: {
    marrow: $marrow, marrow_commit: $marrow_commit, blood: $blood, devenv: $devenv,
    nix: $nix, direnv: $direnv, hyperfine: $hyperfine, bash: $bash
  },
  pins: { devenv_nixpkgs_rev: $nixpkgs_rev, git_hooks_rev: $git_hooks_rev },
  method: {
    warm_runs: $warm_runs, warm_warmups: $warm_warmups,
    setup_runs: $setup_runs, setup_warmups: $setup_warmups,
    rerun_when_spread_pct_over: $spread_pct
  },
  versions: $versions,
  priming: {
    note: "one network-bound run per side; not comparable between the sides",
    marrow_cold_sync_ms: $marrow_cold_ms,
    devenv_first_shell_ms: $devenv_first_ms
  },
  scenarios: $scenarios,
  disk: $disk[0]
}
EOF
  cat >"$work/render.jq" <<'EOF'
def ms:
  if . >= 100 then (round | tostring)
  elif . >= 10 then ((. * 10 | round) / 10 | tostring)
  else ((. * 100 | round) / 100 | tostring) end;
def mib: ((. / 1048576 * 10 | round) / 10 | tostring) + " MiB";
def kib: ((. / 1024 * 10 | round) / 10 | tostring) + " KiB";
def ratio($base):
  if $base == null or $base == 0 then "n/a"
  else (. / $base) as $r
    | if $r >= 10 then ($r | round | tostring) + "x"
      else (($r * 100 | round) / 100 | tostring) + "x" end
  end;
"# Marrow and DevEnv, measured",
"",
"Generated \(.generated_at) by `scripts/bench-devenv.sh`.",
"",
"## Machine",
"",
"| | |",
"| --- | --- |",
"| CPU | \(.machine.cpu), \(.machine.logical_cpus) logical CPUs |",
"| Memory | \(.machine.memory_bytes | mib) |",
"| Kernel | \(.machine.kernel) (\(.machine.arch)) |",
"| Marrow | \(.tools.marrow) at `\(.tools.marrow_commit)`, built with \(.tools.blood) |",
"| DevEnv | \(.tools.devenv) |",
"| Nix | \(.tools.nix) |",
"| direnv | \(.tools.direnv) |",
"| hyperfine | \(.tools.hyperfine) |",
"| bash | \(.tools.bash) |",
"",
"## Resolved versions",
"",
"| Tool | Marrow | DevEnv | Same |",
"| --- | --- | --- | --- |",
(.versions[] | "| \(.tool) | \(.marrow) | \(.devenv) | \(if .match then "yes" else "**no**" end) |"),
"",
"## Timings",
"",
"Milliseconds of wall time. `vs Marrow` is the ratio of medians within a scenario.",
"`CPU` is the median user plus system time. Load is the 1 minute load average.",
"",
"| Scenario | Contender | Runs | Median | Min | p95 | Std dev | CPU | vs Marrow | Load before, after | Attempts |",
"| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: |",
(.scenarios[]
  | . as $sc
  | .attempts[.selected] as $a
  | ($a.contenders | map(select(.id == "marrow")) | .[0].wall.median_ms) as $base
  | $a.contenders[]
  | "| \($sc.title) | \(.label) | \(.wall.n) | \(.wall.median_ms | ms) | \(.wall.min_ms | ms) | \(.wall.p95_ms | ms) | \(.wall.stddev_ms | ms) | \(.cpu_median_ms | ms) | \(.wall.median_ms | ratio($base)) | \($a.load_before), \($a.load_after) | \($sc.attempts | length) |"),
"",
"## Disk",
"",
"| What | Marrow | DevEnv |",
"| --- | ---: | ---: |",
"| Manifest and lock files in the project | \(.disk.marrow.project_files_bytes | kib) | \(.disk.devenv.project_files_bytes | kib) |",
"| Other per-project state | \(.disk.marrow.env_bytes | kib) (`envs/<env-key>`) | \(.disk.devenv.project_state_bytes | kib) (`.devenv`, `.direnv`) |",
"| Installed tools | \(.disk.marrow.store_bytes | mib) (\(.disk.marrow.store_entries) store directories) | \(.disk.devenv.profile_bytes | mib) (\(.disk.devenv.profile_paths) Nix store paths) |",
"| Shell build environment | none | \(.disk.devenv.closure_bytes - .disk.devenv.profile_bytes | mib) (\(.disk.devenv.closure_paths - .disk.devenv.profile_paths) more Nix store paths) |",
"| Download cache | \(.disk.marrow.blobs_bytes | mib) (`blobs/`) | \(.disk.devenv.cache_bytes | mib) (`~/.cache/nix`) |",
"",
"## Priming",
"",
"One run per side, network-bound, not comparable between the sides:",
"Marrow \(.priming.marrow_cold_sync_ms | ms) ms to download and install into an empty store;",
"DevEnv \(.priming.devenv_first_shell_ms | ms) ms for its first shell with a fresh home directory",
"and whatever the Nix store already held."
EOF
}

# attempt_json <scenario> <attempt-dir> <load-before> <load-after> <contenders...>
attempt_json() {
  aj_scenario=$1
  aj_dir=$2
  aj_before=$3
  aj_after=$4
  shift 4
  : >"$aj_dir/contenders.jsonl"
  for aj_contender in "$@"; do
    "$jq_bin" -c -n \
      --arg id "$aj_contender" \
      --arg side "$(contender_side "$aj_contender")" \
      --arg label "$(contender_label "$aj_scenario" "$aj_contender")" \
      --arg command "$(contender_display "$aj_scenario" "$aj_contender")" \
      --slurpfile wall "$aj_dir/$aj_contender.wall" \
      --slurpfile cpu "$aj_dir/$aj_contender.cpu" \
      -f "$work/contender.jq" >>"$aj_dir/contenders.jsonl"
  done
  "$jq_bin" -c -s --arg before "$aj_before" --arg after "$aj_after" \
    -f "$work/attempt.jq" "$aj_dir/contenders.jsonl"
}

# run_scenario <id> <warm|setup> <title> <contenders...>
run_scenario() {
  rs_id=$1
  rs_class=$2
  rs_title=$3
  shift 3
  if [ "$rs_class" = warm ]; then
    rs_runs=$warm_runs
    rs_warmups=$warm_warmups
    rs_max=$warm_attempts
  else
    rs_runs=$setup_runs
    rs_warmups=$setup_warmups
    rs_max=$setup_attempts
  fi
  rs_total=$((rs_runs + rs_warmups))
  rs_attempt=1
  : >"$results_dir/$rs_id.attempts"
  while :; do
    rs_dir="$work/samples/$rs_id/$rs_attempt"
    mkdir -p "$rs_dir"
    log "$rs_id: attempt $rs_attempt, $rs_warmups warmup + $rs_runs measured runs per contender"
    rs_before="$(load_now)"
    rs_iteration=1
    while [ "$rs_iteration" -le "$rs_total" ]; do
      rs_record=yes
      [ "$rs_iteration" -gt "$rs_warmups" ] || rs_record=no
      # Rotate the order every iteration so no contender always runs first.
      rs_offset=0
      while [ "$rs_offset" -lt $# ]; do
        rs_contender="$(pick $(( (rs_iteration + rs_offset) % $# )) "$@")"
        sample "$rs_id" "$rs_dir" "$rs_attempt" "$rs_iteration" "$rs_contender" "$rs_record"
        rs_offset=$((rs_offset + 1))
      done
      rs_iteration=$((rs_iteration + 1))
    done
    rs_after="$(load_now)"
    attempt_json "$rs_id" "$rs_dir" "$rs_before" "$rs_after" "$@" >>"$results_dir/$rs_id.attempts"
    rs_wide="$(tail -n 1 "$results_dir/$rs_id.attempts" |
      "$jq_bin" -r --argjson limit "$spread_pct" -f "$work/wide.jq")"
    log "$rs_id: load $rs_before -> $rs_after, spread over ${spread_pct}%: $rs_wide"
    if [ "$rs_wide" != true ] || [ "$rs_attempt" -ge "$rs_max" ]; then
      break
    fi
    rs_attempt=$((rs_attempt + 1))
  done
  # Report the attempt with the narrowest spread and keep the others on record.
  "$jq_bin" -c -s --arg id "$rs_id" --arg class "$rs_class" --arg title "$rs_title" \
    --argjson runs "$rs_runs" --argjson warmups "$rs_warmups" \
    -f "$work/scenario.jq" "$results_dir/$rs_id.attempts" >>"$results_dir/scenarios.jsonl"
}

# --- steady state and checks ------------------------------------------------
# Both projects synced from the run's base manifest, hooks installed, trusted.
steady_state() {
  write_marrow_manifest "$run_greeting" base
  cp "$work/locks/marrow.lock" "$mw_proj/marrow.lock"
  write_source_file "$mw_proj"
  quiet steady-marrow-sync "$mw_proj" marrow sync
  quiet steady-marrow-hooks "$mw_proj" marrow hooks install

  write_devenv_manifest "$run_greeting" base
  write_source_file "$dv_proj"
  quiet steady-devenv-shell "$dv_proj" devenv shell -- true
  quiet steady-direnv-allow "$dv_proj" direnv allow .
  quiet steady-devenv-allow "$dv_proj" devenv allow
  quiet steady-direnv-enter "$dv_proj" "$cmd_dir/enter-direnv"
  note_devenv_runtime_dir
  baseline_tool="$(cd "$mw_proj" && run_clean marrow which jq)"
  [ -x "$baseline_tool" ] || die "marrow which jq did not print an executable: $baseline_tool"
}

probe_value() {
  sed -n "s|^$2=||p" "$1" | head -n 1
}

verify_sides() {
  (cd "$mw_proj" && run_clean marrow exec -- "$cmd_dir/probe") >"$work/probe.marrow"
  (cd "$dv_proj" && run_clean devenv shell -- "$cmd_dir/probe") >"$work/probe.devenv" 2>"$logs_dir/probe-devenv.log"
  for vs_tool in jq rg fd node npm pnpm shellcheck greet; do
    case "$(probe_value "$work/probe.marrow" "path.$vs_tool")" in
      "$marrow_home/envs/"*) ;;
      *) die "Marrow side resolved '$vs_tool' outside its environment" ;;
    esac
    case "$(probe_value "$work/probe.devenv" "path.$vs_tool")" in
      /nix/store/*) ;;
      *) die "DevEnv side resolved '$vs_tool' outside the Nix store" ;;
    esac
  done
  for vs_file in "$work/probe.marrow" "$work/probe.devenv"; do
    [ "$(probe_value "$vs_file" env.BENCH_GREETING)" = "$run_greeting" ] ||
      die "environment variable missing in $vs_file"
  done
  : >"$work/versions.jsonl"
  for vs_tool in jq ripgrep fd node npm pnpm shellcheck; do
    "$jq_bin" -c -n --arg tool "$vs_tool" \
      --arg marrow "$(probe_value "$work/probe.marrow" "version.$vs_tool")" \
      --arg devenv "$(probe_value "$work/probe.devenv" "version.$vs_tool")" \
      -f "$work/version.jq" \
      >>"$work/versions.jsonl"
  done
  if "$jq_bin" -e -s 'any(.[]; .match | not)' "$work/versions.jsonl" >/dev/null; then
    log "warning: the two sides resolved different versions; see the report"
  fi
}

commit_in() {
  (cd "$1" && run_clean git add -A &&
    run_clean git -c user.name=bench -c user.email=bench@example.invalid commit -q -m "$2") \
    >"$logs_dir/commit.log" 2>&1
}

# Each pre-commit hook must accept a clean shell file and reject a bad one.
verify_git_hooks() {
  for vg_proj in "$mw_proj" "$dv_proj"; do
    commit_in "$vg_proj" "initial" || {
      tail -n 20 "$logs_dir/commit.log" >&2
      die "pre-commit hook rejected a clean commit in $vg_proj"
    }
    # shellcheck disable=SC2016 # the unquoted $1 is the defect the hook must catch
    printf '#!/bin/sh\necho $1\n' >"$vg_proj/src/app.sh"
    if commit_in "$vg_proj" "must be rejected"; then
      die "pre-commit hook accepted a shell file with a shellcheck finding in $vg_proj"
    fi
    write_source_file "$vg_proj"
    (cd "$vg_proj" && run_clean git add -A)
  done
}

dir_bytes() {
  if [ -e "$1" ]; then
    du -sk "$1" | awk '{ print $1 * 1024 }'
  else
    printf '0\n'
  fi
}

file_bytes() {
  fb_total=0
  for fb_file in "$@"; do
    [ ! -f "$fb_file" ] || fb_total=$((fb_total + $(wc -c <"$fb_file")))
  done
  printf '%s\n' "$fb_total"
}

# closure_json <store-path-or-link...>: NAR size and path count of a Nix closure.
closure_json() {
  (cd "$dv_proj" && run_clean nix path-info --recursive --json "$@" 2>"$logs_dir/path-info.log") |
    "$jq_bin" -c '(if type == "array" then . else [.[]] end) | { bytes: (map(.narSize) | add), paths: length }'
}

measure_disk() {
  # The profile holds the tools; the GC roots add the shell's build environment.
  md_profile="$(closure_json .devenv/profile)"
  md_closure="$(cd "$dv_proj" && closure_json .devenv/profile .devenv/gc/*)"
  "$jq_bin" -c -n \
    --argjson mw_files "$(file_bytes "$mw_proj/marrow.toml" "$mw_proj/marrow.lock")" \
    --argjson mw_env "$(dir_bytes "$(dirname "$(dirname "$baseline_tool")")")" \
    --argjson mw_store "$(dir_bytes "$marrow_home/store")" \
    --argjson mw_entries "$(find "$marrow_home/store" -mindepth 1 -maxdepth 1 | wc -l | awk '{ print $1 }')" \
    --argjson mw_blobs "$(dir_bytes "$marrow_home/blobs")" \
    --argjson dv_files "$(file_bytes "$dv_proj/devenv.nix" "$dv_proj/devenv.yaml" "$dv_proj/devenv.lock" "$dv_proj/.envrc")" \
    --argjson dv_state "$(($(dir_bytes "$dv_proj/.devenv") + $(dir_bytes "$dv_proj/.direnv")))" \
    --argjson dv_cache "$(dir_bytes "$bench_home/.cache/nix")" \
    --argjson profile "$md_profile" \
    --argjson closure "$md_closure" \
    -f "$work/disk.jq" >"$work/disk.json"
}

# time_step <dir> <command>: one network-bound priming run, in milliseconds.
time_step() {
  rm -f "$work/step.json"
  if ! (cd "$1" && run_clean "$hyperfine_bin" -N --runs 1 --export-json "$work/step.json" "$2") \
    >"$logs_dir/priming.log" 2>&1; then
    tail -n 20 "$logs_dir/priming.log" >&2
    (cd "$1" && run_clean sh -c "$2") >&2 || true
    die "priming step failed: $2"
  fi
  "$jq_bin" -r '.results[0] | (.measurements[0].time_wall_clock.value? // .times[0]) * 1000' "$work/step.json"
}

# --- run --------------------------------------------------------------------
create_projects
write_commands
write_jq_programs

log "priming Marrow (network): lock, then install into an empty store"
quiet prime-marrow-lock "$mw_proj" marrow lock
cp "$mw_proj/marrow.lock" "$work/locks/marrow.lock"
marrow_cold_ms="$(time_step "$mw_proj" "marrow sync")"
write_marrow_manifest "$run_greeting" plus
quiet prime-marrow-extra "$mw_proj" marrow sync
remove_extra_package_from_marrow_store

log "priming DevEnv (network): first shell, then the extra package"
devenv_first_ms="$(time_step "$dv_proj" "devenv shell -- true")"
write_devenv_manifest "$run_greeting" plus
quiet prime-devenv-extra "$dv_proj" devenv shell -- true

steady_state
log "checking both sides resolve the same tools and hooks"
verify_sides
verify_git_hooks

: >"$results_dir/scenarios.jsonl"

if scenario_enabled first_setup; then
  run_scenario first_setup setup "First setup" marrow marrow_store_warm devenv
fi
steady_state
measure_disk

if scenario_enabled enter_unchanged; then
  run_scenario enter_unchanged warm "Enter, nothing changed" marrow devenv devenv_direnv baseline
fi
if scenario_enabled exec_tool; then
  run_scenario exec_tool warm "Run one tool from outside" marrow devenv devenv_direnv baseline
fi
if scenario_enabled run_script; then
  run_scenario run_script warm "Run the declared script" marrow devenv devenv_direnv
fi
if scenario_enabled enter_after_source_edit; then
  run_scenario enter_after_source_edit warm "Enter after a source edit" marrow devenv devenv_direnv baseline
fi
if scenario_enabled enter_after_add_package; then
  run_scenario enter_after_add_package setup "Enter after adding a package" marrow devenv devenv_direnv
  steady_state
fi

# --- report -----------------------------------------------------------------
cpu_model() {
  if [ -r /proc/cpuinfo ]; then
    sed -n 's/^model name[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -n 1
  else
    sysctl -n machdep.cpu.brand_string 2>/dev/null || printf 'unknown\n'
  fi
}

memory_bytes() {
  if [ -r /proc/meminfo ]; then
    awk '/^MemTotal:/ { printf "%.0f\n", $2 * 1024 }' /proc/meminfo
  else
    sysctl -n hw.memsize 2>/dev/null || printf '0\n'
  fi
}

marrow_commit="$(git -C "$repo_root" rev-parse --short=12 HEAD 2>/dev/null || printf 'unknown')"
if [ -n "$(git -C "$repo_root" status --porcelain -- apps pkg packages 2>/dev/null)" ]; then
  marrow_commit="$marrow_commit (modified)"
fi

"$jq_bin" -n \
  --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg cpu "$(cpu_model)" \
  --argjson logical_cpus "$(getconf _NPROCESSORS_ONLN)" \
  --argjson memory_bytes "$(memory_bytes)" \
  --arg kernel "$(uname -sr)" \
  --arg arch "$(uname -m)" \
  --arg marrow "$(run_clean marrow --version)" \
  --arg marrow_commit "$marrow_commit" \
  --arg blood "$blood_version" \
  --arg devenv "$(run_clean devenv version 2>/dev/null | head -n 1)" \
  --arg nix "$(run_clean nix --version 2>/dev/null | head -n 1)" \
  --arg direnv "$(run_clean direnv version)" \
  --arg hyperfine "$("$hyperfine_bin" --version)" \
  --arg bash "$("$clean_bash" --version | head -n 1)" \
  --arg nixpkgs_rev "$nixpkgs_rev" \
  --arg git_hooks_rev "$git_hooks_rev" \
  --argjson warm_runs "$warm_runs" \
  --argjson warm_warmups "$warm_warmups" \
  --argjson setup_runs "$setup_runs" \
  --argjson setup_warmups "$setup_warmups" \
  --argjson spread_pct "$spread_pct" \
  --argjson marrow_cold_ms "$marrow_cold_ms" \
  --argjson devenv_first_ms "$devenv_first_ms" \
  --slurpfile versions "$work/versions.jsonl" \
  --slurpfile scenarios "$results_dir/scenarios.jsonl" \
  --slurpfile disk "$work/disk.json" \
  -f "$work/report.jq" >"$out_dir/devenv-compare.json"

"$jq_bin" -r -f "$work/render.jq" "$out_dir/devenv-compare.json" >"$out_dir/devenv-compare.md"

log "wrote $out_dir/devenv-compare.json"
log "wrote $out_dir/devenv-compare.md"
cat "$out_dir/devenv-compare.md"
