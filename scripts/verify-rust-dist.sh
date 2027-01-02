#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fingerprint=108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE
key_sha256=e54b09a439647e006b4831eec9785cbaaf3e07ab371c3a6ee6a68e1bdb9fbc6b
pins=pkg/registry/rust_dist_pins.blood
stable_channels=pkg/core/rust_toolchain_pins.blood
hosts=(aarch64-apple-darwin x86_64-apple-darwin aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu)
# Reviewed cross-compilation targets. Each channel pins the ones its own
# manifest offers, so adding a name here never invents an archive.
targets=(
  aarch64-apple-ios aarch64-apple-ios-sim aarch64-linux-android
  aarch64-unknown-linux-musl armv7-linux-androideabi i686-linux-android
  i686-pc-windows-gnu i686-pc-windows-msvc wasm32-unknown-emscripten
  wasm32-unknown-unknown wasm32-wasi wasm32-wasip1 wasm32-wasip2
  x86_64-linux-android x86_64-pc-windows-gnu x86_64-pc-windows-msvc
  x86_64-unknown-linux-musl
)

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
# Every component and target comes from this manifest's own offer for the host.
render_hosts() {
  jq -er --arg tag "$1" --arg date "$2" --arg name "$3" --arg version "$4" \
    --arg hosts "${hosts[*]}" --arg targets "${targets[*]}" '
    def require(ok; message): if ok then . else error(message) end;
    ($hosts | split(" ")) as $hosts |

    # A package the manifest marks unavailable, or omits, is simply not
    # offered. One it marks available must be complete for the host.
    def offered($pkg; $target): .pkg[$pkg].target[$target].available == true;
    def table($part): "\($name)_\($part)" | ascii_upcase | gsub("-"; "_");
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
      def optional($pkg):
        if offered($pkg; $host)
        then "\($pkg)=\(local_hash($pkg))"
        else empty end;
      # Several manifests serve one documentation archive to both Apple hosts.
      "https://static.rust-lang.org/dist/\($date)/rust-docs-\($tag)-" as $prefix |
      (.pkg["rust-docs"].target[$host].xz_url // "") as $docs_url |
      require(($docs_url | startswith($prefix)) and ($docs_url | endswith(".tar.xz"));
              "unexpected documentation archive for \($host)") |
      $docs_url[($prefix | length):-7] as $docs |
      require($hosts | index($docs) != null; "unexpected documentation host \($docs)") |
      archive($host; "rust-docs"; $host; "-\($docs)") as $docs_hash |
      require($docs_hash == .pkg["rust-docs"].target[$docs].xz_hash;
              "mismatched shared documentation archive") |
      "priv const \(table($host)): str = \"\"\"",
      "rustc=\(local_hash("rustc"))",
      "cargo=\(local_hash("cargo"))",
      "rust-std=\(local_hash("rust-std"))",
      "rust-docs=\($docs_hash)",
      "docs-host=\($docs)",
      "rustfmt-preview=\(local_hash("rustfmt-preview"))",
      "clippy-preview=\(local_hash("clippy-preview"))",
      optional("llvm-tools-preview"),
      optional("rust-analyzer-preview"),
      optional("rustc-dev"),
      optional("miri-preview"),
      "\"\"\"",
      "";

    # Host-independent archives must be the same offer on all four hosts.
    def shared($id; $pkg; $target):
      if offered($pkg; $target) then
        [ $hosts[] as $h | archive($h; $pkg; $target; if $target == "*" then "" else "-\($target)" end) ]
        | unique | require(length == 1; "inconsistent shared archive") |
        "\($id)=\(.[0])"
      else empty end;

    require(."manifest-version" == "2" and .date == $date and
            .pkg.rust.version == .pkg.rustc.version and
            (.pkg.rust.version | split(" ")[0] == $version) and
            (if $tag == "nightly" then ($version | endswith("-nightly")) else $version == $tag end);
            "unexpected Rust manifest version, date or channel") |
    # pkg/core names the profiles and the rustup spellings without a manifest.
    require(.profiles.minimal == ["rustc", "cargo", "rust-std", "rust-mingw"] and
            .profiles.default == ["rustc", "cargo", "rust-std", "rust-mingw",
                                  "rust-docs", "rustfmt-preview", "clippy-preview"] and
            ([.renames | (.rustfmt, .clippy, ."llvm-tools", ."rust-analyzer", .miri) | .to] ==
             ["rustfmt-preview", "clippy-preview", "llvm-tools-preview",
              "rust-analyzer-preview", "miri-preview"]);
            "unexpected Rust profile or component rename") |
    # One line per archive: the lock ID, then the SHA-256 of its .tar.xz.
    "",
    ($hosts[] as $h | host_pins($h)),
    "priv const \(table("shared")): str = \"\"\"",
    shared("rust-src"; "rust-src"; "*"),
    (($targets | split(" "))[] as $t | shared("rust-std-\($t)"; "rust-std"; $t)),
    "\"\"\"",
    "",
    "priv fn \($name)_pins(host_triple: str) -> Option<str> {",
    "    match host_triple {",
    ($hosts[] as $h | "        \"\($h)\" => .Some(\(table($h))),"),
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
            shared: ${name^^}_SHARED,
        }),
EOF
}

generate() {
  local version date digest
  local notice='// Generated by scripts/verify-rust-dist.sh --write. Do not edit.'
  {
    printf 'namespace marrow.core\n\n%s\n\n' "$notice"
    echo '// Targets pinned for every channel whose manifest offers them.'
    echo "priv fn reviewed_rust_targets() -> [str; $((${#hosts[@]} + ${#targets[@]}))] {"
    echo '    ['
    printf '        "%s",\n' "${hosts[@]}" "${targets[@]}"
    printf '    ]\n}\n\n'
    echo 'priv fn reviewed_rust_stable(channel: str) -> bool {'
    echo '    match channel {'
  } >"$workdir/stable"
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
1.71.0-nightly 2023-04-25 df1ef88c300bb8c84385f3dfbabc6c6b502c7787b4e60b8c3a5c43d3786645ec
1.81.0-nightly 2024-07-14 1b7481f9e1e4888bf7e915e08761a4bb666b0c624ebcbce48a8d7340495400d9
1.88.0 2025-06-26 431b7c5c0b9a511d8e31d29b378bbc74124e8521f14beb92d3a5a5f7e7e55449
1.90.0-nightly 2025-07-07 7debc802bacf337d26cfe4a69e29710e221d1526155553894ad55b9409eee589
1.90.0-nightly 2025-07-08 2ab7d74e750c0c6dd006e01bd8f406ad18a04dd25ea75a26b18eb750146109ff
1.90.0 2025-09-18 489c19f20d331765ab2835661eb546de90f6446a107a8db83045e7371e45cae2
1.95.0 2026-04-16 821ff14e4c4a1cbe1e8915f35aff0a3fbbdf8d293ad48ab8f31e3b0440c581f9
1.97.0-nightly 2026-05-08 8b6b27d1017668f954554906d81635516f03fc82f63380c222b6f3272dd98a9d
1.99.1 2026-10-15 fb152be80975c194aa5fc684b2aec3a6e14e2b855efe2faa4e5f8ae6e590f463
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
