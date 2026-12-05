#!/usr/bin/env python3
"""Run a prebuilt Linux LP64D context fixture without rebuilding the simulator."""

import argparse
from pathlib import Path
import subprocess
import sys


REQUIRED = {
    b"LP64D-ABI-PASS",
    b"LP64D-CONTEXT-PASS tasks=2 rounds_per_task=64 fprs_per_task=32 fcsr=checked",
}


MIXED = b"LP64D-MIXED-PASS f32_nanboxed=16 f64=16 per_task"


def replay(command, logfile, require_mixed=False):
    expected = REQUIRED | {MIXED} if require_mixed else REQUIRED
    passed = set()
    logfile.parent.mkdir(parents=True, exist_ok=True)
    with logfile.open("wb") as log, subprocess.Popen(
        command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
    ) as proc:
        try:
            for line in proc.stdout:
                log.write(line)
                log.flush()
                sys.stdout.buffer.write(line)
                sys.stdout.buffer.flush()
                marker = line.strip()
                if marker in expected:
                    passed.add(marker)
                if marker == b"LP64D-TEST-PASS":
                    if passed != expected:
                        raise RuntimeError("Final marker arrived without all required LP64D markers")
                    return 0
                if marker.startswith(b"LP64D-TEST-FAIL") or b"Kernel panic - not syncing" in marker:
                    return 1
            raise RuntimeError("Simulation ended without all required LP64D markers")
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator", type=Path)
    parser.add_argument("bootrom", type=Path)
    parser.add_argument("ram_image", type=Path)
    parser.add_argument("logfile", type=Path)
    parser.add_argument("--require-mixed", action="store_true", help="require the mixed-width register marker")
    args = parser.parse_args()
    command = [args.simulator.resolve(), args.bootrom.resolve(), args.ram_image.resolve(), "0"]
    raise SystemExit(replay(command, args.logfile, args.require_mixed))


if __name__ == "__main__":
    main()
