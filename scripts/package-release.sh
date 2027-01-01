#!/bin/sh
# Run from the repository root with the pinned Blood toolchain on PATH.
set -eu

tag=${1:?usage: package-release.sh vX.Y.Z target}
target=${2:?missing target}
archive="marrow-$tag-$target.tar.gz"
mkdir -p target/release
stage=$(mktemp -d "$PWD"/target/stage.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/bin"
BLOOD_JOBS=1 BLOOD_CPU=generic blood build marrow.main --release -o "$stage/bin/marrow"
actual=$("$stage/bin/marrow" --version)
echo "$actual ($target)"
[ "$actual" = "marrow ${tag#v}" ] || { echo "Version mismatch for $tag" >&2; exit 1; }

cp -R packages "$stage/"
COPYFILE_DISABLE=1 tar -czf "target/release/$archive" -C "$stage" bin/marrow packages
cd target/release
shasum -a 256 "$archive" > "$archive.sha256"
cat "$archive.sha256"
