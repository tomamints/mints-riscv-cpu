#!/usr/bin/env python3
"""Check a failed and retried SC against the delayed RAM write trace."""
import argparse
from dataclasses import dataclass
from pathlib import Path
import re


RAM_BASE = 0x80000000
RETIRE = re.compile(
    r"^\[RETIRE\] cycle=(\d+) order=\d+ pc=([0-9a-f]+) inst=[0-9a-f]+ "
    r"priv=\d+ rd_we=1 rd=\d+ rd_data=([0-9a-f]+) "
    r"mem_valid=1 mem_write=([01]) mem_addr=([0-9a-f]+) "
)
WRITE = re.compile(
    r"^RAM_SHIM_TRACE cyc=(\d+) ev=DRSP wen=1 addr=([0-9a-f]+) "
    r"wdata=([0-9a-f]+) wmask=([0-9a-f]+)"
)


@dataclass(frozen=True)
class Retire:
    cycle: int
    pc: int
    result: int
    wrote: bool
    addr: int


@dataclass(frozen=True)
class Write:
    cycle: int
    addr: int
    data: int
    mask: int


def read_trace(lines):
    retired, writes = [], []
    for line in lines:
        if m := RETIRE.match(line):
            cycle, pc, result, wrote, addr = m.groups()
            retired.append(Retire(int(cycle), int(pc, 16), int(result, 16), wrote == "1", int(addr, 16)))
        if m := WRITE.match(line):
            cycle, addr, data, mask = m.groups()
            writes.append(Write(int(cycle), RAM_BASE + int(addr, 16), int(data, 16), int(mask, 16)))
    return retired, writes


def check_retry(events, writes, *, width, lr_pc, sc_pc, destination, guest=False):
    loop = [e for e in events if e.pc in (lr_pc, sc_pc)]
    for lr, fail, retry, success in zip(loop, loop[1:], loop[2:], loop[3:]):
        if (lr.pc, fail.pc, retry.pc, success.pc) != (lr_pc, sc_pc, lr_pc, sc_pc):
            continue
        if not (lr.result == 5 and fail.result and retry.result == 42 and success.result == 0):
            continue
        if (lr.wrote, fail.wrote, retry.wrote, success.wrote) != (False, False, False, True):
            continue
        if not lr.addr == fail.addr == retry.addr == success.addr:
            continue
        # The guest fixture maps virtual 0x40000000 to guest-physical
        # and then physical 0x80000000. The retire trace reports the VA.
        addr = lr.addr + (0x40000000 if guest else 0)
        beat = addr & ~7
        if not (destination <= beat < destination + 128 and addr == beat + (4 if width == 2 else 0)):
            continue
        if not lr.cycle < fail.cycle < retry.cycle < success.cycle:
            continue
        updates = [w for w in writes if w.addr & ~7 == beat and lr.cycle < w.cycle <= success.cycle]
        if len(updates) != 2:
            continue
        dma, sc = updates
        dma_data = 42 if width == 0 else 0x0000002A0000002A
        sc_data = 43 << (32 if width == 2 else 0)
        mask = (0xFF, 0x0F, 0xF0)[width]
        if ((dma.addr, dma.data, dma.mask) == (beat, dma_data, 0xFF) and dma.cycle <= fail.cycle and
                (sc.addr, sc.data, sc.mask) == (addr, sc_data, mask) and retry.cycle < sc.cycle):
            return lr, dma, fail, retry, sc, success
    raise ValueError("did not find a failed SC with only a DMA write, followed by one exact CPU write")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("width", type=int, choices=(0, 1, 2), help="0=doubleword, 1=low word, 2=high word")
    cli.add_argument("--guest", action="store_true", help="match the guest fixture's virtual alias")
    cli.add_argument("symbols", type=Path, help="nm -n output for the same ELF")
    cli.add_argument("trace", type=Path)
    args = cli.parse_args()
    expected = {"loop_lr", "loop_sc", "dma_destination"}
    symbols = {fields[2]: int(fields[0], 16) for line in args.symbols.read_text().splitlines()
               if len(fields := line.split()) == 3 and fields[2] in expected}
    if symbols.keys() != expected:
        cli.error("missing loop_lr, loop_sc or dma_destination")
    with args.trace.open() as f:
        success_marker = False

        def trace_lines():
            nonlocal success_marker
            for line in f:
                success_marker |= line.strip() == "test success!"
                yield line

        events, writes = read_trace(trace_lines())
    if not success_marker:
        cli.error("trace has no simulator pass marker")
    lr, dma, fail, retry, sc, success = check_retry(
        events, writes, width=args.width, lr_pc=symbols["loop_lr"], sc_pc=symbols["loop_sc"],
        destination=symbols["dma_destination"], guest=args.guest,
    )
    print(f"LRSC_DMA_RETRY_TRACE_PASS guest={int(args.guest)} width={args.width} lr={lr.cycle} dma={dma.cycle} "
          f"failed_sc={fail.cycle} retry_lr={retry.cycle} cpu_write={sc.cycle} successful_sc={success.cycle}")


if __name__ == "__main__":
    main()
