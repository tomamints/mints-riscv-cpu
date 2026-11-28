#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Release 1 from the author. Keep the archive and extracted source intact.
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

# Verilator rejects the redundant net declaration after this ANSI port.
# Only remove that declaration in a separate build copy.
source = Path(output, "HardFloat-1/source/divSqrtRecFN_small.v").read_bytes()
duplicate = b"    wire sqrtOpOut;\r\n"
if source.count(duplicate) != 1:
    raise SystemExit("Unexpected HardFloat div/sqrt source layout")
Path(output, "divSqrtRecFN_small.v").write_bytes(source.replace(duplicate, b"", 1))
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
compat="$dest/HardFloat-1-verilator"
mkdir -p "$compat"
if ! cmp -s "$tmp/divSqrtRecFN_small.v" "$compat/divSqrtRecFN_small.v"; then
    mv "$tmp/divSqrtRecFN_small.v" "$compat/"
fi
printf '%s\n' "$dest/HardFloat-1"
