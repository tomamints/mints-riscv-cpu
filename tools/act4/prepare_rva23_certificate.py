"""Adapt the pinned RVA23 reference plan to the MiNTs discovery platform.

The UDB configuration selects what to verify. Listing a mandatory extension
here is not a statement that the RTL implements all its requirements.
"""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parent


def load_sail(path):
    clean = re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*',
                   lambda m: "" if m[0].startswith("//") else m[0], path.read_text())
    return json.loads(clean)


def extension_declarations(path):
    declarations = re.findall(r"^  - \{ name: (\w+),.+\}$", path.read_text(), re.MULTILINE)
    if not declarations:
        raise ValueError(f"No architecture extension declarations in {path}")
    return set(declarations)


def prepare(source, output):
    profile = source / "config/sail/sail-RVA23S64"
    source_udb = profile / "sail-RVA23S64.yaml"
    subprocess.run(
        [sys.executable, HERE / "prepare.py", source, output, "--profile", "rv64discoverysupervisor",
         "--external-irq", "--cache-block-bytes", "64", "--svpbmt", "--sscofpmf", "--zicclsm"],
        check=True,
    )
    udb = output / "mints-rv64.yaml"
    existing = extension_declarations(udb)
    required = extension_declarations(source_udb)
    added = []
    for line in source_udb.read_text().splitlines():
        decl = re.match(r"  - \{ name: (\w+),", line)
        if decl and decl[1] not in existing:
            added.append(line)
    text = udb.read_text().replace("implemented_extensions:\n", "implemented_extensions:\n" +
                                   "\n".join(added) + "\n")
    # The guest has readable and writable VS state bits in vsstatus.
    if text.count("  VSSTATUS_VS_EXISTS: false") != 1:
        raise ValueError("Expected the probe's original VSSTATUS_VS_EXISTS parameter")
    text = text.replace("  VSSTATUS_VS_EXISTS: false", "  VSSTATUS_VS_EXISTS: true")
    text = re.sub(r"^description:.*$", "description: MiNTs RVA23S64 candidate under test", text,
                  flags=re.MULTILINE)
    udb.write_text(text)
    if not required <= extension_declarations(udb):
        raise ValueError("RVA23 reference declarations missing from the test configuration")

    sail_path = output / "sail.json"
    sail = load_sail(sail_path)
    reference = load_sail(profile / "sail.json")
    sail["base"]["privileged_isa_version"] = reference["base"]["privileged_isa_version"]
    if sail["base"]["privileged_isa_version"] != "Privileged_ISA_1_13":
        raise ValueError("Expected the RVA23 version 1.13 Sail reference")
    for name in required:
        parts = sail["extensions"].get(name)
        ref_parts = reference["extensions"].get(name)
        if isinstance(parts, dict) and isinstance(ref_parts, dict) and ref_parts.get("supported") is True:
            parts["supported"] = True
    sail_path.write_text(json.dumps(sail, indent=2) + "\n")
    macros = output / "rvmodel_macros.h"
    macros.write_text(macros.read_text() + "\n" + (HERE / "rvmodel_cert_console.h").read_text())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    prepare(args.source, args.output)
