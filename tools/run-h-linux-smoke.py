#!/usr/bin/env python3
"""Check the VS Linux boot fixture and retain its full UART transcript."""

import argparse
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    # The simulator writes one UART byte at a time. Flush completed lines even
    # when stdout is redirected into a pipe.
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("expected simulator command")
    args.log.parent.mkdir(parents=True, exist_ok=True)
    entry = timer = clock = False
    failure_lines = 0
    pending_uart = ""
    with args.log.open("w") as log, subprocess.Popen(
        ["stdbuf", "-oL", *command],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
    ) as sim:
        try:
            for line in sim.stdout:
                print(line, end="", flush=True)
                log.write(line)
                log.flush()
                # +TRACE_TRAP can arrive between any two UART bytes.
                # Keep the raw log and match markers on reconstructed UART.
                prefix, trace, _ = line.partition("[TRAP] ")
                if trace:
                    pending_uart += prefix
                    continue
                line, pending_uart = pending_uart + line, ""
                entry |= "MINTS-H-LINUX: VS entry, G-stage Sv39x4" in line
                timer |= "MINTS-H-LINUX: virtual timer injected" in line
                clock |= "clocksource: Switched to clocksource riscv_clocksource" in line
                if failure_lines:
                    failure_lines -= 1
                    if not failure_lines:
                        return 1
                elif "MINTS-H-LINUX-FAIL" in line:
                    failure_lines = 4
                elif "BUSYBOX-TEST-FAIL" in line or "Kernel panic" in line:
                    return 1
                elif line.strip() == "BUSYBOX-TEST-PASS":
                    if entry and timer and clock:
                        print("H-LINUX-SMOKE-PASS", flush=True)
                        return 0
                    print("Missing VS entry, virtual timer, or hardware clocksource evidence", flush=True)
                    return 1
        finally:
            if sim.poll() is None:
                sim.terminate()
                try:
                    sim.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    sim.kill()
    print("Simulator stopped without reaching BUSYBOX-TEST-PASS", flush=True)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
