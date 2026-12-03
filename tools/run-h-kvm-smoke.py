#!/usr/bin/env python3
"""Monitor the Linux console and verify the requested smoke markers."""
import argparse
from pathlib import Path
import re
import subprocess


TRACE_LINE = re.compile(r"\[(?:TRAP|RECENT|MEM-WATCH|RETIRE)\] ")
RVV_MARKERS = {
    "RVV-DISCOVERY-PASS vlenb=16",
    "RVV-C-WORKLOAD-PASS lengths=12",
    "RVV-CONTEXT-PASS tasks=2 rounds_per_task=8 registers=32 csrs=4",
    "RVV-SIGNAL-PASS deliveries=8 registers=32 csrs=4",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--host-only", action="store_true")
    parser.add_argument("--vector", action="store_true", help="require the host/guest vector context probe")
    standalone = parser.add_mutually_exclusive_group()
    standalone.add_argument("--plain-linux", action="store_true", help="check a non-virtualized BusyBox boot")
    standalone.add_argument("--rvv-userspace", action="store_true", help="check standalone Linux RVV workloads")
    standalone.add_argument("--discovery-negative", action="store_true", help="require the baseline Linux probe to reject candidate extensions")
    parser.add_argument("--candidate-discovery", action="store_true", help="require the V/B/Zicboz candidate probe in the RVV workload")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("expected simulator command")
    if (args.plain_linux or args.rvv_userspace or args.discovery_negative) and (args.host_only or args.vector):
        parser.error("a standalone Linux check cannot be combined with KVM checks")
    if args.candidate_discovery and not args.rvv_userspace:
        parser.error("--candidate-discovery requires --rvv-userspace")
    args.log.parent.mkdir(parents=True, exist_ok=True)
    api = host = guest = busybox = False
    vector = not args.vector
    pending_uart = ""
    expected_rvv = set(RVV_MARKERS)
    if args.candidate_discovery:
        expected_rvv.add("RVA23-DISCOVERY-PASS V/B/Zicboz block=64")
    with args.log.open("w") as log, subprocess.Popen(
        ["stdbuf", "-oL", *command],
        stdin=subprocess.DEVNULL if (args.rvv_userspace or args.discovery_negative) else None, stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True, errors="replace",
    ) as sim:
        try:
            for raw in sim.stdout:
                print(raw, end="", flush=True)
                log.write(raw)
                log.flush()
                trace = TRACE_LINE.search(raw)
                if trace:
                    pending_uart += raw[:trace.start()]
                    continue
                line, pending_uart = (pending_uart + raw).strip(), ""
                if any(m in line for m in ("MINTS-KVM-FAIL", "Kernel panic", "Oops [#", "BUSYBOX-TEST-FAIL")):
                    return 1
                if args.plain_linux and line == "BUSYBOX-TEST-PASS":
                    return 0
                if args.discovery_negative:
                    if line.startswith("RVA23-DISCOVERY-NEGATIVE-FAIL"):
                        return 1
                    if line == "RVA23-DISCOVERY-NEGATIVE-PASS no V/B/Zicboz":
                        return 0
                    continue
                if args.rvv_userspace:
                    if line.startswith("RVV-TEST-FAIL"):
                        return 1
                    expected_rvv.discard(line)
                    if line == "RVV-TEST-PASS":
                        if expected_rvv:
                            print(f"Missing RVV subtest markers: {sorted(expected_rvv)!r}", flush=True)
                            return 1
                        return 0
                    continue
                api |= line == "MINTS-KVM: /dev/kvm API 12"
                host |= api and line == "KVM-HOST-SMOKE-PASS"
                vector |= host and line == "KVM-VECTOR-CONTEXT-PASS"
                guest |= host and vector and line == "KVM-GUEST-BOOT-BEGIN"
                busybox |= guest and line == "BUSYBOX-TEST-PASS"
                if args.host_only and host and vector:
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
    print("Linux smoke test did not reach the requested pass marker.", flush=True)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
