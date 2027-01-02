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

sed 's/^cargo=/cargo=0/' "$pins" >"$workdir/edited"
pins="$workdir/edited" reject "edited Blood pins" check_pins
sed 's/1\.98\.1/1.98.2/' "$stable_channels" >"$workdir/edited"
stable_channels="$workdir/edited" reject "unreviewed stable version" check_pins
sed 's/"wasm32-wasip2"/"wasm32-wasip3"/' "$stable_channels" >"$workdir/edited"
stable_channels="$workdir/edited" reject "unreviewed target" check_pins
fingerprint="${fingerprint%?}" reject "truncated fingerprint" authenticate "$stable"
printf '\n' >>"$stable"
reject "changed signed bytes" authenticate "$stable"
grep -q 'BAD signature' "$workdir/output"

# Exercise policy independently of the signature and whole-manifest digest.
reject_mutations() {
  local file=$1 mutation
  shift
  render_hosts "$@" <"$file" >/dev/null
  while IFS= read -r mutation; do
    jq "$mutation" "$file" >"$workdir/changed.json"
    reject "$mutation" render_hosts "$@" <"$workdir/changed.json"
  done
}

reject_mutations "$workdir/stable.json" 1.98.0 2026-08-20 stable_1_98_0 1.98.0 <<'EOF'
.date = "2026-08-21"
."manifest-version" = "1"
(.pkg.rust.version, .pkg.rustc.version) = "1.98.1"
.pkg.rust.target["aarch64-apple-darwin"].extensions = []
.pkg.cargo.target["x86_64-unknown-linux-gnu"].available = false
.pkg.rustc.target["aarch64-unknown-linux-gnu"].xz_url += "?other"
.pkg["rust-src"].target["*"].xz_hash = "deadbeef"
.pkg["rust-docs"].target["x86_64-apple-darwin"].xz_hash = ("a" * 64)
.pkg["rust-docs"].target["x86_64-apple-darwin"].xz_url |= sub("aarch64-apple-darwin"; "riscv64gc-unknown-linux-gnu")
.pkg["rust-std"].target["wasm32-wasip2"].xz_url |= sub("wasip2"; "wasip1")
.pkg.rust.target["aarch64-unknown-linux-gnu"].extensions |= map(select(.target != "aarch64-linux-android"))
.profiles.minimal += ["rust-docs"]
.profiles.default -= ["clippy-preview"]
.renames["llvm-tools"].to = "llvm-tools"
EOF

timeout 15 yq -p toml -o json '.' "$workdir/nightly_2026_09_15.toml" >"$workdir/nightly.json"
reject_mutations "$workdir/nightly.json" nightly 2026-09-15 nightly_2026_09_15 1.100.0-nightly <<'EOF'
.date = "2026-09-07"
(.pkg.rust.version, .pkg.rustc.version) = "1.101.0-nightly"
.pkg.rustc.target["aarch64-apple-darwin"].xz_url |= sub("nightly"; "1.100.0-nightly")
.pkg.cargo.target["x86_64-unknown-linux-gnu"].xz_url |= sub("2026-09-15"; "2026-09-07")
del(.pkg["rust-std"].target["aarch64-unknown-linux-gnu"].xz_hash)
del(.pkg["clippy-preview"].target["x86_64-apple-darwin"].xz_url)
del(.pkg["rustfmt-preview"].target["x86_64-unknown-linux-gnu"])
.pkg["rustc-dev"].target["x86_64-unknown-linux-gnu"].xz_hash = "deadbeef"
.pkg["miri-preview"].target["aarch64-apple-darwin"].xz_url |= sub("2026-09-15"; "2026-09-07")
EOF
