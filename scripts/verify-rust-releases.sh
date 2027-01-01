#!/usr/bin/env bash
set -euo pipefail

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
unset GH_TOKEN GITHUB_TOKEN
export GH_CONFIG_DIR="$workdir/gh"

verify_asset() {
  local repo=$1 repo_id=$2 tag=$3 workflow=$4 asset=$5 digest=$6
  local file="$workdir/$asset" url="https://github.com/$repo/releases/download/$tag/$asset"
  local ref="refs/tags/$tag" commit=${7:-} signer_uri=""
  local -a fetch=(curl -qfsS --proto '=https' --connect-timeout 10 --max-time 60)
  local -a policy=(--signer-workflow "$repo/.github/workflows/$workflow")

  "${fetch[@]}" --location --max-redirs 3 --max-filesize 16777216 "$url" -o "$file"
  printf '%s  %s\n' "$digest" "$file" | sha256sum --check

  if [[ -n "$commit" ]]; then
    # Marrow signs on main before publication. The release tag only locates the bytes.
    ref=refs/heads/main
    signer_uri="https://github.com/$repo/.github/workflows/$workflow@$ref"
    policy+=(--source-digest "$commit" --signer-digest "$commit" --deny-self-hosted-runners)
    "${fetch[@]}" --location --max-redirs 3 --max-filesize 1024 "$url.sha256" -o "$file.sha256"
    printf '%s  %s\n' "$digest" "$asset" | cmp - "$file.sha256"
  fi

  # Query the public repository by the verified digest. No token goes to curl or gh.
  "${fetch[@]}" --max-filesize 2097152 \
    "https://api.github.com/repos/$repo/attestations/sha256:$digest" |
    jq -ce 'if (.attestations | length) == 0 then error("no attestations")
            else .attestations[].bundle end' >"$workdir/bundles.jsonl"

  timeout 30 gh attestation verify "$file" --bundle "$workdir/bundles.jsonl" \
    --repo "$repo" --source-ref "$ref" "${policy[@]}" \
    --predicate-type https://slsa.dev/provenance/v1 --format json |
    jq -e --arg repo_id "$repo_id" --arg name "$asset" --arg digest "$digest" --arg signer "$signer_uri" '
      any(.[].verificationResult;
          .signature.certificate.sourceRepositoryIdentifier == $repo_id and
          ($signer == "" or (.signature.certificate.buildSignerURI == $signer and
                             .signature.certificate.runnerEnvironment == "github-hosted")) and
          any(.statement.subject[]; .name == $name and .digest.sha256 == $digest))
      or error("unexpected provenance identity or attested subject for " + $name)
    ' >/dev/null
  echo "Verified $asset from $repo/.github/workflows/$workflow at $ref${commit:+ ($commit)}"
}

verify_cargo_run_bin() {
  local repo=ifiokjr/marrow version=1.7.5
  local tag="cargo-run-bin-v$version" asset digest commit

  yq -p toml -o json '.' packages/index.toml |
    jq -e --arg version "$version" '
      .packages["cargo-run-bin"] == {version: $version, manifest: "cargo-run-bin.toml"}
      or error("unexpected cargo-run-bin index entry")
    ' >/dev/null

  # Each build commit pins both the source and the signer for its own archives.
  yq -p toml -o json '.' packages/cargo-run-bin.toml |
    jq -er --arg repo "$repo" --arg version "$version" --arg tag "$tag" '
      "28cbed83d826ad9f85559253613e5d96304d9d25" as $original |
      "1a13e5c2c668876368e37ee96e25be6932ee5215" as $additional |
      {
        "darwin-arm64":  {commit: $original,   sha256: "ba8c0ea82034ac79efc513476ef6eb0cf783d7eb54577f0d25d7528ff806fe45"},
        "darwin-x86_64": {commit: $additional, sha256: "c85de3b59f1f8b677fd3e64aa92e214dc0af364aacddcb073163d2ba97736302"},
        "linux-arm64":   {commit: $additional, sha256: "8617f3cd09f768f83caaa9587c2b6a4f8ffba3d80de728163dd9eed3cef1fb50"},
        "linux-x86_64":  {commit: $original,   sha256: "11018234b92d9b96bd07425913da3c9b8356bc291bd7e29c4eaaeb2fc4543138"}
      } as $pins |
      if .name == "cargo-run-bin" and .repo == $repo and .version == $version and .tag == $tag
        and .source_kind == "github-release" and .attestation == "github-provenance"
        and .bins == ["cargo-bin"] and .strip_components == 0 and .mirrors == []
        and .checksum_asset == "{asset}.sha256"
        and .source_build == {kind: "cargo", cmd: "cargo install --locked --version =\($version) cargo-run-bin"}
        and .assets == ($pins | with_entries(.value = "cargo-run-bin-{version}-\(.key).tar.gz"))
        and .sha256 == ($pins | map_values(.sha256))
      then
        $pins | to_entries[] | ["cargo-run-bin-\($version)-\(.key).tar.gz", .value.sha256, .value.commit] | @tsv
      else error("unexpected release policy or missing pins for cargo-run-bin")
      end
    ' >"$workdir/pins"

  while IFS=$'\t' read -r asset digest commit; do
    verify_asset "$repo" 1519113648 "$tag" prebuilt-cargo-run-bin.yml "$asset" "$digest" "${commit:?missing build commit}"
  done <"$workdir/pins"
}

verify_recipe() {
  local name=$1 repo=$2 repo_id=$3 workflow=$4 assets=$5
  local tag asset digest

  # Keep the trusted upstream, signer and target mapping independent of recipe edits.
  yq -p toml -o json '.' "packages/$name.toml" |
    jq -er --arg name "$name" --arg repo "$repo" --argjson assets "$assets" '
      if .name == $name and .repo == $repo and .source_kind == "github-release"
        and .attestation == "github-provenance"
        and (.version | test("^[0-9]+[.][0-9]+[.][0-9]+\\z"))
        and .tag == ("v" + .version)
        and .assets == $assets and (.sha256 | keys) == ($assets | keys)
        and all(.sha256[]; test("^[a-f0-9]{64}\\z"))
      then
        .version as $version |
        ($assets | keys[]) as $target |
        [.tag, (.assets[$target] | gsub("[{]version[}]"; $version)), .sha256[$target]] | @tsv
      else error("unexpected release policy or missing pins for " + $name)
      end
    ' >"$workdir/pins"

  while IFS=$'\t' read -r tag asset digest; do
    verify_asset "$repo" "$repo_id" "$tag" "$workflow" "$asset" "$digest"
  done <"$workdir/pins"
}

verify_cargo_run_bin
verify_recipe fd sharkdp/fd 90793418 CICD.yml '{
  "darwin-arm64": "fd-v{version}-aarch64-apple-darwin.tar.gz",
  "darwin-x86_64": "fd-v{version}-x86_64-apple-darwin.tar.gz",
  "linux-arm64": "fd-v{version}-aarch64-unknown-linux-musl.tar.gz",
  "linux-x86_64": "fd-v{version}-x86_64-unknown-linux-musl.tar.gz",
  "windows-x86_64": "fd-v{version}-x86_64-pc-windows-msvc.zip"
}'
