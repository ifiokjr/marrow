#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fingerprint=108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE
key_sha256=e54b09a439647e006b4831eec9785cbaaf3e07ab371c3a6ee6a68e1bdb9fbc6b
pins=pkg/registry/rust_dist_pins.blood
stable_channels=pkg/core/rust_toolchain_pins.blood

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
  jq -er --arg tag "$1" --arg date "$2" --arg name "$3" --arg version "$4" '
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
      (if $date != "2023-10-22" and $host == "x86_64-apple-darwin"
       then "aarch64-apple-darwin" else $host end) as $docs |
      archive($host; "rust-docs"; $host; "-\($docs)") as $docs_hash |
      require($docs_hash == .pkg["rust-docs"].target[$docs].xz_hash;
              "mismatched shared documentation archive") |
      "        \"\($host)\" => .Some(RustHostPins {",
      "            rustc: \"\(local_hash("rustc"))\",",
      "            cargo: \"\(local_hash("cargo"))\",",
      "            rust_std: \"\(local_hash("rust-std"))\",",
      "            rust_docs: \"\($docs_hash)\",",
      "            docs_host: \"\($docs)\",",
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
            (.pkg.rust.version | split(" ")[0] == $version) and
            (if $tag == "nightly" then ($version | endswith("-nightly")) else $version == $tag end);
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
  local version=$1 date=$2 digest=$3 tag=$1 channel=$1 name
  if [[ $version == *-nightly ]]; then
    tag=nightly
    channel="nightly-$date"
    name="nightly_${date//-/_}"
  else
    name="stable_${version//./_}"
    printf '        "%s" => true,\n' "$channel" >>"$workdir/stable"
  fi
  local remote="dist/$date/channel-rust-$tag.toml" file="$workdir/$name.toml"
  fetch "$remote" "$file" 2097152
  fetch "$remote.asc" "$file.asc" 16384
  authenticate "$file"
  # yq accepts duplicate keys. Require the exact reviewed bytes even for a
  # validly signed replacement of a dated manifest.
  printf '%s  %s\n' "$digest" "$file" | sha256sum --check --quiet
  echo
  echo "// https://static.rust-lang.org/$remote"
  # Preserve the original public constants.
  if [[ $channel == nightly-2023-10-22 ]]; then
    cat <<EOF
pub const RUST_NIGHTLY_2023_10_22_CHANNEL: str = "nightly-$date"
pub const RUST_NIGHTLY_2023_10_22_DATE: str = "$date"
pub const RUST_NIGHTLY_2023_10_22_MANIFEST_URL: str = "https://static.rust-lang.org/$remote"
pub const RUST_NIGHTLY_2023_10_22_MANIFEST_SHA256: str = "$digest"
EOF
  fi
  timeout 15 yq -p toml -o json '.' "$file" | render_hosts "$tag" "$date" "$name" "$version"
  cat >>"$workdir/lookup" <<EOF
        "$channel" => .Some(RustChannelPin {
            date: "$date",
            manifest_sha256: "$digest",
            host: ${name}_pins(host_triple),
        }),
EOF
}

generate() {
  local version date digest
  local notice='// Generated by scripts/verify-rust-dist.sh --write. Do not edit.'
  cat >"$workdir/stable" <<EOF
namespace marrow.core

$notice

priv fn reviewed_rust_stable(channel: str) -> bool {
    match channel {
EOF
  echo 'namespace marrow.registry'
  echo
  echo "$notice"
  # Reviewed compiler version, publication date and SHA-256 of the signed TOML.
  while read -r version date digest; do
    generate_channel "$version" "$date" "$digest"
  done <<'EOF'
1.98.0 2026-08-20 3f7d139b73bbbd0004ef6e58b430831c68cdad2b1f64ee2eb35d54c09199489a
1.75.0-nightly 2023-10-22 dfe873a6e2247f62851b2a29d0380c3c8e67098e88417f08e977485309f89c02
1.96.0 2026-05-28 9af50610e1d82699f78a40b985c9277ae1a2c5a0bec86ae430cfe58832038285
1.98.1 2026-09-03 a7c8774a5fd8441c997d94c029776cbc5eb111e9d72ab5d256fa69866644347e
1.100.0-nightly 2026-09-07 b1cff0b9344c1d8070a839fc0c2286a593c52cc115642051736d7f5eeac16c1d
1.100.0-nightly 2026-09-15 f0c1bc94dd5c23ce4a5aa405a1b81188805e2801589c9f44984b3b5ab17d2136
1.101.0-nightly 2026-10-21 05aa88cc908003d8ab36511395f604c0908f45892504cd9ddc3e1009b77f68a3
EOF
  printf '        _ => false,\n    }\n}\n' >>"$workdir/stable"
  echo
  echo 'priv fn find_channel_pin(channel: str, host_triple: str) -> Option<RustChannelPin> {'
  echo '    match channel {'
  cat "$workdir/lookup"
  printf '        _ => .None,\n    }\n}\n'
}

check_pins() {
  diff -u "$pins" "$workdir/pins" && diff -u "$stable_channels" "$workdir/stable"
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
    echo "Verified $pins and $stable_channels"
  else
    mv "$workdir/pins" "$pins"
    mv "$workdir/stable" "$stable_channels"
  fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
