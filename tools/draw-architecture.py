#!/usr/bin/env python3
"""Draw the MiNTs-CPU architecture diagrams (SVG) from one shared layout.

  Docs/images/architecture_simulation.svg  Verilator SoC, highlighting the units
                                           added by the opt-in discovery build
                                           (EXPERIMENTAL_RVA23_DISCOVERY=1)
  Docs/images/architecture_fpga.svg        DE0-CV board SoC: the shared RTL subset
                                           plus the board-specific substitutions

Conceptual block diagrams: buses, handshakes and arbitration are simplified.
Placement follows the RTL: src/core.sv (pipeline stages), src/inst_fetcher.sv
(I side), src/memunit.sv (D side), rtl/mmu/address_translation.sv (TLB and
walkers, instantiated once per side), src/top.sv (core_top: D-cache, AMO unit,
I/D arbiter, MMIO controller, CPU/DMA RAM arbiter) and
fpga/de0-cv/soc/rtl/de0cv_soc_core.sv (board RAM path and loader).

Every block carries a tag:
  "both"  shared RTL, present in every build
  "opt"   opt-in experimental RTL (scalar FP, vector, H, bit-manipulation);
          enabled together by the discovery simulation build, never in the FPGA build
  "sim"   simulation platform only; the FPGA view shows its board substitute
  "fpga"  DE0-CV board only
The output is deterministic: running the script twice gives identical files.

Usage: python3 tools/draw-architecture.py
"""
from pathlib import Path
from xml.sax.saxutils import escape

W, H = 1280, 1590
FONT = "Helvetica, Arial, sans-serif"

STYLE = {
    "core":   ("#eef6ee", "#4f8a4f"),
    "fetch":  ("#e9f1fb", "#3d6fb0"),
    "mem":    ("#fdf3e6", "#b8711a"),
    "mmu":    ("#f3eefb", "#7a55b5"),
    "bus":    ("#f4f4f4", "#666666"),
    "verify": ("#eef3f8", "#4a6785"),
    "board":  ("#fff1ec", "#c0532b"),
}
OPT_FILL, OPT_LINE = "#fff7df", "#a8780a"
GREY_FILL, GREY_LINE, GREY_TEXT = "#f6f6f6", "#c4c4c4", "#9d9d9d"
SIM_LINE = "#2f6f9f"

LABEL, DETAIL = 15.5, 13          # box label / detail font sizes (px)

VIEWS = {
    "sim": {
        "file": "architecture_simulation.svg",
        "title": "MiNTs-CPU architecture: Verilator SoC with the opt-in discovery units",
        "subtitle": ["In-order RV64IMAC core with M/S/U privilege, Sv39 and PMP. Amber dashed units are opt-in RTL, off by",
                     "default and enabled together by the EXPERIMENTAL_RVA23_DISCOVERY=1 simulation build (not a full RVA23S64 claim)."],
        "desc": "Block diagram of the MiNTs-CPU Verilator system-on-chip. The in-order five-stage pipeline "
                "(IF, ID, EX, MEM, WB) is shown with its I-side translation, I-cache and branch predictor, the "
                "integer units in EX, and the load/store unit, D-side translation and CSR unit in MEM. Opt-in units, "
                "off by default and enabled together by the discovery simulation build, are highlighted: bit-manipulation in the ALU, the "
                "scalar floating-point unit, the vector unit and hypervisor state in MEM, and the guest TLB with "
                "VS-stage Sv39 and G-stage Sv39x4 walkers in each translation unit. Below the core, the D-cache with "
                "store buffer, AMO unit and I/D arbiter lead across the platform boundary to the MMIO controller, the "
                "devices, and a RAM arbiter where CPU and DMA traffic meet before the RAM model. Verification "
                "harnesses and software are shown separately, followed by a table of the four build profiles.",
        "bp": "PHT 128 · BTB 32 · RAS 8",
        "tlb": "8",
        "icache": "4 KiB, 32 B lines (default)",
        "dcache": "4 KiB (default), write-through",
        "sb": "store buffer: 4 (default)",
    },
    "fpga": {
        "file": "architecture_fpga.svg",
        "title": "MiNTs-CPU architecture: DE0-CV FPGA build",
        "subtitle": ["The validated board profile uses the shared RV64IMAC core and core_top. Grey dashed units are",
                     "opt-in simulation RTL left out of this build; red blocks are board substitutions and additions."],
        "desc": "Block diagram of the MiNTs-CPU DE0-CV FPGA build. The shared in-order five-stage pipeline, its "
                "Sv39 translation and PMP, the 1 KiB I-cache and D-cache, AMO unit, I/D arbiter, MMIO controller, "
                "ACLINT, PLIC, DMA engine and CPU/DMA RAM arbiter are the same RTL as in simulation. The opt-in "
                "scalar floating-point, vector, hypervisor and bit-manipulation units are greyed out because they are "
                "not part of this build, and the branch predictor is present but disabled. Board substitutions are "
                "highlighted: the physical UART, the board I/O window with GPIO, VGA text and microSD, and the RAM "
                "port, which leaves core_top for a JTAG loader multiplexer and the SDRAM adapter, bridge and "
                "controller in front of 64 MiB of SDRAM, clocked at 20 MHz by the board PLL.",
        "bp": "present, disabled (BP_ENABLE=0)",
        "tlb": "2",
        "icache": "1 KiB, 32 B lines, M10K",
        "dcache": "1 KiB, write-through, M10K",
        "sb": "store buffer: 4",
    },
}


