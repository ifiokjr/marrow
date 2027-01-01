#!/bin/sh
# Usage: sh scripts/test-install.sh [SHELL]
# Runs scripts/install.sh offline, piped into SHELL (default: sh) the way
# `curl | sh` does, against a fake release served by a fake curl and gh.
set -eu

shell=$(command -v "${1:-sh}")
script=$PWD/scripts/install.sh
lib=$PWD/pkg/core/lib.blood
version=$(awk -F'"' '/^pub const VERSION/ { print $2 }' "$lib")
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) target=linux-x86_64 ;;
    Linux-aarch64|Linux-arm64) target=linux-arm64 ;;
    Darwin-arm64) target=darwin-arm64 ;;
esac
name="marrow-v$version-$target.tar.gz"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tools" "$work/curl" "$work/gh" "$work/release" "$work/stage/bin" "$work/stage/packages"

# PATH holds only these tools, so a real curl or gh can never be reached.
for tool in uname mkdir mktemp rm sed grep cp cat tar gzip diff mv ln sha256sum shasum; do
    if path=$(command -v "$tool"); then ln -s "$path" "$work/tools/$tool"; fi
done

printf '#!/bin/sh\necho "marrow %s"\n' "$version" > "$work/stage/bin/marrow"
chmod +x "$work/stage/bin/marrow"
: > "$work/stage/packages/index.toml"
tar -czf "$work/release/$name" -C "$work/stage" bin packages
(
    cd "$work/release"
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$name"; else shasum -a 256 "$name"; fi > "$name.sha256"
)

# Serves the version file of this checkout and the fake release, and nothing
# else. FAKE_CURL_FAIL is a pattern of URLs that also fail.
cat > "$work/curl/curl" <<EOF
#!/bin/sh
for arg; do
    case \$arg in https://*) url=\$arg ;; esac
    dest=\$arg
done
case \$url in
    \$FAKE_CURL_FAIL) ;;
    https://raw.githubusercontent.com/ifiokjr/marrow/refs/tags/marrow-latest/pkg/core/lib.blood)
        exec cp "$lib" "\$dest" ;;
    https://github.com/ifiokjr/marrow/releases/download/v$version/*)
        exec cp "$work/release/\${url##*/}" "\$dest" ;;
esac
echo "curl: (22) The requested URL returned error: 404" >&2
exit 22
EOF

# FAKE_GH is "out" (logged out), "in" (logged in) or "bad" (verification fails).
cat > "$work/gh/gh" <<'EOF'
#!/bin/sh
case "$1 $2 $FAKE_GH" in
    "auth token out") exit 1 ;;
    "auth token "*|"attestation verify in") exit 0 ;;
    "attestation verify out") echo "please run: gh auth login" >&2; exit 4 ;;
esac
echo "Error: verifying with issuer failed" >&2
exit 1
EOF
chmod +x "$work/curl/curl" "$work/gh/gh"

die() {
    printf 'FAIL %s: %s\n%s\n' "$label" "$1" "$out" >&2
    exit 1
}

# run LABEL STATUS HOME_NAME GH_MODE [VERSION]
# GH_MODE "none" leaves gh off PATH. Sets $out to the installer's output.
run() {
    label=$1 want=$2 home=$work/$3 mode=$4 path=$work/curl:$work/tools
    shift 4
    [ "$mode" = none ] || path=$work/curl:$work/gh:$work/tools
    mkdir -p "$home"
    status=0
    out=$(cat "$script" | HOME=$home SHELL=/bin/sh PATH=$path FAKE_GH=$mode FAKE_CURL_FAIL=$fail \
        "$shell" -s -- "$@" 2>&1) || status=$?
    [ "$status" -eq "$want" ] || die "expected exit status $want, not $status"
    if [ "$want" -eq 0 ]; then
        [ "$("$home/.local/bin/marrow" --version)" = "marrow $version" ] || die "marrow is not installed"
    else
        [ ! -e "$home/.local/bin/marrow" ] || die "marrow was installed"
    fi
    echo "ok $label"
}

says() {
    case $out in *"$1"*) ;; *) die "expected: $1" ;; esac
}

fail=none
run "latest version without gh" 0 absent none
says "not checked because GitHub CLI (gh) is not installed"

run "named version with gh logged out" 0 logged-out out "$version"
says "not checked because GitHub CLI (gh) is not logged in"

run "second install with gh logged in" 0 logged-out in "v$version"
says "GitHub build attestation verified."
case $out in *"not checked"*) die "a verified install said provenance was not checked" ;; esac

run "failing attestation" 1 refused bad
says "build provenance check failed for $name"

run "missing release" 1 refused none 0.0.0
says "could not download marrow-v0.0.0-$target.tar.gz from https://github.com/"
fail='*marrow-latest*'
run "latest version lookup fails" 1 refused none
says "could not download the latest Marrow version from https://raw.githubusercontent.com/"
fail='*.sha256'
run "checksum download fails" 1 refused none
says "could not download $name.sha256 from https://github.com/"

fail=none
echo corrupt >> "$work/release/$name"
run "corrupted archive" 1 refused in
says "SHA-256 mismatch for $name"
echo "All installer tests passed."
