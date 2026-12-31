#!/usr/bin/env bash
set -euo pipefail
source scripts/verify-rust-dist.sh

# Exercise the real check once, then reuse its private inputs for negative cases.
main --check
stable="$workdir/stable_1_98_0.toml"
timeout 15 yq -p toml -o json '.' "$stable" >"$workdir/stable.json"

reject() {
  local label=$1
  shift
  if "$@" >"$workdir/output" 2>&1; then
    echo "Unexpectedly accepted $label" >&2
    exit 1
  fi
  echo "Rejected $label"
}

sed 's/    cargo: "/    cargo: "0/' "$pins" >"$workdir/edited"
pins="$workdir/edited" reject "edited Blood pins" check_pins
fingerprint="${fingerprint%?}" reject "truncated fingerprint" authenticate "$stable"
printf '\n' >>"$stable"
reject "changed signed bytes" authenticate "$stable"
grep -q 'BAD signature' "$workdir/output"

# Exercise policy independently of the signature and whole-manifest digest.
render_stable() {
  render_hosts 1.98.0 2026-08-20 stable_1_98_0 <"$workdir/changed.json"
}

cp "$workdir/stable.json" "$workdir/changed.json"
render_stable >/dev/null
while IFS= read -r mutation; do
  jq "$mutation" "$workdir/stable.json" >"$workdir/changed.json"
  reject "$mutation" render_stable
done <<'EOF'
.date = "2026-08-21"
."manifest-version" = "1"
(.pkg.rust.version, .pkg.rustc.version) = "1.98.1"
.pkg.rust.target["aarch64-apple-darwin"].extensions = []
.pkg.cargo.target["x86_64-unknown-linux-gnu"].available = false
.pkg.rustc.target["aarch64-unknown-linux-gnu"].xz_url += "?other"
.pkg["rust-src"].target["*"].xz_hash = "deadbeef"
.pkg["rust-docs"].target["x86_64-apple-darwin"].xz_hash = ("a" * 64)
EOF
