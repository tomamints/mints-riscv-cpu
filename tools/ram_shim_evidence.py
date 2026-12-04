"""Check that a requested simulation RAM schedule was actually applied."""

import argparse
import re
from pathlib import Path


FIELDS = ("SEED", "READY_MAX", "RSP_MIN", "RSP_MAX", "REFRESH_PERIOD", "REFRESH_LEN")
SCHEDULE = re.compile(r"RAM_SHIM seed=(\d+) ready_max=(\d+) rsp=(\d+)\.\.(\d+) refresh=(\d+)/(\d+)")


def check_schedule(arguments, lines):
    """Return a diagnostic if an explicit latency argument was not observed."""
    expected = {}
    for argument in arguments:
        option, sep, value = argument.partition("=")
        field = option.removeprefix("+RAM_SHIM_")
        if field == option or field not in FIELDS:
            continue
        if not sep or not re.fullmatch(r"[0-9]+", value):
            return f"invalid RAM latency option {argument!r}"
        value = int(value)
        if expected.setdefault(field, value) != value:
            return f"conflicting RAM latency options for {option}"
    if not expected:
        return None

    for line in lines:
        match = SCHEDULE.fullmatch(line.strip())
        if match:
            observed = dict(zip(FIELDS, map(int, match.groups())))
            mismatches = [f"{key}: requested {value}, observed {observed[key]}"
                          for key, value in expected.items() if observed[key] != value]
            return f"RAM latency schedule mismatch ({'; '.join(mismatches)})" if mismatches else None
    return "no RAM_SHIM schedule marker (build with RAM_LATENCY_SHIM=1)"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("sim_arg", nargs="*")
    args = parser.parse_args()
    with args.log.open(encoding="utf-8", errors="replace") as log:
        reason = check_schedule(args.sim_arg, log)
    if reason:
        raise SystemExit(f"{args.log}: {reason}")


if __name__ == "__main__":
    main()
