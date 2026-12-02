#!/usr/bin/env python3
"""Monitor the host KVM console and check the guest BusyBox result."""
import argparse
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--host-only", action="store_true")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("expected simulator command")
    args.log.parent.mkdir(parents=True, exist_ok=True)
    api = host = guest = busybox = False
    pending_uart = ""
    with args.log.open("w") as log, subprocess.Popen(
        ["stdbuf", "-oL", *command], stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True, errors="replace",
    ) as sim:
        try:
            for raw in sim.stdout:
                print(raw, end="", flush=True)
                log.write(raw)
                log.flush()
                prefix, trace, _ = raw.partition("[TRAP] ")
                if trace:
                    pending_uart += prefix
                    continue
                line, pending_uart = (pending_uart + raw).strip(), ""
                if any(m in line for m in ("MINTS-KVM-FAIL", "Kernel panic", "BUSYBOX-TEST-FAIL")):
                    return 1
                api |= line == "MINTS-KVM: /dev/kvm API 12"
                host |= api and line == "KVM-HOST-SMOKE-PASS"
                guest |= host and line == "KVM-GUEST-BOOT-BEGIN"
                busybox |= guest and line == "BUSYBOX-TEST-PASS"
                if args.host_only and host:
                    return 0
                if line == "KVM-GUEST-SMOKE-PASS":
                    return 0 if busybox else 1
        finally:
            if sim.poll() is None:
                sim.terminate()
                try:
                    sim.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    sim.kill()
    print("KVM smoke test did not reach the requested pass marker.", flush=True)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
