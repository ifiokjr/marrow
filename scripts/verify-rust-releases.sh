#!/usr/bin/env bash
set -euo pipefail

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
unset GH_TOKEN GITHUB_TOKEN
export GH_CONFIG_DIR="$workdir/gh"

verify_asset() {
  local repo=$1 repo_id=$2 tag=$3 workflow=$4 asset=$5 digest=$6
  local file="$workdir/$asset"
  local -a fetch=(curl -qfsS --proto '=https' --connect-timeout 10 --max-time 60)

  "${fetch[@]}" --location --max-redirs 3 --max-filesize 16777216 \
    "https://github.com/$repo/releases/download/$tag/$asset" -o "$file"
  printf '%s  %s\n' "$digest" "$file" | sha256sum --check

  # Query the public repository by the verified digest. No token goes to curl or gh.
  "${fetch[@]}" --max-filesize 2097152 \
    "https://api.github.com/repos/$repo/attestations/sha256:$digest" |
    jq -ce 'if (.attestations | length) == 0 then error("no attestations")
            else .attestations[].bundle end' >"$workdir/bundles.jsonl"

  timeout 30 gh attestation verify "$file" --bundle "$workdir/bundles.jsonl" \
    --repo "$repo" --source-ref "refs/tags/$tag" \
    --signer-workflow "$repo/.github/workflows/$workflow" \
    --predicate-type https://slsa.dev/provenance/v1 --format json |
    jq -e --arg repo_id "$repo_id" --arg name "$asset" --arg digest "$digest" '
      any(.[].verificationResult;
          .signature.certificate.sourceRepositoryIdentifier == $repo_id and
          any(.statement.subject[]; .name == $name and .digest.sha256 == $digest))
      or error("unexpected repository ID or attested subject for " + $name)
    ' >/dev/null
  echo "Verified $asset from $repo/.github/workflows/$workflow at refs/tags/$tag"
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

verify_recipe fd sharkdp/fd 90793418 CICD.yml '{
  "darwin-arm64": "fd-v{version}-aarch64-apple-darwin.tar.gz",
  "darwin-x86_64": "fd-v{version}-x86_64-apple-darwin.tar.gz",
  "linux-arm64": "fd-v{version}-aarch64-unknown-linux-musl.tar.gz",
  "linux-x86_64": "fd-v{version}-x86_64-unknown-linux-musl.tar.gz",
  "windows-x86_64": "fd-v{version}-x86_64-pc-windows-msvc.zip"
}'
