#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Run the reproducible local Marrow performance comparison harness.

Usage:
  # Compare two git refs (default: merge-base with origin/main vs HEAD)
  scripts/bench.sh [--base-ref <ref>] [--head-ref <ref>] [options]

  # Compare two prebuilt binaries directly
  scripts/bench.sh --base-bin <path> --head-bin <path> [options]

Options:
  --base-ref <ref>                       Git ref for baseline (default: merge-base with origin/main)
  --head-ref <ref>                       Git ref for candidate (default: HEAD)
  --base-bin <path>                      Explicit baseline binary (skips git worktree build)
  --head-bin <path>                      Explicit candidate binary (skips git worktree build)
  --base-catalog <dir>                   Baseline packages directory for prebuilt binaries
  --head-catalog <dir>                   Candidate packages directory for prebuilt binaries
  --base-label <label>                   Override baseline display label
  --head-label <label>                   Override candidate display label
  --iterations <n>                       Measured samples per side (default: 21)
  --warmup <n>                           Warmup pairs per scenario (default: 3)
  --relative-threshold-pct <pct>         Latency relative threshold % (default: 15)
  --absolute-threshold-ms <ms>           Latency absolute threshold ms (default: 1.5)
  --size-relative-threshold-pct <pct>    Binary size relative threshold % (default: 5)
  --size-absolute-threshold-bytes <n>    Binary size absolute threshold bytes (default: 16384)
  --json-out <path>                      Write full comparison JSON (with samples)
  --markdown-out <path>                  Write Markdown summary report
  --fail-on-regression                   Exit non-zero if any regression or invalid check occurs
  -h, --help                             Show this help message
USAGE
}

base_ref=""
head_ref=""
base_bin=""
head_bin=""
catalog_args=()
base_label=""
head_label=""
iterations="21"
warmup="3"
rel_pct="15"
abs_ms="1.5"
size_rel_pct="5"
size_abs_bytes="16384"
json_out=""
markdown_out=""
fail_on_regression=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-ref)
      base_ref="${2:-}"
      shift 2
      ;;
    --head-ref)
      head_ref="${2:-}"
      shift 2
      ;;
    --base-bin)
      base_bin="${2:-}"
      shift 2
      ;;
    --head-bin)
      head_bin="${2:-}"
      shift 2
      ;;
    --base-catalog | --head-catalog)
      catalog_args+=("$1" "${2:-}")
      shift 2
      ;;
    --base-label)
      base_label="${2:-}"
      shift 2
      ;;
    --head-label)
      head_label="${2:-}"
      shift 2
      ;;
    --iterations)
      iterations="${2:-}"
      shift 2
      ;;
    --warmup)
      warmup="${2:-}"
      shift 2
      ;;
    --relative-threshold-pct)
      rel_pct="${2:-}"
      shift 2
      ;;
    --absolute-threshold-ms)
      abs_ms="${2:-}"
      shift 2
      ;;
    --size-relative-threshold-pct)
      size_rel_pct="${2:-}"
      shift 2
      ;;
    --size-absolute-threshold-bytes)
      size_abs_bytes="${2:-}"
      shift 2
      ;;
    --json-out)
      json_out="${2:-}"
      shift 2
      ;;
    --markdown-out)
      markdown_out="${2:-}"
      shift 2
      ;;
    --fail-on-regression)
      fail_on_regression=true
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
done

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v blood >/dev/null 2>&1; then
  if [[ -x "${HOME}/.blood/bin/blood" ]]; then
    export PATH="${HOME}/.blood/bin:${PATH}"
  else
    echo "error: blood compiler not found on PATH or at ${HOME}/.blood/bin/blood" >&2
    exit 1
  fi
fi

