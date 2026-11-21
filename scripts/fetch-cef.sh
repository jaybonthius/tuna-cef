#!/usr/bin/env bash
# Downloads, verifies and extracts the CEF minimal binary distribution pinned in
# cef-version.env. Prints the extracted directory.
#
#   scripts/fetch-cef.sh macosarm64|macosx64 DEST_DIR
set -euo pipefail

platform=$1
dest=$2
root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=../cef-version.env
source "$root/cef-version.env"

sha_var="CEF_SHA1_${platform}"
expected_sha1=${!sha_var:?unknown platform $platform}
name="cef_binary_${CEF_VERSION}_${platform}_minimal"
archive="$dest/$name.tar.bz2"
url="https://cef-builds.spotifycdn.com/$(printf '%s' "$name" | sed 's/+/%2B/g').tar.bz2"

mkdir -p "$dest"
if [[ ! -d "$dest/$name" ]]; then
  if [[ ! -f "$archive" ]]; then
    curl --fail --location --retry 3 --silent --show-error -o "$archive.part" "$url" >&2
    mv "$archive.part" "$archive"
  fi
  actual_sha1=$(shasum -a 1 "$archive" | cut -d' ' -f1)
  if [[ "$actual_sha1" != "$expected_sha1" ]]; then
    echo "SHA-1 mismatch for $archive: got $actual_sha1, want $expected_sha1" >&2
    rm -f "$archive"
    exit 1
  fi
  tar -xjf "$archive" -C "$dest"
  rm -f "$archive"
fi
echo "$dest/$name"
