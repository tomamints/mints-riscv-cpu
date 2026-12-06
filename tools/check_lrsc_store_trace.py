#!/usr/bin/env python3
"""Check delayed-RAM trace events from the rv64_pma_window.S store/LR/SC sequence."""

import argparse
import re
from pathlib import Path


TRACE = re.compile(
    r"^RAM_SHIM_TRACE cyc=(\d+) ev=(ACC|ISS|DRSP|URSP) wen=([01]) "
    r"addr=([0-9a-f]+) wdata=([0-9a-f]+) wmask=([0-9a-f]+)(?: rdata=([0-9a-f]+))?$"
)


def check(text, window):
    # Trace addresses are offsets from the physical RAM base. The VS fixture
    # reaches these same physical words through a different guest address.
    target = window - 0x80000000 + 0xc0
    events = {phase: [] for phase in ("ACC", "ISS", "DRSP", "URSP")}
    for line in text.splitlines():
        m = TRACE.fullmatch(line)
        if not m:
            continue
        cyc, phase, wen, addr, data, mask, reply = m.groups()
        addr = int(addr, 16)
        if addr in (target, target + 4):
            events[phase].append((int(cyc), int(wen), addr, int(data, 16), int(mask, 16),
                                  None if reply is None else int(reply, 16)))
    counts = {phase: len(rows) for phase, rows in events.items()}
    if any(count != 12 for count in counts.values()):
        raise ValueError(f"expected 12 events per phase, got {counts}")

    cases = (
        (0, 0x0f, 0x4a192bcd80000000, 0x4a192bcd80000001),
        (4, 0xf0, 0x80000000b19d2f44, 0x80000001b19d2f44),
        (0, 0xff, 0x12345678ffffffff, 0x1234567900000000),
    )
    completed = None
    for i, (lane, mask, initial, final) in enumerate(cases):
        expected = (
            (1, target, 0xff, initial),
            (0, target + lane, 0, initial),
            (1, target + lane, mask, final),
            (0, target, 0, final),
        )
        for j, (write, addr, be, value) in enumerate(expected):
            acc, issue, ram_reply, upstream_reply = (rows[4 * i + j] for rows in events.values())
            accepted, issued, answered, returned = (row[0] for row in (acc, issue, ram_reply, upstream_reply))
            label = f"pair {i + 1}, transaction {j + 1}"
            if not accepted < issued < answered < returned or (completed is not None and completed > accepted):
                raise ValueError(f"{label}: request or response out of order")
            if (acc[1], acc[2], acc[4]) != (write, addr, be) or any(
                row[1:5] != acc[1:5] for row in (issue, ram_reply, upstream_reply)
            ):
                raise ValueError(f"{label}: request kind, address, data or byte mask mismatch")
            if write:
                byte_bits = sum(0xff << (8 * byte) for byte in range(8) if be & (1 << byte))
                if (acc[3] & byte_bits) != (value & byte_bits):
                    raise ValueError(f"{label}: selected write bytes differ")
            elif ram_reply[5] != value or upstream_reply[5] != value:
                raise ValueError(f"{label}: RAM readback differs")
            completed = returned
    return len(cases)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("window", type=lambda value: int(value, 0), help="PMA_TEST_BASE used for the ELF")
    args = parser.parse_args()
    try:
        num_pairs = check(args.log.read_text(), args.window)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"LRSC-STORE-TRACE-FAIL: {exc}\n")
    print(f"LRSC-STORE-TRACE-PASS: {num_pairs} pairs at {args.window:#x}")


if __name__ == "__main__":
    main()