expected_toolchain="$(awk -F'"' '/^[[:space:]]*toolchain:[[:space:]]*"/ { print $2; exit }' "${repo_root}/workspace.blood")"
if [[ ! "${expected_toolchain}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: could not parse pinned Blood toolchain version from workspace.blood" >&2
  exit 1
fi

blood_version_line="$(blood --version)"
if [[ "${blood_version_line}" != "blood ${expected_toolchain}"* ]]; then
  echo "error: Blood version mismatch: expected prefix 'blood ${expected_toolchain}', got '${blood_version_line}'" >&2
  exit 1
fi

tmp_root="$(mktemp -d "${TMPDIR:-/tmp}/marrow-bench-XXXXXX")"
base_wt=""
head_wt=""

cleanup() {
  set +e
  if [[ -n "${base_wt}" ]]; then
    git -C "${repo_root}" worktree remove --force "${base_wt}" >/dev/null 2>&1 || true
  fi
  if [[ -n "${head_wt}" ]]; then
    git -C "${repo_root}" worktree remove --force "${head_wt}" >/dev/null 2>&1 || true
  fi
  if [[ -n "${tmp_root}" && -d "${tmp_root}" ]]; then
    rm -rf "${tmp_root}" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

mkdir -p "${tmp_root}/bin"
perf_bin="${tmp_root}/bin/marrow-perf"

if [[ -n "${base_bin}" || -n "${head_bin}" ]]; then
  if [[ -z "${base_bin}" || -z "${head_bin}" ]]; then
    echo "error: --base-bin and --head-bin must both be provided together" >&2
    exit 2
  fi
  if [[ -z "${base_label}" ]]; then
    base_label="base:$(basename "${base_bin}")"
  fi
  if [[ -z "${head_label}" ]]; then
    head_label="head:$(basename "${head_bin}")"
  fi
else
  if [[ ${#catalog_args[@]} -gt 0 ]]; then
    echo "error: ref comparisons use the catalogs from their worktrees" >&2
    exit 2
  fi
  if [[ -z "${head_ref}" ]]; then
    head_ref="$(git -C "${repo_root}" rev-parse --verify "HEAD^{commit}")"
  else
    head_ref="$(git -C "${repo_root}" rev-parse --verify "${head_ref}^{commit}")"
  fi

  if [[ -z "${base_ref}" ]]; then
    if git -C "${repo_root}" rev-parse --verify "origin/main^{commit}" >/dev/null 2>&1; then
      base_ref="$(git -C "${repo_root}" merge-base "${head_ref}" origin/main)"
    elif git -C "${repo_root}" rev-parse --verify "main^{commit}" >/dev/null 2>&1; then
      base_ref="$(git -C "${repo_root}" merge-base "${head_ref}" main)"
    else
      echo "error: could not resolve default baseline ref (pass --base-ref explicitly)" >&2
      exit 1
    fi
  else
    base_ref="$(git -C "${repo_root}" rev-parse --verify "${base_ref}^{commit}")"
  fi

  base_wt="${tmp_root}/wt-base"
  head_wt="${tmp_root}/wt-head"
  catalog_args=(--base-catalog "${base_wt}/packages" --head-catalog "${head_wt}/packages")
  git -C "${repo_root}" worktree add --detach "${base_wt}" "${base_ref}" >&2
  git -C "${repo_root}" worktree add --detach "${head_wt}" "${head_ref}" >&2

  base_blood_ver="$(cd "${base_wt}" && blood --version)"
  head_blood_ver="$(cd "${head_wt}" && blood --version)"
  if [[ "${base_blood_ver}" != "${blood_version_line}" || "${head_blood_ver}" != "${blood_version_line}" ]]; then
    echo "error: pinned Blood version drift across worktrees (expected '${blood_version_line}', base='${base_blood_ver}', head='${head_blood_ver}')" >&2
    exit 1
  fi

  base_bin="${tmp_root}/bin/marrow-base"
  head_bin="${tmp_root}/bin/marrow-head"
  (
    cd "${base_wt}"
    blood build marrow.main --release -o "${base_bin}" >&2
  )
  (
    cd "${head_wt}"
    blood build marrow.main --release -o "${head_bin}" >&2
  )

  if [[ -z "${base_label}" ]]; then
    base_label="base:${base_ref:0:12}"
  fi
  if [[ -z "${head_label}" ]]; then
    head_label="head:${head_ref:0:12}"
  fi
fi

# The embedded recipes must come from the selected head, even with --head-ref.
(
  cd "${head_wt:-${repo_root}}"
  blood build marrow.perf.main --release -o "${perf_bin}" >&2
)

cmd=(
  "${perf_bin}" compare
  --base-bin "${base_bin}"
  --head-bin "${head_bin}"
  --base-label "${base_label}"
  --head-label "${head_label}"
  --blood-version "${blood_version_line}"
  --iterations "${iterations}"
  --warmup "${warmup}"
  --relative-threshold-pct "${rel_pct}"
  --absolute-threshold-ms "${abs_ms}"
  --size-relative-threshold-pct "${size_rel_pct}"
  --size-absolute-threshold-bytes "${size_abs_bytes}"
  --workdir "${tmp_root}/fixture-run"
)

if [[ ${#catalog_args[@]} -gt 0 ]]; then
  cmd+=("${catalog_args[@]}")
fi
if [[ -n "${json_out}" ]]; then
  cmd+=(--json-out "${json_out}")
fi
if [[ -n "${markdown_out}" ]]; then
  cmd+=(--markdown-out "${markdown_out}")
fi
if [[ "${fail_on_regression}" == true ]]; then
  cmd+=(--fail-on-regression)
fi

"${cmd[@]}"
