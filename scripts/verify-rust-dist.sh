#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fingerprint=108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE
key_sha256=e54b09a439647e006b4831eec9785cbaaf3e07ab371c3a6ee6a68e1bdb9fbc6b
pins=pkg/registry/rust_dist_pins.blood

fetch() {
  local code
  code=$(curl -qfsS --proto '=https' --noproxy '*' -H 'User-Agent:' \
    --connect-timeout 5 --max-time 18 --max-filesize "$3" \
    -w '%{response_code}' -o "$2" "https://static.rust-lang.org/$1")
  if [[ $code != 200 ]]; then
    echo "Unexpected HTTP $code for $1" >&2
    return 1
  fi
}

prepare_keyring() {
  export GNUPGHOME="$workdir"
  fetch rust-key.gpg.ascii "$workdir/key.asc" 16384
  printf '%s  %s\n' "$key_sha256" "$workdir/key.asc" | sha256sum --check --quiet
  timeout 5 gpg --no-options --batch --dearmor <"$workdir/key.asc" >"$workdir/rust.gpg"
}

authenticate() {
  local file=$1
  timeout 10 gpgv --keyring "$workdir/rust.gpg" --status-fd 1 "$file.asc" "$file" |
    awk -v key="$fingerprint" '
      $1 == "[GNUPG:]" && $2 == "VALIDSIG" { count++; signer = $3; primary = $12 }
      END { exit !(count == 1 && signer == key && primary == key) }
    '
}

# Only authenticated, byte-pinned TOML reaches yq. Generate in Marrow order,
# independent of upstream table order and without embedding the manifest.
render_hosts() {
  jq -er --arg tag "$1" --arg date "$2" --arg name "$3" '
    def require(ok; message): if ok then . else error(message) end;
    def archive($host; $pkg; $target; $suffix):
      .pkg.rust.target[$host] as $rust |
      .pkg[$pkg].target[$target] as $item |
      ($pkg | rtrimstr("-preview")) as $stem |
      "https://static.rust-lang.org/dist/\($date)/\($stem)-\($tag)\($suffix).tar.xz" as $url |
      require($rust.available == true and $item.available == true and
              ([$rust.components[], $rust.extensions[]] |
                map(select(.pkg == $pkg and .target == $target)) | length == 1) and
              $item.xz_url == $url and ($item.xz_hash | test("^[a-f0-9]{64}\\z"));
              "invalid or missing \($pkg) for \($host) at \($url)") |
      $item.xz_hash;

    def host_pins($host):
      def local_hash($pkg): archive($host; $pkg; $host; "-\($host)");
      (if $tag == "1.98.0" and $host == "x86_64-apple-darwin"
       then "aarch64-apple-darwin" else $host end) as $docs |
      archive($host; "rust-docs"; $host; "-\($docs)") as $docs_hash |
      require($docs_hash == .pkg["rust-docs"].target[$docs].xz_hash;
              "mismatched shared documentation archive") |
      "        \"\($host)\" => .Some(RustHostPins {",
      "            rustc: \"\(local_hash("rustc"))\",",
      "            cargo: \"\(local_hash("cargo"))\",",
      "            rust_std: \"\(local_hash("rust-std"))\",",
      "            rust_docs: \"\($docs_hash)\",",
      "            docs_host: \(if $docs == $host then "host_triple.clone()" else ($docs | @json) end),",
      "            rustfmt: \"\(local_hash("rustfmt-preview"))\",",
      "            clippy: \"\(local_hash("clippy-preview"))\",",
      (if $tag == "1.98.0" then
        "            llvm_tools: .Some(\"\(local_hash("llvm-tools-preview"))\"),",
        "            rust_analyzer: .Some(\"\(local_hash("rust-analyzer-preview"))\"),"
       else empty end),
      "        }),";

    ["aarch64-apple-darwin", "x86_64-apple-darwin",
     "aarch64-unknown-linux-gnu", "x86_64-unknown-linux-gnu"] as $hosts |
    def shared($pkg; $target):
      [ $hosts[] as $h | archive($h; $pkg; $target; if $target == "*" then "" else "-\($target)" end) ]
      | unique | require(length == 1; "inconsistent shared archive") | .[0];

    require(."manifest-version" == "2" and .date == $date and
            .pkg.rust.version == .pkg.rustc.version and
            (.pkg.rust.version | split(" ")[0] ==
              (if $tag == "nightly" then "1.75.0-nightly" else $tag end));
            "unexpected Rust manifest version, date or channel") |
    (if $tag == "1.98.0" then
      "priv const RUST_1_98_0_SRC: str = \"\(shared("rust-src"; "*"))\"",
      "priv const RUST_1_98_0_WASM32_UNKNOWN: str = \"\(shared("rust-std"; "wasm32-unknown-unknown"))\"",
      "priv const RUST_1_98_0_WASM32_WASIP1: str = \"\(shared("rust-std"; "wasm32-wasip1"))\""
     else empty end),
    "",
    "priv fn \($name)_pins(host_triple: str) -> Option<RustHostPins> {",
    "    match host_triple {",
    ($hosts[] as $h | host_pins($h)),
    "        _ => .None,",
    "    }",
    "}"
  '
}

generate_channel() {
  local tag=$1 date=$2 digest=$3 name=$4
  local remote="dist/$date/channel-rust-$tag.toml" file="$workdir/$name.toml"
  fetch "$remote" "$file" 2097152
  fetch "$remote.asc" "$file.asc" 16384
  authenticate "$file"
  # yq accepts duplicate keys. Require the exact reviewed bytes even for a
  # validly signed replacement of a dated manifest.
  printf '%s  %s\n' "$digest" "$file" | sha256sum --check --quiet
  echo
  echo "// https://static.rust-lang.org/$remote"
  if [[ $tag == nightly ]]; then
    cat <<EOF
pub const RUST_NIGHTLY_2023_10_22_CHANNEL: str = "nightly-$date"
pub const RUST_NIGHTLY_2023_10_22_DATE: str = "$date"
pub const RUST_NIGHTLY_2023_10_22_MANIFEST_URL: str = "https://static.rust-lang.org/$remote"
pub const RUST_NIGHTLY_2023_10_22_MANIFEST_SHA256: str = "$digest"
EOF
  else
    cat <<EOF
priv const RUST_1_98_0_DATE: str = "$date"
priv const RUST_1_98_0_MANIFEST_SHA256: str = "$digest"
EOF
  fi
  timeout 15 yq -p toml -o json '.' "$file" | render_hosts "$tag" "$date" "$name"
}

generate() {
  echo 'namespace marrow.registry'
  echo
  echo '// Generated by scripts/verify-rust-dist.sh --write. Do not edit.'
  generate_channel 1.98.0 2026-08-20 \
    3f7d139b73bbbd0004ef6e58b430831c68cdad2b1f64ee2eb35d54c09199489a stable_1_98_0
  generate_channel nightly 2023-10-22 \
    dfe873a6e2247f62851b2a29d0380c3c8e67098e88417f08e977485309f89c02 nightly_2023_10_22
}

check_pins() {
  diff -u "$pins" "$workdir/pins"
}

main() {
  if [[ $# != 1 || ($1 != --check && $1 != --write) ]]; then
    echo "Usage: $0 --check | --write" >&2
    exit 2
  fi
  workdir=$(mktemp -d)
  trap 'rm -rf "$workdir"' EXIT
  prepare_keyring
  generate >"$workdir/pins"
  if [[ $1 == --check ]]; then
    check_pins
    echo "Verified $pins"
  else
    mv "$workdir/pins" "$pins"
  fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
