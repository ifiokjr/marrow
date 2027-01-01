#!/bin/sh
# Usage: curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh | sh
# To pin a version, end that command with: sh -s -- VERSION
# To test an unpublished build, set MARROW_ARCHIVE to its local .tar.gz
# and pass VERSION. The matching .tar.gz.sha256 must be beside the archive.
set -eu

# sh reads up to the closing brace before it runs anything, so a download that
# was cut short runs nothing and no command can read the script from stdin.
{
fail() {
    printf 'marrow: %s\n' "$*" >&2
    exit 1
}

# download LABEL URL FILE
download() {
    curl -fsSL --proto '=https' --proto-redir '=https' "$2" -o "$3" ||
        fail "could not download $1 from $2"
}

[ "$#" -le 1 ] || fail "usage: install.sh [VERSION]"
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) target=linux-x86_64 ;;
    Linux-aarch64|Linux-arm64) target=linux-arm64 ;;
    Darwin-arm64) target=darwin-arm64 ;;
    *) fail "unsupported system: $(uname -s) $(uname -m)" ;;
esac

repo=ifiokjr/marrow
root=${HOME:?}/.local/share/marrow
bin=$HOME/.local/bin
mkdir -p "$root" "$bin"
tmp=$(mktemp -d "$root/.install.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

version=${1:-latest}
if [ "$version" = latest ]; then
    [ -z "${MARROW_ARCHIVE:-}" ] || fail "pass a version with MARROW_ARCHIVE"
    # Only a Marrow release moves the marrow-latest tag. The "latest" release
    # flag is shared with this repository's cargo-run-bin-v* releases.
    download "the latest Marrow version" \
        "https://raw.githubusercontent.com/$repo/refs/tags/marrow-latest/pkg/core/lib.blood" "$tmp/latest"
    version=$(sed -n 's/^pub const VERSION: str = "\(.*\)"$/\1/p' "$tmp/latest")
fi
version=${version#v}
case "$version" in *[!0-9.]*|'') fail "invalid version" ;; esac
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail "invalid version"

name="marrow-v$version-$target.tar.gz"
if [ -n "${MARROW_ARCHIVE:-}" ]; then
    cp "$MARROW_ARCHIVE" "$tmp/$name"
    cp "$MARROW_ARCHIVE.sha256" "$tmp/$name.sha256"
else
    url="https://github.com/$repo/releases/download/v$version/$name"
    download "$name" "$url" "$tmp/$name"
    download "$name.sha256" "$url.sha256" "$tmp/$name.sha256"
fi

cd "$tmp"
if command -v sha256sum >/dev/null 2>&1; then
    checksum=$(sha256sum "$name")
else
    checksum=$(shasum -a 256 "$name")
fi
[ "$checksum" = "$(cat "$name.sha256")" ] || fail "SHA-256 mismatch for $name"
printf 'SHA-256 verified for %s\n' "$name"

# Ask gh for its login state first (GH_TOKEN and GITHUB_TOKEN count), so that a
# verification that runs and fails always stops the install.
if ! command -v gh >/dev/null 2>&1; then
    unchecked="GitHub CLI (gh) is not installed"
elif ! gh auth token --hostname github.com >/dev/null 2>&1; then
    unchecked="GitHub CLI (gh) is not logged in"
else
    gh attestation verify "$name" --repo "$repo" --deny-self-hosted-runners \
        --signer-workflow "$repo/.github/workflows/release.yml" --source-ref refs/heads/main ||
        fail "build provenance check failed for $name"
    echo "GitHub build attestation verified."
fi
[ -z "${unchecked:-}" ] ||
    printf 'marrow: build provenance was not checked because %s; to check it, run this installer again after "gh auth login"\n' "$unchecked" >&2

mkdir unpack
tar -xzf "$name" -C unpack bin/marrow packages
[ -x unpack/bin/marrow ] && [ -f unpack/packages/index.toml ] || fail "incomplete archive"
[ "$(unpack/bin/marrow --version)" = "marrow $version" ] || fail "unexpected CLI version"

dest="$root/$version"
if [ -e "$bin/marrow" ] && [ ! -L "$bin/marrow" ]; then
    fail "refusing to replace $bin/marrow"
fi
if [ -e "$dest" ]; then
    diff -qr unpack "$dest" >/dev/null || fail "$dest differs from this release"
else
    mv unpack "$dest"
fi
ln -sfn "$dest/bin/marrow" "$bin/marrow"
printf 'Installed marrow %s at %s/marrow\n' "$version" "$bin"
printf 'With ~/.local/bin on PATH, add this line to your shell configuration:\n'
case "${SHELL:-}" in
    */fish) echo 'marrow hook fish | source' ;;
    */nu)
        "$bin/marrow" hook nu > "$root/hook.nu"
        echo 'source ~/.local/share/marrow/hook.nu' ;;
    */zsh) echo "eval \"\$(marrow hook zsh)\"" ;;
    *) echo "eval \"\$(marrow hook bash)\"" ;;
esac
}
