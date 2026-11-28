#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Release 1 from the author. Never patch or vendor the archive.
url=https://www.jhauser.us/arithmetic/HardFloat-1.zip
sha256=6b3757c9fbfa2230c6a2b84605e39372cb589dd7500e979c4f0b8ecc8a03b14b
dest=build/external
mkdir -p "$dest"
tmp=$(mktemp -d "$dest/.hardfloat.XXXXXX")
trap 'rm -r -- "$tmp"' EXIT
if [[ -f "$dest/HardFloat-1.zip" ]]; then
    archive="$dest/HardFloat-1.zip"
else
    archive="$tmp/HardFloat-1.zip"
    curl --fail --location --silent --show-error --max-time 120 "$url" -o "$archive"
fi
python3 - "$sha256" "$archive" "$tmp" <<'PY'
from hashlib import sha256
from pathlib import Path
from sys import argv
from zipfile import ZipFile

expected, archive, output = argv[1:]
actual = sha256(Path(archive).read_bytes()).hexdigest()
if actual != expected:
    raise SystemExit(f"{archive}: SHA-256 mismatch ({actual})")
with ZipFile(archive) as release:
    release.extractall(output)
PY
if [[ "$archive" != "$dest/HardFloat-1.zip" ]]; then
    mv "$archive" "$dest/HardFloat-1.zip"
fi
if [[ ! -e "$dest/HardFloat-1" ]]; then
    mv "$tmp/HardFloat-1" "$dest/"
else
    # Verify that any existing install still matches the pinned release.
    diff -qr "$tmp/HardFloat-1" "$dest/HardFloat-1"
fi
printf '%s\n' "$dest/HardFloat-1"
