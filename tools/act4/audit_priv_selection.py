"""Audit ACT4 selection for the discovery candidate's Bare/Sv39/Sv39x4 modes."""

import argparse
import ast
from pathlib import Path
import re


UNSUPPORTED = {"Sv32", "Sv48", "Sv57"}
REQUIRED = re.compile(r"^# REQUIRED_EXTENSIONS:[ \t]*(.+)$", re.MULTILINE)
UNSUPPORTED_PARAM = re.compile(
    r"^#[ \t]+(SV(?:32|48|57)(?:X4|_VSMODE)_TRANSLATION):[ \t]+true[ \t]*$",
    re.MULTILINE,
)


def unsupported_modes(test_source):
    """Recognize only explicit dependencies on other translation modes."""
    _, start, rest = test_source.partition("##### START_TEST_CONFIG #####")
    header, end, _ = rest.partition("##### END_TEST_CONFIG #####")
    extensions = REQUIRED.search(header)
    if not start or not end or extensions is None:
        raise ValueError("test has no readable ACT4 requirement header")
    required_ext = ast.literal_eval(extensions.group(1))
    if not isinstance(required_ext, list) or not all(isinstance(x, str) for x in required_ext):
        raise ValueError("test extension requirements are not a list of strings")
    return sorted(UNSUPPORTED.intersection(required_ext) | set(UNSUPPORTED_PARAM.findall(header)))


def audit(out, source):
    generated = (out / "generated-cases").read_text().splitlines()
    selected = (out / "selected-cases").read_text().splitlines()
    applicable = []
    inapplicable = []
    for name in generated:
        try:
            reasons = unsupported_modes((source / (name + ".S")).read_text())
        except ValueError as error:
            raise ValueError(f"{name}: {error}") from error
        if reasons:
            inapplicable.append(f"{name}\t{', '.join(reasons)}")
        else:
            applicable.append(name)
    (out / "applicable-cases").write_text("".join(f"{name}\n" for name in applicable))
    (out / "inapplicable-cases.tsv").write_text("".join(f"{name}\n" for name in inapplicable))
    if not applicable or applicable != selected:
        for name in sorted(set(applicable) - set(selected)):
            print(f"Missing applicable case: {name}")
        for name in sorted(set(selected) - set(applicable)):
            print(f"Unexpected selected case: {name}")
        return False
    print(f"ACT4 selection verified: {len(applicable)} applicable out of {len(generated)} generated; "
          f"{len(inapplicable)} require unsupported translation modes")
    return True


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("source", type=Path)
    args = parser.parse_args()
    raise SystemExit(0 if audit(args.out, args.source) else 1)