def text_width(s, size, bold=False):
    """Conservative width estimate for Helvetica/Arial (used for layout checks)."""
    narrow = set("iljtf.,:;'|!()[] ·")
    wide = set("MWmw@%")
    w = 0.0
    for ch in s:
        if ch in narrow:
            w += 0.32
        elif ch in wide:
            w += 0.86
        elif ch.isupper() or ch.isdigit():
            w += 0.66
        else:
            w += 0.56
    return w * size * (1.07 if bold else 1.0)


class Svg:
    def __init__(self, view):
        self.view = view
        self.cfg = VIEWS[view]
        self.out = []

    # ---- primitives -------------------------------------------------------
    def text(self, x, y, s, size=13, weight="normal", color="#222", anchor="middle", italic=False):
        style = ' font-style="italic"' if italic else ""
        bold = ' font-weight="bold"' if weight == "bold" else ""
        self.out.append(f'<text x="{x:g}" y="{y:.1f}" font-size="{size:g}"{bold} fill="{color}" '
                        f'text-anchor="{anchor}" dominant-baseline="middle"{style}>{escape(s)}</text>')

    def rect(self, x, y, w, h, fill, stroke, rx=6, sw=1.5, dash=None):
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.out.append(f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="{rx}" fill="{fill}" '
                        f'stroke="{stroke}" stroke-width="{sw}"{d}/>')

    def pill(self, right, cy, label, color):
        bw = text_width(label, 9.5, True) + 12
        self.rect(right - bw, cy - 8, bw, 16, color, color, rx=8, sw=1)
        self.text(right - bw / 2, cy + 0.5, label, 9.5, "bold", "#ffffff")
        return bw

    def state(self, tag):
        """'on', 'opt' (highlighted opt-in), 'off' (absent from this build)."""
        if tag == "both" or tag == self.view:
            return "on"
        if tag == "opt":
            return "opt" if self.view == "sim" else "off"
        return "off"

    def group(self, x, y, w, h, label, kind, note=None):
        fill, line = STYLE[kind]
        self.rect(x, y, w, h, fill, line, rx=12, sw=2)
        self.text(x + 14, y + 19, label, 15.5, "bold", line, "start")
        assert text_width(label, 15.5, True) + 28 < w, label
        if note:
            self.text(x + w - 14, y + 19, note, 12, "normal", line, "end", italic=True)
            assert text_width(label, 15.5, True) + text_width(note, 12) + 44 < w, (label, note)

    def box(self, x, y, w, h, label, kind, tag="both", detail=None, off_detail=None, pill=None):
        st = self.state(tag)
        fill, line = "#ffffff", STYLE[kind][1]
        dash, sw = None, 1.5
        if st == "opt":
            fill, line, dash, sw = OPT_FILL, OPT_LINE, "6 3", 2
        elif st == "off":
            fill, line, dash = GREY_FILL, GREY_LINE, "6 4"
        elif tag == "fpga":
            fill, sw = "#fff7f3", 2.2
        elif tag == "sim" and self.view == "sim":
            sw = 1.8
        self.rect(x, y, w, h, fill, line, rx=7, sw=sw, dash=dash)
        if st == "off" and off_detail is not None:
            detail = off_detail
        label_col = "#1f1f1f" if st != "off" else GREY_TEXT
        detail_col = "#444444" if st != "off" else GREY_TEXT
        rows = [(l, LABEL, "bold", label_col) for l in label.split("\n")]
        if detail:
            rows += [(l, DETAIL, "normal", detail_col) for l in detail.split("\n")]
        for l, sz, wt, _ in rows:
            assert text_width(l, sz, wt == "bold") + 10 <= w, f"text too wide for box: {l!r}"
        heights = [sz * 1.22 for _, sz, _, _ in rows]
        assert sum(heights) + 6 <= h, f"text too tall for box: {label!r}"
        yy = y + h / 2 - sum(heights) / 2
        for (l, sz, wt, col), hh in zip(rows, heights):
            self.text(x + w / 2, yy + hh / 2, l, sz, wt, col)
            yy += hh
        if pill is None:
            pill = {"opt": "OPT-IN", "off": None}.get(st)
            if st == "on" and tag == "fpga":
                pill = "BOARD"
            if st == "on" and tag == "sim":
                pill = "SIM"
        if pill:
            color = {"OPT-IN": OPT_LINE, "BOARD": STYLE["board"][1], "SIM": SIM_LINE}[pill]
            self.pill(x + w - 6, y - 3, pill, color)

    def arrow(self, pts, color="#555555", label=None, lpos=None, dashed=False, both=False, anchor="middle"):
        d = "M " + " L ".join(f"{x:g} {y:g}" for x, y in pts)
        dash = ' stroke-dasharray="6 4"' if dashed else ""
        mid = MARKERS[color]
        start = f' marker-start="url(#{mid})"' if both else ""
        self.out.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="1.8"{dash}{start} '
                        f'marker-end="url(#{mid})"/>')
        if label:
            lx, ly = lpos
            bw = text_width(label, 12) + 10
            bx = {"middle": lx - bw / 2, "start": lx - 5, "end": lx - bw + 5}[anchor]
            self.out.append(f'<rect x="{bx:.1f}" y="{ly - 9}" width="{bw:.1f}" height="18" rx="3" '
                            f'fill="#ffffff" fill-opacity="0.94"/>')
            self.text(lx, ly, label, 12, "normal", color, anchor)

    def render(self):
        c = self.cfg
        pre = self.view
        head = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" '
                f'role="img" aria-labelledby="{pre}-title {pre}-desc" font-family="{FONT}">',
                f'<title id="{pre}-title">{escape(c["title"])}</title>',
                f'<desc id="{pre}-desc">{escape(c["desc"])}</desc>',
                "<defs>"]
        for color, mid in sorted(MARKERS.items(), key=lambda kv: kv[1]):
            head.append(f'<marker id="{mid}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
                        f'markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" '
                        f'fill="{color}"/></marker>')
        head += ["</defs>", f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
        return "\n".join(head + self.out + ["</svg>"]) + "\n"


# arrow colours -> marker ids (one marker per colour)
ARROW_I, ARROW_D, ARROW_BUS, ARROW_BOARD, ARROW_OPT = "#3d6fb0", "#b8711a", "#555555", "#c0532b", "#a8780a"
MARKERS = {ARROW_BUS: "arrow-bus", ARROW_I: "arrow-i", ARROW_D: "arrow-d",
           ARROW_BOARD: "arrow-board", ARROW_OPT: "arrow-opt"}


def draw(view):
    s = Svg(view)
    c = s.cfg
    fpga = view == "fpga"
    s.text(W / 2, 32, c["title"], 25, "bold")
    for i, line in enumerate(c["subtitle"]):
        s.text(W / 2, 60 + i * 19, line, 14, "normal", "#555555")

    # ---------------- key ----------------
    ky = 112
    s.rect(20, ky - 14, 1240, 28, "#fafafa", "#e2e2e2", rx=6, sw=1)
    kx = 34
    s.rect(kx, ky - 8, 26, 16, "#ffffff", "#666666", rx=3)
    s.text(kx + 34, ky, "shared RTL (every build)", 12.5, "normal", "#333", "start")
    kx += 230
    if fpga:
        s.rect(kx, ky - 8, 26, 16, GREY_FILL, GREY_LINE, rx=3, dash="6 4")
        s.text(kx + 34, ky, "opt-in RTL, not in this build", 12.5, "normal", "#333", "start")
        kx += 250
        w = s.pill(kx + 50, ky, "BOARD", STYLE["board"][1])
        s.text(kx + 58, ky, "DE0-CV substitution or addition", 12.5, "normal", "#333", "start")
        kx += 300
    else:
        s.rect(kx, ky - 8, 26, 16, OPT_FILL, OPT_LINE, rx=3, dash="6 3", sw=2)
        s.pill(kx + 92, ky, "OPT-IN", OPT_LINE)
        s.text(kx + 100, ky, "off by default; on in the discovery simulation build", 12.5,
               "normal", "#333", "start")
        kx += 510
        s.pill(kx + 34, ky, "SIM", SIM_LINE)
        s.text(kx + 42, ky, "simulation platform only", 12.5, "normal", "#333", "start")
        kx += 210
    s.text(1246, ky, "conceptual; wires simplified", 12, "normal", "#777", "end", italic=True)

    # ---------------- CPU core pipeline ----------------
    s.group(20, 140, 1240, 440, "CPU core: in-order five-stage pipeline (src/core.sv)", "core",
            note="redirects from EX branches and MEM traps refill IF")
    cols = [(36, 256, "IF  fetch", "fetch"), (310, 172, "ID  decode", "core"), (500, 194, "EX  execute", "core"),
            (712, 396, "MEM  memory and system", "mem"), (1126, 118, "WB", "core")]
    for x, w, label, kind in cols:
        fill, line = STYLE[kind]
        s.rect(x, 172, w, 394, fill, line, rx=10, sw=1.5)
        s.text(x + 12, 190, label, 14, "bold", line, "start")
    for (x0, w0, *_), (x1, *_) in zip(cols, cols[1:]):
        s.arrow([(x0 + w0, 190), (x1, 190)])

    rows = [208, 278, 348, 418, 488]
    bh = 58
    # IF: src/inst_fetcher.sv
    s.box(48, rows[0], 232, bh, "Instruction fetcher", "fetch", detail="fetch + issue FIFOs\nRVC expansion")
    s.box(48, rows[1], 232, bh, "Branch predictor", "fetch", detail=c["bp"])
    s.box(48, rows[2], 232, bh, "I-side translation", "mmu", detail=f"ITLB {c['tlb']} entries + walker")
    s.box(48, rows[3], 232, bh, "I-cache", "fetch", detail=c["icache"])
    s.box(48, rows[4], 232, bh, "PMP fetch + issue", "mmu", detail="execute-permission checks")
    # ID
    s.box(322, rows[0], 148, bh, "Decoder", "core", detail="RV64IMAC")
    s.box(322, rows[1], 148, bh, "Integer regs", "core", detail="32 × 64-bit")
    s.box(322, rows[2], 148, bh, "Hazard control", "core", detail="forwarding, stalls")
    # EX
    s.box(512, rows[0], 170, bh, "ALU", "core", detail="integer ops, address")
    s.box(512, rows[1], 170, bh, "Branch unit", "core", detail="resolve, redirect IF")
    s.box(512, rows[2], 170, bh, "Mul / Div", "core", detail="M extension")
    s.box(512, rows[3], 170, bh, "Bit-manipulation", "core", tag="opt", detail="Zba / Zbb / Zbs in ALU",
          off_detail="not in FPGA build")
    # MEM: memunit, csrunit, FP and vector units all hang off the MEM stage in core.sv
    lx, rx, mw = 724, 918, 178
    s.box(lx, rows[0], mw, bh, "D-side translation", "mmu", detail=f"DTLB {c['tlb']} entries + walker")
    s.box(lx, rows[1], mw, bh, "PMP data check", "mmu", detail="load / store / AMO")
    s.box(lx, rows[2], mw, bh, "FENCE / FENCE.I", "mem", detail="drain store buffer\n+ AMO before refetch")
    s.box(lx, rows[3], mw, bh, "Load / store unit", "mem", detail="memunit: align, split,\nAMO / LR / SC issue")
    s.box(rx, rows[0], mw, bh, "CSR unit", "core", detail="M/S/U, traps, interrupts,\nsatp, PMP CSRs")
    s.box(rx, rows[1], mw, bh, "Hypervisor state", "core", tag="opt", detail="VS/VU modes, hgatp,\nvsatp, guest traps",
          off_detail="not in FPGA build")
    s.box(rx, rows[2], mw, bh, "Scalar FP unit", "core", tag="opt", detail="F / D, Zfhmin, Zfa;\nwrites FPRs in MEM",
          off_detail="not in FPGA build")
    s.box(rx, rows[3], mw, bh + 74, "Vector unit", "core", tag="opt",
          detail="VLEN 128, 32 vregs\ninteger + FP elements\nloads / stores via\nload / store unit",
          off_detail="not in FPGA build")
    if not fpga:
        s.arrow([(rx, rows[3] + 31), (lx + mw, rows[3] + 31)], color=ARROW_OPT, dashed=True)
    # WB
    s.box(1136, rows[0], 98, bh, "GPR write", "core", detail="integer" if fpga else "incl. FP→int")
    s.box(1136, rows[1], 98, bh, "Retire", "core", detail="minstret")
    s.box(1136, rows[2], 98, bh, "Counters", "core", detail="cycle, instret")

    # ---------------- CPU memory path (top.sv, CPU side of the boundary) ----------------
    s.group(20, 604, 846, 236, "CPU memory path (core_top, CPU side)", "mem")
    s.box(36, 664, 210, 92, "I/D memory\narbiter", "bus", detail="D first; low-priority\nD yields to I")
    s.box(328, 664, 190, 92, "AMO unit", "mem", detail="LR/SC, AMO RMW;\nmatching DMA writes\nclear reservation")
    s.box(620, 664, 230, 92, "D-cache", "mem", detail=f"{c['dcache']}\n{c['sb']}\nuncached I/O bypass")
    s.arrow([(620, 710), (518, 710)], color=ARROW_D)
    s.arrow([(328, 710), (246, 710)], color=ARROW_D)
    # IF -> arbiter: I-cache refills and I-side PTE reads share the fetcher's single memory port
    s.arrow([(141, rows[4] + bh), (141, 664)], color=ARROW_I,
            label="I-cache refills + I-side PTE reads", lpos=(152, 646), anchor="start")
    # memunit -> D-cache: loads, stores and D-side PTE reads
    s.arrow([(800, rows[3] + bh), (800, 664)], color=ARROW_D,
            label="loads, stores + D-side PTE reads", lpos=(788, 646), anchor="end")
    s.text(160, 794, "Each translation unit's walker reads PTEs through its own side: I side ahead of I-cache",
           12, "normal", "#666", "start", italic=True)
    s.text(160, 812, "refills on the fetch port; D side through the load/store unit and D-cache.",
           12, "normal", "#666", "start", italic=True)

    # ---------------- Translation and protection detail ----------------
    s.group(882, 604, 378, 236, "Translation + PMP (per I and D side)", "mmu")
    s.box(896, 638, 172, 54, "TLB", "mmu", detail=f"{c['tlb']} entries, Sv39 leaves")
    s.box(1076, 638, 170, 54, "Sv39 walker", "mmu", detail="hardware PTE reads")
    s.box(896, 700, 172, 54, "Walker PMP", "mmu", detail="checks each PTE read")
    s.box(1076, 700, 170, 54, "PMP decode", "mmu", detail="8 entries, shared")
    s.box(896, 762, 172, 64, "Guest TLB", "mmu", tag="opt", detail="8 entries, VA → PA", off_detail="not in FPGA")
    s.box(1076, 762, 170, 64, "Two-stage walk", "mmu", tag="opt", detail="VS Sv39 → G Sv39x4",
          off_detail="not in FPGA")

    # ---------------- platform boundary ----------------
    by = 858
    s.out.append(f'<line x1="20" y1="{by}" x2="1260" y2="{by}" stroke="#333" stroke-width="1.6" '
                 f'stroke-dasharray="10 6"/>')
    s.rect(1000, by - 11, 248, 22, "#ffffff", "#ffffff", rx=0, sw=0)
    s.text(1124, by, "▲ CPU   ·   SoC platform ▼", 13, "bold", "#333")
    s.arrow([(141, 756), (141, 916)], label="single CPU request bus", lpos=(152, by), anchor="start")

    # ---------------- SoC platform ----------------
    plat = "SoC platform (core_top: src/top.sv)" + (", inside de0cv_soc_core" if fpga else "")
    s.group(20, 876, 1240, 254, plat, "bus")
    s.box(36, 916, 210, 66, "MMIO controller", "bus", detail="physical address decode")
    s.out.append('<path d="M 141 982 L 141 1000" fill="none" stroke="#555555" stroke-width="1.8"/>')
    s.out.append('<path d="M 111 1000 L 921 1000" fill="none" stroke="#555555" stroke-width="1.8"/>')
    devs = [
        ("Boot ROM", "0x0000_1000", "both", None),
        ("ACLINT", "0x0200_0000\nMSWI, MTIMER", "both", None),
        ("PLIC", "0x0C00_0000\nexternal IRQs", "both", None),
        ("UART 16550", "0x1000_0000\nDPI console" if not fpga else "0x1000_0000\n+ 8N1 PHY, 115200", "both",
         "SIM" if not fpga else "BOARD"),
        ("Debug / exit" if not fpga else "Board I/O", "0x4000_0000\nprintf, test exit" if not fpga
         else "0x4000_0000 GPIO,\nVGA queue, microSD\nSPI host", "both", "SIM" if not fpga else "BOARD"),
        ("DMA engine", "0x3000_0000\nregisters", "both", None),
    ]
    for i, (name, detail, tag, pill) in enumerate(devs):
        x = 36 + i * 162
        s.box(x, 1024, 150, 88, name, "bus", tag=tag, detail=detail, pill=pill)
        s.out.append(f'<path d="M {x + 75} 1000 L {x + 75} 1024" fill="none" stroke="#555555" '
                     f'stroke-width="1.8"/>')
    # RAM arbiter: the only place CPU and DMA traffic meet
    s.box(1010, 916, 158, 66, "RAM arbiter", "bus", detail="CPU priority, DMA")
    s.arrow([(246, 940), (1010, 940)], label="RAM window 0x8000_0000 (CPU)", lpos=(560, 940))
    s.arrow([(36 + 5 * 162 + 150, 1068), (1089, 1068), (1089, 982)], color=ARROW_BUS,
            label="DMA master", lpos=(1042, 1068))
    if fpga:
        s.box(1180, 916, 66, 196, "RAM\nport", "board", tag="fpga", detail="to\nboard", pill="BOARD")
    else:
        s.box(1180, 916, 66, 196, "RAM", "bus", tag="sim", detail="128\nMiB\nmodel")
    s.arrow([(1168, 949), (1180, 949)])

    # ---------------- lower band: verification (sim) or board wrapper (fpga) ----------------
    if fpga:
        s.group(20, 1150, 1240, 210, "DE0-CV board wrapper (de0cv_soc_core, de0cv_soc_top): "
                "Cyclone V 5CEBA4F23C7, 20 MHz", "board")
        s.arrow([(1213, 1112), (1213, 1192)], color=ARROW_BOARD)
        s.box(1040, 1192, 206, 66, "RAM owner mux", "board", tag="fpga", detail="loader until release,\nthen CPU")
        s.box(800, 1192, 220, 66, "JTAG boot loader", "board", tag="fpga",
              detail="virtual JTAG mailbox;\nwrite, verify, release")
        s.arrow([(1020, 1225), (1040, 1225)], color=ARROW_BOARD)
        s.box(1040, 1278, 206, 66, "SDRAM adapter", "board", tag="fpga", detail="Membus → 64-bit req")
        s.box(800, 1278, 220, 66, "SDRAM bridge64", "board", tag="fpga", detail="64-bit → 16-bit native")
        s.box(560, 1278, 220, 66, "SDRAM controller", "board", tag="fpga", detail="sdram_native16")
        s.box(320, 1278, 220, 66, "64 MiB SDRAM", "board", tag="fpga", detail="x16 SDR chip")
        s.arrow([(1143, 1258), (1143, 1278)], color=ARROW_BOARD)
        s.arrow([(1040, 1311), (1020, 1311)], color=ARROW_BOARD)
        s.arrow([(800, 1311), (780, 1311)], color=ARROW_BOARD)
        s.arrow([(560, 1311), (540, 1311)], color=ARROW_BOARD)
        s.box(36, 1192, 220, 66, "PLL", "board", tag="fpga", detail="20 MHz CPU clock,\nshifted SDRAM clock")
        s.box(320, 1192, 220, 66, "UART pins", "board", tag="fpga", detail="JP1 header, 2-flop RX sync")
        s.box(560, 1192, 220, 66, "VGA text output", "board", tag="fpga", detail="80 × 30 text, 640 × 480;\nCLOCK_50 video domain")
        s.box(36, 1278, 220, 66, "JTAG CPU snapshots", "board", tag="fpga", detail="read-only debug")
    else:
        s.group(20, 1150, 1240, 210, "Verification and software (separate from the hardware datapath)", "verify",
                note="no arrows: these drive or observe the simulator")
        items = [
            ("Verilator harness", "tb/tb_verilator.cpp: loads\nROM / RAM images, console"),
            ("Pipeline observer", "stage and retire timing;\nsimulation only"),
            ("RAM latency shim", "separate build: delays\nthe RAM port (RAM_LATENCY_SHIM)"),
            ("ACT4 + Spike / Sail", "architectural tests and\nreference comparisons"),
            ("Whisper lockstep", "historical, separate\nlockstep build"),
            ("OpenSBI → Linux", "6.12: BusyBox, RVV, KVM guest;\n6.13: Supm selftest"),
        ]
        for i, (name, detail) in enumerate(items):
            x = 36 + (i % 3) * 410
            y = 1188 + (i // 3) * 82
            s.box(x, y, 392, 70, name, "verify", detail=detail)

    # ---------------- build profiles ----------------
    ty = 1380
    s.group(20, ty, 1240, 196, "Build profiles (selected configurations, not RTL limits)", "bus")
    heads = ["", "Plain Makefile defaults", "Linux simulator rebuild", "Discovery simulation", "DE0-CV FPGA"]
    table = [
        ("Selected by", "make", "tools/run-linux.sh", "EXPERIMENTAL_RVA23_DISCOVERY=1",
         "tools/build-de0cv-soc.sh"),
        ("I / D-cache, line", "4 / 4 KiB, 32 B", "4 / 16 KiB, 32 B", "8 / 32 KiB, 64 B *", "1 / 1 KiB, 32 B"),
        ("Store buf.; I/D TLB", "4; 8 / 8", "8; 8 / 8", "8 *; 8 / 8", "4; 2 / 2"),
        ("Branch predictor", "on", "on", "on", "off"),
        ("RAM, timebase", "128 MiB, 50 MHz", "128 MiB, 50 MHz", "128 MiB, 50 MHz", "64 MiB SDRAM, 20 MHz"),
        ("Opt-in units", "none", "none", "FP, V, H, bit-manip", "none"),
    ]
    xs = [36, 196, 462, 728, 1004]
    hi = 4 if fpga else 3
    s.rect(xs[hi] - 8, ty + 32, (1250 if hi == 4 else xs[hi + 1] - 8) - xs[hi] + 8, 122,
           "#ffffff", STYLE["board"][1] if fpga else OPT_LINE, rx=6, sw=1.8)
    for ci, h in enumerate(heads):
        s.text(xs[ci], ty + 46, h, 13, "bold", "#333", "start")
    for ri, row in enumerate(table):
        yy = ty + 66 + ri * 16
        for ci, v in enumerate(row):
            s.text(xs[ci], yy, v, 12.5, "bold" if ci == 0 else "normal", "#444", "start")
            assert ci == len(row) - 1 or text_width(v, 12.5, ci == 0) < xs[ci + 1] - xs[ci] - 6, v
    s.text(36, ty + 166, "* Newest verified qualification runs add DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8; "
           "the bare opt-in flag keeps the Makefile counts (8 / 8 KiB, store buffer 4).", 12, "normal", "#666", "start", italic=True)
    s.text(36, ty + 183, "The Linux simulator rebuild is the historical CPI and lockstep profile. The DE0-CV board "
           "validates RV64IMAC Linux only; no FP, V or H operation on FPGA is claimed.", 12, "normal", "#666",
           "start", italic=True)
    return s.render()


def main():
    out = Path(__file__).resolve().parent.parent / "Docs" / "images"
    out.mkdir(parents=True, exist_ok=True)
    for view in ("sim", "fpga"):
        path = out / VIEWS[view]["file"]
        path.write_text(draw(view), encoding="utf-8")
        print(path)


if __name__ == "__main__":
    main()
