"""Applicable encoding forms in Vector Crypto v1.0 §32.2.15.

Use legal canonical encodings (not assembler pseudos). Distinguish
ordinary execution masking from explicit carry/merge operands in v0.
The discovery core does not implement optional Zvbc or vector crypto.
This inventory counts forms, not exhaustive register/AVL combinations.
"""


def forms(names, suffixes):
    return {f"{name}.{suffix}" for name in names.split() for suffix in suffixes.split()}


def required_vector_forms(sew):
    if sew not in (8, 16, 32, 64):
        raise ValueError("SEW must be one of 8, 16, 32, 64")
    maskable = set.union(
        forms("vandn vrol", "vv vx"),
        forms("vror vadd vand vor vxor vsll vsrl vsra vmseq vmsne", "vv vx vi"),
        forms("vclz vcpop vctz vbrev vbrev8 vrev8", "v"),
        forms("vsub vmslt vmsltu vmul vmulh vmulhsu vmulhu vmacc vmadd vnmsac vnmsub", "vv vx"),
        forms("vrsub vmsgt vmsgtu", "vx vi"),
        forms("vmsle vmsleu vrgather", "vv vx vi"),
        forms("vrgatherei16", "vv"),
        forms("vslideup vslidedown", "vx vi"),
        forms("vslide1up vslide1down", "vx"),
    )
    if sew < 64:
        maskable |= set.union(
            forms("vwsll", "vv vx vi"),
            forms("vwadd vwaddu vwsub vwsubu", "vv vx wv wx"),
            forms("vnsra vnsrl", "wv wx wi"),
            forms("vwmul vwmulu vwmulsu vwmacc vwmaccu vwmaccsu", "vv vx"),
            forms("vwmaccus", "vx"),
        )
    if sew >= 32:
        maskable |= forms("vfslide1up vfslide1down", "vf")
    maskable |= forms("vsext vzext", " ".join(f"vf{n}" for n in (2, 4, 8) if 8 * n <= sew))
    unmasked = set.union(
        forms("vadc vmerge", "vvm vxm vim"),
        forms("vsbc", "vvm vxm"),
        forms("vmadc", "vv vx vi vvm vxm vim"),
        forms("vmsbc", "vv vx vvm vxm"),
        forms("vmand vmnand vmandn vmxor vmor vmnor vmorn vmxnor", "mm"),
        {"vmv.v.v", "vmv.v.x", "vmv.v.i", "vmv.s.x", "vmv.x.s"},
        forms("vmv1r vmv2r vmv4r vmv8r", "v"),
    )
    return {(op, mask) for op in maskable for mask in (False, True)} | {(op, False) for op in unmasked}


def check_vector_forms(sew, assembly):
    expected = required_vector_forms(sew)
    forms_seen = [(line.split()[0], line.endswith(",v0.t")) for line in assembly]
    missing = expected - set(forms_seen)
    extra = set(forms_seen) - expected
    if missing or extra or len(forms_seen) != len(set(forms_seen)):
        raise ValueError(f"SEW={sew}: missing {sorted(missing)}; extra {sorted(extra)}; "
                         f"duplicates {len(forms_seen) - len(set(forms_seen))}")
    return len(expected)
