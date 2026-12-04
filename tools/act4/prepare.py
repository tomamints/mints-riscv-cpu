"""Prepare the MiNTs DUT configuration from the pinned ACT4 Sail template."""

import argparse
import json
from pathlib import Path
import re
import shutil


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--profile", choices=(
        "rv64imac", "rv64pma", "rv64gc", "rv64b", "rv64zfhmin", "rv64zfa", "rv64mop", "rv64scalar",
        "rv64rva23dev", "rv64rva23scalar", "rv64zvbbprobe", "rv64vls32probe", "rv64vls32audit", "rv64vlsaudit", "rv64zvfhminprobe",
        "rv64vopsprobe", "rv64vfixedprobe", "rv64vwideprobe", "rv64vregmoveprobe", "rv64vfwideprobe",
        "rv64vfaudit", "rv64vx32audit", "rv64vxaudit", "rv64vx64fullvprobe", "rv64vfullaudit",
        "rv64hprobe", "rv64sha113probe", "rv64sha113audit",
        "rv64discoverycore", "rv64discoveryfpatomic", "rv64discoverypriv", "rv64discoveryscalar",
        "rv64discoverysupervisor",
    ), default="rv64imac")
    parser.add_argument("--cache-block-bytes", choices=(32, 64), type=int, default=32)
    parser.add_argument("--external-irq", action="store_true")
    parser.add_argument("--svpbmt", action="store_true")
    parser.add_argument("--sscofpmf", action="store_true")
    parser.add_argument("--zicclsm", action="store_true")
    args = parser.parse_args()
    source, output = args.source, args.output
    discovery_scope = {
        "rv64discoverycore": "core",
        "rv64discoveryfpatomic": "FP and atomic",
        "rv64discoverypriv": "privileged memory and counters",
        "rv64discoveryscalar": "scalar extensions",
        "rv64discoverysupervisor": "Supervisor 1.13 requirements",
    }.get(args.profile)
    sha_probe = discovery_scope is not None or args.profile in ("rv64sha113probe", "rv64sha113audit")
    h_probe = args.profile == "rv64hprobe" or sha_probe
    sha_extensions = ("Sha", "Smstateen", "Ssstateen", "Shcounterenw", "Shgatpa", "Shtvala",
                      "Shvsatpa", "Shvstvala", "Shvstvecd", "Sstvala")
    scalar_enabled = sha_probe or args.profile in ("rv64scalar", "rv64rva23scalar")
    rva23dev = sha_probe or args.profile in ("rv64rva23dev", "rv64rva23scalar")
    rva23extra = sha_probe or args.profile == "rv64rva23scalar"
    pma_audit = ("Ziccif", "Ziccrse", "Ziccamoa", "Za64rs", "Za128rs", "Ssccptr", "Sstvala") if args.profile == "rv64pma" else ()
    vls_probe = args.profile == "rv64vls32probe"
    full_v_audit = args.profile == "rv64vfullaudit"
    full_v_probe = sha_probe or full_v_audit or args.profile == "rv64vx64fullvprobe"
    vector_fp_probe = full_v_probe or args.profile in ("rv64zvfhminprobe", "rv64vopsprobe", "rv64vregmoveprobe", "rv64vfwideprobe", "rv64vfaudit")
    vector_probe = vls_probe or vector_fp_probe or args.profile in ("rv64vls32audit", "rv64vlsaudit", "rv64zvbbprobe", "rv64vfixedprobe", "rv64vwideprobe", "rv64vx32audit", "rv64vxaudit")
    fp_enabled = scalar_enabled or vector_fp_probe or args.profile in ("rv64gc", "rv64zfhmin", "rv64zfa")
    zfhmin_enabled = scalar_enabled or vector_fp_probe or args.profile == "rv64zfhmin"
    zfa_enabled = scalar_enabled or args.profile == "rv64zfa"
    mop_enabled = scalar_enabled or args.profile == "rv64mop"
    mop_suites = {"Zimop": "1.0.0", "Zcmop": "1.0.0", "Zihintntl": "1.0.0",
                  "Zihintpause": "2.0.0", "Zicbop": "1.0.0"}
    rva23dev_suites = ("Zicbom", "Zicboz", "Sstc", "Svinval", "Svnapot", "Svade") if rva23dev else ()
    if rva23extra:
        rva23dev_suites += ("Zawrs", "Ssnpm")
    b_enabled = scalar_enabled or args.profile == "rv64b"
    output.mkdir(parents=True, exist_ok=True)
    here = Path(__file__).parent
    for name in ("test_config.yaml", "mints-rv64.yaml", "rvmodel_macros.h"):
        shutil.copyfile(here / name, output / name)
    irq_base = 0x0D000000
    if h_probe:
        config_path = output / "mints-rv64.yaml"
        h_extensions = ('  - { name: H, version: "= 1.0.0" }\n'
                        '  - { name: Svade, version: "= 1.0.0" }\n'
                        '  - { name: Svinval, version: "= 1.0.0" }\n')
        if sha_probe:
            h_extensions += "".join(f'  - {{ name: {name}, version: "= 1.0.0" }}\n' for name in sha_extensions)
        params = (here / "h-probe-params.inc").read_text()
        cfg = (config_path.read_text()
               .replace("MiNTs RV64IMAC with Zicond simulator", "MiNTs experimental H probe")
               .replace("implemented_extensions:\n", "implemented_extensions:\n" + h_extensions)
               .replace("params:\n", "params:\n" + params, 1))
        if sha_probe:
            cfg = (cfg.replace('= 1.12.0', '= 1.13.0')
                   .replace('MiNTs experimental H probe', 'MiNTs Supervisor 1.13 and Sha verification probe')
                   .replace("params:\n", "params:\n  MSTATEEN_ENVCFG_TYPE: rw\n  HSTATEEN_ENVCFG_TYPE: rw\n", 1))

        def h_delegation(match):
            name = match.group(1)
            bits = match.group(2).split(", ")
            for bit in (10, 20, 21, 22, 23) if name == "MEDELEG_DELEGATABLE" else (2, 6, 10):
                bits[bit] = "true"
            return f"  {name}: [{', '.join(bits)}]"

        config_path.write_text(re.sub(
            r"^  (MEDELEG_DELEGATABLE|MIDELEG_DELEGATABLE): \[([^\]]+)\]$",
            h_delegation, cfg, flags=re.MULTILINE))
    if args.profile == "rv64discoverysupervisor":
        config_path = output / "mints-rv64.yaml"
        names = ("Ssu64xl", "Sscounterenw")
        declarations = "".join(f'  - {{ name: {name}, version: "= 1.0.0" }}\n' for name in names)
        config_path.write_text(config_path.read_text().replace(
            "implemented_extensions:\n", "implemented_extensions:\n" + declarations))
    if pma_audit:
        config_path = output / "mints-rv64.yaml"
        audit_extensions = "".join('  - { name: %s, version: "= 1.0.0" }\n' % name for name in pma_audit)
        config_path.write_text(config_path.read_text().replace(
            "implemented_extensions:\n", "implemented_extensions:\n" + audit_extensions))
    if args.external_irq:
        macros = output / "rvmodel_macros.h"
        macros.write_text(f"#define MINTS_ACT4_SIG_ADDR {irq_base + 4:#010x}\n" + macros.read_text())
    if fp_enabled:
        config_path = output / "mints-rv64.yaml"
        config_path.write_text(config_path.read_text()
            .replace("MiNTs RV64IMAC with Zicond simulator", "MiNTs experimental RV64GC with Zicond simulator")
            .replace("implemented_extensions:\n", """implemented_extensions:
  - { name: F, version: "= 2.2.0" }
  - { name: D, version: "= 2.2.0" }
  - { name: Zcd, version: "= 1.0.0" }
""")
            .replace("  MSTATUS_FS_LEGAL_VALUES: [0]", """  MSTATUS_FS_LEGAL_VALUES: [0, 1, 2, 3]
  HW_MSTATUS_FS_DIRTY_UPDATE: precise
  MUTABLE_MISA_F: false
  MUTABLE_MISA_D: false"""))
    if zfhmin_enabled:
        config_path.write_text(config_path.read_text()
            .replace("RV64GC with Zicond", "RV64GC with Zfhmin and Zicond")
            .replace("implemented_extensions:\n", """implemented_extensions:
  - { name: Zfhmin, version: "= 1.0.0" }
"""))
    if zfa_enabled:
        config_path.write_text(config_path.read_text()
            .replace("RV64GC with Zicond", "RV64GC with Zfa and Zicond")
            .replace("implemented_extensions:\n", """implemented_extensions:
  - { name: Zfa, version: "= 1.0.0" }
"""))
    if rva23dev_suites:
        config_path = output / "mints-rv64.yaml"
        extra = "".join('  - { name: %s, version: "= 1.0.0" }\n' % name for name in rva23dev_suites)
        config_path.write_text(config_path.read_text()
            .replace("implemented_extensions:\n", "implemented_extensions:\n" + extra)
            .replace("params:\n", "params:\n  FORCE_UPGRADE_CBO_INVAL_TO_FLUSH: true\n"))
        if rva23extra:
            config_path.write_text(config_path.read_text().replace(
                "params:\n", "params:\n  ZAWRS_NTO_IS_NOP: false\n  SUPPORTED_PMLEN_SSNPM: [0, 7, 16]\n"))
    if mop_enabled:
        config_path = output / "mints-rv64.yaml"
        extra = "".join('  - { name: %s, version: "= %s" }\n' % (name, version)
                        for name, version in mop_suites.items())
        config_path.write_text(config_path.read_text()
            .replace("RV64IMAC with Zicond", "RV64IMAC with MOPs, hints and Zicond")
            .replace("implemented_extensions:\n", "implemented_extensions:\n" + extra))
    if mop_enabled or rva23dev_suites:
        config_path.write_text(config_path.read_text().replace(
            "params:\n", f"params:\n  CACHE_BLOCK_SIZE: {args.cache_block_bytes}\n"))
    if args.svpbmt:
        config_path = output / "mints-rv64.yaml"
        config_path.write_text(config_path.read_text().replace(
            "implemented_extensions:\n", 'implemented_extensions:\n  - { name: Svpbmt, version: "= 1.0.0" }\n'))
    if args.zicclsm:
        config_path = output / "mints-rv64.yaml"
        config_path.write_text(config_path.read_text().replace(
            "implemented_extensions:\n", 'implemented_extensions:\n  - { name: Zicclsm, version: "= 1.0.0" }\n'))
    if args.sscofpmf:
        config_path = output / "mints-rv64.yaml"
        cfg = config_path.read_text().replace("implemented_extensions:\n", """implemented_extensions:
  - { name: Zihpm, version: "= 2.0.0" }
  - { name: Sscofpmf, version: "= 1.0.0" }
""")

        def set_yaml_bits(match):
            bits = match.group(2).split(", ")
            for bit in (13,) if match.group(1) == "MIDELEG_DELEGATABLE" else range(3, 7):
                bits[bit] = "true"
            return f"  {match.group(1)}: [{', '.join(bits)}]"

        cfg = cfg.replace("params:\n", "params:\n  HPM_EVENTS: [0, 1, 2, 3, 4, 5]\n" +
                          "".join(f"  HPM_COUNTER{n}_WIDTH: 64\n" for n in range(3, 7)))
        config_path.write_text(re.sub(
            r"^  (MIDELEG_DELEGATABLE|COUNTINHIBIT_EN|HPM_COUNTER_EN|MCOUNTENABLE_EN|SCOUNTENABLE_EN|HCOUNTENABLE_EN): \[([^\]]+)\]$",
            set_yaml_bits, cfg, flags=re.MULTILINE))
        macros = output / "rvmodel_macros.h"
        macros.write_text(
            "#define RVMODEL_HPM_COUNTER 3\n"
            "#define RVMODEL_MHPMEVENT_VAL 1\n"
            "#define RVMODEL_MHPMEVENT_CODE(_R1, _R2) fence rw, rw\n" + macros.read_text())
    if b_enabled:
        config_path = output / "mints-rv64.yaml"
        config_path.write_text(config_path.read_text()
            .replace("MiNTs RV64IMAC with Zicond simulator", "MiNTs experimental RV64IMAC with B, Zcb and Zicond simulator")
            .replace("implemented_extensions:\n", """implemented_extensions:
  - { name: B, version: "= 1.0.0" }
  - { name: Zba, version: "= 1.0.0" }
  - { name: Zbb, version: "= 1.0.0" }
  - { name: Zbs, version: "= 1.0.0" }
  - { name: Zcb, version: "= 1.0.0" }
""")
            .replace("  MISA_CSR_IMPLEMENTED: true", "  MISA_CSR_IMPLEMENTED: true\n  MUTABLE_MISA_B: false"))

    if vector_probe:
        # These dependences and policy values configure ACT4's reference and
        # generator. They do not declare RTL conformance or enable misa.V.
        config_path = output / "mints-rv64.yaml"
        dependencies = ("Zve32x", "Zve64x", "Zvl32b", "Zvl64b", "Zvl128b")
        dependencies += ("Zve32f", "Zve64f", "Zve64d", "Zvfhmin") if vector_fp_probe else ("Zvbb", "Zvkb")
        if full_v_audit:
            dependencies += ("Zvbb", "Zvkb")
        if full_v_probe:
            dependencies = ("V",) + dependencies
        declarations = "".join(f'  - {{ name: {name}, version: "= 1.0.0" }}\n' for name in dependencies)
        vector_params = (here / "vector-probe-params.inc").read_text()
        text = config_path.read_text().replace("implemented_extensions:\n", "implemented_extensions:\n" + declarations)
        if full_v_probe:
            text = text.replace("  MSTATUS_VS_LEGAL_VALUES: [0]", """  MSTATUS_VS_LEGAL_VALUES: [0, 1, 2, 3]
  MUTABLE_MISA_V: false""")
        config_path.write_text(text.replace("params:\n", "params:\n" + vector_params, 1)
                               .replace("MiNTs RV64IMAC with Zicond simulator", "MiNTs experimental vector probe"))
        if vls_probe:
            shutil.copyfile(here / "vls32-probe-cases.txt", output / "vls32-probe-cases.txt")

    if discovery_scope is not None:
        config_path = output / "mints-rv64.yaml"
        config_path.write_text(re.sub(
            r"^description:.*$", f"description: MiNTs discovery candidate {discovery_scope} probe",
            config_path.read_text(), flags=re.MULTILINE))

    if scalar_enabled and not sha_probe:
        config_path = output / "mints-rv64.yaml"
        config_path.write_text(re.sub(
            r"^description:.*$", "description: MiNTs experimental integrated scalar simulator",
            config_path.read_text(), flags=re.MULTILINE))

    # Preserve quoted strings (including URLs) when removing JSON comments.
    template = source / "config/sail/sail-RVI20U64/sail.json"
    config = json.loads(re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*',
                               lambda match: "" if match[0].startswith("//") else match[0],
                               template.read_text()))
    base = config["base"]
    base["mcountinhibit"]["writable_bits"]["value"] = "0x0"
    for csr in ("mcounteren", "scounteren"):
        base[f"{csr}_writable_bits"]["value"] = "0x7"
    base["stvec"]["direct"]["supported"] = True
    base["stvec"]["vectored"]["supported"] = True
    base["mideleg"]["delegatable_bits"]["value"] = "0x222"
    base["medeleg"]["delegatable_bits"]["value"] = "0xb3ff"
    if args.sscofpmf:
        base["hpmevent_width_bits"] = 3
        base["writable_hpm_counters"]["value"] = "0x78"
        base["mcountinhibit"]["writable_bits"]["value"] = "0x78"
        for csr in ("mcounteren", "scounteren"):
            base[f"{csr}_writable_bits"]["value"] = "0x7f"
        base["mideleg"]["delegatable_bits"]["value"] = "0x2222"
        config["platform"]["event_selectors"] = [
            {"event": "EV_FENCE", "selector": {"len": 64, "value": "0x1"}}
        ]
    base["mstatus"]["fs_legal_states"] = "ExtContext_FourState" if fp_enabled else "ExtContext_Off"
    if fp_enabled:
        base["reserved_behavior"]["fcsr_rm"] = "Fcsr_RM_Illegal"

    memory = config["memory"]
    memory["physaddr_bits"] = 56
    # Sail models a 16-entry CSR bank but only eight entries can be enabled.
    memory["pmp"].update(count=16, usable_count=8)
    exceptions = memory["misaligned"]["exceptions"]
    for access in ("amo", "lrsc"):
        exceptions[access] = {"Some": "AlignmentException"}
    for region in memory["regions"]:
        if int(region["base"]["value"], 16) == 0x80000000:
            region["size"]["value"] = "0x08000000"

    config["platform"].update(impid=1, wfi_is_nop=True, wfi_available_to_user_mode=True)
    if args.external_irq:
        config["platform"]["simple_interrupt_generator"].update(supported=True, base=irq_base)
    extensions = config["extensions"]
    if h_probe:
        # Match VMID_WIDTH=0 in h-probe-params.inc (legal for Sv39x4).
        config["memory"]["vmidlen"] = 0
        h = extensions["H"]
        h.update(supported=True, mutable_misa=False, geilen=0, guest_page_fault_writes_htval=True)
        h["vsatp_modes"] = {name: name == "Sv39" for name in h["vsatp_modes"]}
        h["hgatp_modes"] = {name: name == "Sv39x4" for name in h["hgatp_modes"]}
        h["transformed_instruction"] = dict.fromkeys(h["transformed_instruction"], False)
        base["vstvec"] = base["stvec"].copy()
        base["medeleg"]["delegatable_bits"]["value"] = "0xf0b7ff"
        extensions["Svade"]["supported"] = True
        extensions["Svinval"]["supported"] = True
        if sha_probe:
            base["hcounteren_writable_bits"]["value"] = "0x7f" if args.sscofpmf else "0x7"
            for csr in ("mstateen0", "hstateen0"):
                extensions["Stateen"][csr]["ENVCFG"] = "CSRBit_Writable"
            for name in sha_extensions:
                if name in ("Smstateen", "Ssstateen"):
                    extensions["Stateen"][name]["supported"] = True
                else:
                    extensions[name]["supported"] = True
    extensions["Svpbmt"]["supported"] = args.svpbmt
    extensions["Sscofpmf"]["supported"] = args.sscofpmf
    if args.sscofpmf:
        extensions["Zihpm"]["supported"] = True
    if args.profile == "rv64discoverysupervisor":
        for name in ("Ssu64xl", "Sscounterenw"):
            if name in extensions:
                extensions[name]["supported"] = True
    for name in pma_audit:
        if name in extensions:
            extensions[name]["supported"] = True
    for name in ("F", "D", "Zcd"):
        extensions[name]["supported"] = fp_enabled
    extensions["Zfhmin"]["supported"] = zfhmin_enabled
    extensions["Zfa"]["supported"] = zfa_enabled
    if mop_enabled:
        # Keep the CMO reference geometry matched when generating fixtures.
        config["memory"]["cache_block_size_exp"] = args.cache_block_bytes.bit_length() - 1
        for name in mop_suites:
            extensions[name]["supported"] = True
    if rva23dev_suites:
        memory["cache_block_size_exp"] = args.cache_block_bytes.bit_length() - 1
        for name in rva23dev_suites:
            extensions[name]["supported"] = True
    if b_enabled:
        for name in ("B", "Zba", "Zbb", "Zbs", "Zcb"):
            extensions[name]["supported"] = True
    if vector_probe:
        base["mstatus"]["vs_legal_states"] = "ExtContext_FourState"
        vector = extensions["V"]
        support_level = "Full" if full_v_probe else ("Float_double" if vector_fp_probe else "Integer")
        vector.update(support_level=support_level, vlen_exp=7, elen_exp=6)
        vector["vstart"]["zero_required"].update(arith=False, scalar_move=False)
        if vector_fp_probe:
            extensions["Zvfhmin"]["supported"] = True
        if not vector_fp_probe or full_v_audit:
            extensions["Zvbb"]["supported"] = True
            extensions["Zvkb"]["supported"] = True
    for name in ("S", "U", "Svbare", "Sv39", "Zicond"):
        extensions[name]["supported"] = True
    (output / "sail.json").write_text(json.dumps(config, indent=2) + "\n")

    link = (source / "config/sail/sail-rv64-max/link.ld").read_text()
    link = link.replace("RAM_LENGTH = 0x80000000;", "RAM_LENGTH = 0x08000000;")
    link = link.replace("  . = ALIGN(16);\n  .bss", "  .tohost : { *(.tohost) } > ram\n\n  . = ALIGN(16);\n  .bss")
    (output / "link.ld").write_text(link)


if __name__ == "__main__":
    main()
