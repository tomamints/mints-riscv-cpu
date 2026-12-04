# Architectural Scope and RVA23 Checklist

MiNTs-CPU does not currently claim RVA23 compliance. This checklist records the
boundaries of the current RV64IMAC Linux-capable implementation. Linux boot
is not evidence of complete profile compliance.

## Current Claimed Scope

| Area | Status |
|---|---|
| RV64I | implemented and tested in current regression scope |
| M | implemented |
| A | implemented for current Linux/lockstep path |
| C | implemented |
| Zicsr | implemented for current privilege/Linux path |
| M/S/U privilege | implemented for current Linux path |
| Sv39 | implemented with ITLB, DTLB, and PTW |
| PMP | 8-entry implementation |
| ACLINT | MSWI and MTIMER |
| PLIC | minimal PLIC-compatible controller |
| UART | minimal NS16550A-compatible device |

## Not Claimed

| Area | Notes |
|---|---|
| F/D floating point | [Experimental RV64GC simulation](TEST_STATUS.md#experimental-rv64gc-act4) advertises F/D, but the validated board profile does not |
| vector extension | [Partial simulator-only support](TEST_STATUS.md#experimental-vector-configuration). V discovery is opt-in on the [separate simulator candidate](TEST_STATUS.md#opt-in-linux-isa-discovery-candidate). The default and FPGA profiles do not advertise V, and full V conformance is not claimed |
| full RVA23 profile | not claimed |
| SMP/cache coherence | not implemented |
| complete architectural certification | not claimed |


## RVA23S64 candidate acceptance checklist

This checklist follows the [ratified RVA23 v1.0 profile][rva23-spec].
RVA23S64 includes the mandatory RVA23U64 set, Zifencei and the supervisor
requirements. Sha is one profile requirement with eight components, tracked
separately below. Optional extensions are outside this checklist.

The target of this audit is the **opt-in Verilator discovery candidate**, not
the default simulator or the DE0-CV profile. Use
`EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8`
for the evidence recorded here. The candidate has 64-byte cache blocks.
Record the tested executable, build configuration, and fixture hashes. The
ACT4 external-interrupt injector requires a separately identified build.
Results on related builds guide what to run next but do not qualify the
discovery candidate. See the [candidate scope and commands][discovery].

Evidence and remaining checks are paired below. A passing suite is evidence
for the behaviors and configurations it exercises, not a compliance claim.

### U64 requirements inherited by S64

| Requirement | Existing evidence | Acceptance check |
| --- | --- | --- |
| RV64I | Candidate Linux and matched ACT4 core (51/51 I) | Close cases outside the selected base corpus, including the complete execution-environment ECALL contract. |
| M | Candidate matched ACT4 core (13/13 M), plus directed W-result checks | Confirm that the selected operands cover signedness, divide-by-zero, overflow and W-result extension. |
| A | Candidate matched ACT4 ([Zaamo 18/18, Zalrsc 4/4][fp-atomic]), PMA corpus and earlier DMA checks | Establish LR/SC progress and AMO behavior in each claimed main-memory region. |
| F | Candidate matched ACT4 ([84/84][fp-atomic]) and Spike result/flag comparison; related Linux FP context switch | Retain outcome/flag checks and test scalar FP state through context switches on the candidate. |
| D | Candidate matched ACT4 ([116/116][fp-atomic]) and Spike result/flag comparison; related LP64D userspace | Check scalar FP64 and mixed-width state across candidate Linux context switches. |
| C | Baseline ISA and candidate Linux | Replay compressed encodings and cover normal and page-spanning instruction boundaries. |
| B | Related Zba/Zbb/Zbs ACT4, representative Linux operations on candidate | Replay the complete implemented B subset and confirm that software discovery matches it. |
| Zicsr | Candidate matched ACT4 core (6/6 Zicsr) and directed trap/HPM probes | Audit each implemented CSR bank for side effects, access permissions and write masks. |
| Zicntr | Candidate matched ACT4 core (2/2 Zicntr) and directed instret checks | Check cycle, time and instret returns and access rules across the supported privilege levels. |
| Zihpm | Candidate HPM counter permission and guest filtering tests | Check the advertised counter bank, event selectors and firmware/OS discovery against the actual implementation. |
| Ziccif | Candidate PMA ACT4 and earlier DMA fetch cases | State which regions qualify as coherent, cacheable main memory. Verify that supported naturally aligned instruction reads cannot tear. |
| Ziccrse | Candidate PMA ACT4 and earlier constrained-loop/DMA checks | Establish eventual SC success under the specified progress assumptions for each qualifying region. Document the interference excluded by those assumptions. |
| Ziccamoa | Candidate PMA ACT4 and earlier ordering checks for all Zaamo operations | Check each required AMO width and operation against the serialized reference for all qualifying regions and masters. |
| Zicclsm | Related ACT4 and directed cross-page tests | Check all required scalar access sizes for qualifying main memory, including split accesses. Keep fault behavior for non-qualifying regions separate. |
| Za64rs | Candidate PMA ACT4 and earlier same-beat/neighboring-beat LR/SC checks | Verify the contiguous, aligned reservation footprint and its upper size bound, and test invalidation at both sides of its boundary. |
| Zihintpause | Related architectural hint suite | Verify legal, no-result execution on the candidate. No throttling effect is required for this implementation. |
| Zic64b | Candidate 64-byte build configuration and Linux CBO check | Check all applicable cache geometries, alignment and matching CBO size declarations. |
| Zicbom | Candidate permission probe, related cache-management tests | Check clean, flush and invalidate visibility and permission in the claimed coherence domain. |
| Zicbop | Related ACT4 hint checks | Verify that all three prefetch encodings are accepted on the candidate even when the hints are ignored. |
| Zicboz | Candidate Linux check verifies exactly one zeroed 64-byte block | Check M/HS/VS permission coverage and the effects on adjacent memory across the qualifying regions. |
| Zfhmin | Related 14-case scalar ACT4 subset | Replay half-precision transfer and conversion cases with FP exceptions, rounding, and NaN-boxing rules enabled. |
| Zkt | Candidate sampled scalar retirement timing with two verified RAM delay schedules | Compare the implemented covered encodings to the specification and review operand-dependent control paths. Sampled retirement equality is not a proof. |
| V | Candidate full-V ACT4 fixture 2,301/2,301 and Linux RVV workload | Audit uncovered legal encodings, VLEN/ELEN, mask and tail policy, memory restart, and OS/guest context transitions. |
| Zvfhmin | Candidate full-V fixture includes the binary16 vector subset | Check the required widen/narrow conversions and FP state under the candidate vector configuration. |
| Zvbb | Candidate full-V fixture includes all four tested element widths | Match instruction and operand-form coverage to the full requirement, including widening and masking. |
| Zvkt | Candidate sampled timing at SEW 8, 16, 32 and 64 with two verified RAM delay schedules | Inventory the required operation forms and operand-independent control paths across legal vector configurations. Do not infer the guarantee from sample timing. |
| Zihintntl | Related architectural hint suite | Check each supported hint encoding on the candidate, without requiring a particular cache policy. |
| Zicond | Related ACT4 plus candidate timing test covers both conditional-zero encodings | Replay architectural results on the candidate, including dependencies and full-width operands. |
| Zimop | Related 40-encoding scalar suite | Replay legal encodings and verify the specified result on the candidate. |
| Zcmop | Related eight-encoding compressed suite | Replay legal encodings and verify the specified result on the candidate. |
| Zcb | Related compressed bit-manipulation ACT4 | Replay all relevant decode and memory/ALU cases with the candidate's dependency set. |
| Zfa | Related 26-case ACT4 suite | Replay the implemented F/D encodings on the candidate, checking signed zero, NaN behavior, rounding and flags. |
| Zawrs | Related directed and ACT4 reservation/wakeup tests | Check timeout, interrupt, reservation loss and TW behavior on the candidate alongside the LR/SC progress checks. |
| Supm | Earlier integrated upstream Linux userspace selftest | Rerun the userspace control and address behavior on the candidate, including required PMLEN settings and task transitions. |

### Candidate main-memory scope

The bounded simulator decodes 128 MiB at `0x80000000` through
`0x87ffffff`. This is the RAM region classified as normal memory in
the RTL, before any page-selected memory-type override. The
[standalone discovery device tree](../platform/riscv_cpu_rva23_candidate.dts)
inherits a 64 MiB RAM window from its RVV fixture. Linux enumeration of
that smaller window does not qualify the remainder of the simulator RAM.
Boot ROM, MMIO and unmapped regions are outside this main-memory claim.
See the [address-decode RTL](../src/eei.sv) and the
[load/store classification](../src/memunit.sv). The decoder and the
existing probes are not a platform-wide coherence or forward-progress
guarantee.

### S64 additions

| Requirement | Existing evidence | Acceptance check |
| --- | --- | --- |
| Zifencei | Candidate matched ACT4 core (1/1 Zifencei) and base directed checks with verified RAM delay | Replay the stronger posted-store ordering scenarios on the candidate, covering hit and miss paths. |
| Ss1p13 | Candidate IRQ build passes 93/93 selected Supervisor 1.13/Sha ACT4 cases | Audit the complete 1.13 supervisor behavior against a feature-matched reference before updating the advertised version. |
| Svbare | Candidate host and guest functional probes | Check legal Bare selection, address handling and transition from and to translated modes. |
| Sv39 | Candidate nested translation probes and Linux | Check all implemented page sizes, walks, canonical address checks, permissions and maintenance operations. |
| Svade | Related scalar and VM probes | Verify accessed/dirty faults and the absence of an unintended PTE update at each applicable stage. |
| Ssccptr | Candidate PMA ACT4 hardware walk case | Walk valid page tables in each qualifying main-memory region, not merely the single ACT4 fixture region. |
| Sstvecd | Directed trap entry and Linux | Verify Direct mode and preservation of legal four-byte-aligned base addresses. |
| Sstvala | Candidate ACT4 address checks and directed original instruction values | Cover the remaining required address and instruction reporting cases, including faulting instruction width and supported breakpoint cases. |
| Sscounterenw | Candidate HS writes and mode-specific reads for all four implemented HPM counters | Cross-check the writable bits against every HPM counter the final configuration exposes. |
| Svpbmt | Candidate matched ACT4 ([6/6][priv-act4]) and directed two-stage PBMT checks | Verify the memory-type combination and resulting access behavior in both stages. Keep it separate from physical region declarations. |
| Svinval | Candidate matched ACT4 ([6/6][priv-act4]) and guest invalidation regressions | Verify ordering and invalidation effects across all supported stages and modes. |
| Svnapot | Candidate matched ACT4 ([7/7][priv-act4]), including contiguity and reserved-PTE checks | Check valid 64 KiB translations, all subpages, malformed encodings, and required invalidation. |
| Sstc | Candidate directed timer checks, plus selected ACT4 on the IRQ build | Check compare, enable, delegation, injection and pending clear in HS and VS. |
| Sscofpmf | Candidate matched ACT4 ([26/26][priv-act4]) and directed mode/overflow-priority checks | Replay overflow handling, mode filtering, visibility and delivery with the full exposed counter bank. |
| Ssnpm | Candidate matched ACT4 ([48/52][priv-act4]); four VS/VU cases fail at PMLEN 0 or 7 | Resolve those four mismatches and check the required PMLEN settings in both `senvcfg` and `henvcfg`. |
| Ssu64xl | Directed privilege width check and 64-bit Linux userspace | Verify UXL=64 and legal WARL readback with the candidate configuration. |
| Sha | Candidate Supervisor/H ACT4 and directed privilege checks | Close all eight component checks below before claiming Sha. |

#### Sha components

| Component | Existing evidence | Acceptance check |
| --- | --- | --- |
| H | Candidate guest translation, memory access and trap tests; [full KVM guest boot and BusyBox pass][kvm-boot] | Verify the remaining H architectural cases independently of Linux. |
| Ssstateen | Candidate state-enable tests and IRQ-build ACT4 subset | Confirm implemented S/HS CSR banks, legal access and dependency between gate levels from reset. |
| Shcounterenw | Candidate writes and read checks for the implemented HPM counter bits | Cross-check every exposed nonconstant HPM slot against its writable hcounteren bit. |
| Shvstvala | Candidate VS/VU tests check exact illegal encodings and preservation of HS registers | Check the remaining required trap classes and guest fault values. |
| Shtvala | Candidate guest translation faults and selected HS trap checks | Verify guest physical fault-address reporting wherever required, including implicit page-table accesses. |
| Shvstvecd | Selected Sha ACT4 and guest trap tests | Check Direct mode and legal base-address readback in the guest CSR bank. |
| Shvsatpa | Candidate Bare and Sv39 VS-stage tests | Compare legal VS translation modes to the complete SATP mode set in the candidate. |
| Shgatpa | Candidate Bare and Sv39x4 G-stage tests | Verify Bare and the x4 mode for every implemented supervisor page scheme, including legal readback. |

### Next acceptance gates

1. The discovery candidate has passed the standalone Linux/RVV, full KVM
   guest and directed runs on the same executable. Keep the IRQ-enabled
   build identified separately for interrupt fixtures.
2. Extend the [H/V-enabled ACT4 core][core-act4],
   [floating-point/atomic][fp-atomic] and [privileged probes][priv-act4]
   to the remaining subsets. Resolve the four guest Ssnpm mismatches.
   The older scalar fixture assumes H and V are absent. The
   [three Bare-mode PMP differences][pmp-boundary] are permitted fetch
   grouping differences and remain failures in the unmodified reference
   results.
3. Finish the profile-level PMA, privileged-behavior and timing checks above.
   Keep unsupported features out of software discovery until their acceptance
   checks justify advertising them.

[rva23-spec]: https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html
[discovery]: TEST_STATUS.md#opt-in-linux-isa-discovery-candidate
[core-act4]: TEST_STATUS.md#core-act4-with-the-discovery-reference
[fp-atomic]: TEST_STATUS.md#floating-point-and-atomic-act4-with-the-discovery-reference
[priv-act4]: TEST_STATUS.md#privileged-memory-and-counter-act4-with-the-discovery-reference
[kvm-boot]: TEST_STATUS.md#full-kvm-guest-boot-on-the-discovery-candidate
[pmp-boundary]: TEST_STATUS.md#pmp-boundary-results-and-disposition

## Physical implementation

The documented DE0-CV build passes timing checks at 20 MHz and runs Linux with
an interactive UART shell. Physical timing closure and ISA/profile conformance
are separate properties; passing one does not prove the other. See
[current status](CURRENT_STATUS.md) and [test status](TEST_STATUS.md).
