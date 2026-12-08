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
| RV64I | Candidate Linux, matched ACT4 core (51/51 I), and contained U ECALL/requested S ECALL [contract test][pipeline-acceptance] | Retain the independent ISA and execution-environment regressions. |
| M | Candidate matched ACT4 core (13/13 M), plus [96 directed DIV/REM checks][candidate-replay] matched against Spike | Retain signedness, divide-by-zero, overflow and W-result checks. |
| A | Candidate matched ACT4 ([Zaamo 18/18, Zalrsc 4/4][fp-atomic]), [normal/delayed host and guest PMA][candidate-memory], [local atomic/reservation proofs][control-proof] and [composed RAM-path proof][lrsc-progress] | Generalize the full-core progress and AMO argument beyond sampled paths and windows. |
| F | Candidate matched ACT4 ([84/84][fp-atomic]) and Spike result/flag comparison; [mixed-width Linux context][linux-fp] preserves all sampled NaN-boxed FP32 values | Retain outcome/flag checks and the context-switch fixture. |
| D | Candidate matched ACT4 ([116/116][fp-atomic]) and Spike result/flag comparison; [mixed-width Linux context][linux-fp] preserves sampled FP64 registers and `fcsr` | Retain LP64D ABI and context checks when changing FP or privilege logic. |
| C | Candidate Linux and selected Zca/Zcb/Zcmop ACT4 | Replay compressed encodings and cover normal and page-spanning instruction boundaries. |
| B | Matched candidate Zba/Zbb/Zbs ACT4 and representative Linux operations | Retain DT/RTL consistency and audit encodings outside the fixture. |
| Zicsr | Candidate matched ACT4 core (6/6 Zicsr) and directed trap/HPM probes | Audit each implemented CSR bank for side effects, access permissions and write masks. |
| Zicntr | Candidate matched ACT4 core (2/2 Zicntr) and directed instret checks | Check cycle, time and instret returns and access rules across the supported privilege levels. |
| Zihpm | Candidate HPM counter permission and guest filtering tests | Check the advertised counter bank, event selectors and firmware/OS discovery against the actual implementation. |
| Ziccif | Candidate PMA ACT4, [single-fetch-beat selector proof][control-proof] and [aligned fetch/DMA UVM replay][candidate-memory] | State which regions qualify as coherent, cacheable main memory. Verify that supported naturally aligned instruction reads cannot tear. |
| Ziccrse | Candidate PMA ACT4, [D-cache drain/bypass and RAM-bus progress proofs][lrsc-progress], [page-table cache-read transitions][dcache-ptw], [nested walker progress and two cold 4 KiB walks within one LR/SC pair][cold-lrsc], [per-page Bare/Sv39 loop sweep][qualification-followup], and DMA regression | Complete the full-core progress argument across translation and memory arbitration. Keep the RAM service and interference assumptions explicit. |
| Ziccamoa | Candidate PMA ACT4, [host and guest alias tests with all nine AMOs at both widths][candidate-memory] and [RAM arbiter/Zaamo serialization proof with DMA][control-proof] | Check each required AMO width and operation across the complete memory path and every qualifying region and master. |
| Zicclsm | ACT4, [scalar aperture sweep and symbolic byte lanes][qualification-followup], and [misaligned vector elements across translation boundaries][vector-alignment] | Retain scalar and regular vector access checks for qualifying RAM. A split access must not issue a beat to a non-qualifying region. Misaligned AMOs and atomicity of misaligned accesses are separate. |
| Za64rs | Candidate PMA ACT4, [local invalidation proof][control-proof], and [setup/consumption in the composed path with word-lane, adjacent-write and overlap tests][lrsc-progress] | Retain the tested eight-byte footprint through all qualifying paths. Keep constrained LR/SC eventual success separate. |
| Zihintpause | Candidate matched scalar ACT4 including the pause hint | Retain legal, no-result execution. No throttling effect is required for this implementation. |
| Zic64b | Candidate 64-byte build configuration and Linux CBO check | Check all applicable cache geometries, alignment and matching CBO size declarations. |
| Zicbom | Candidate permission probe and [M/HS/VS software-managed CPU/DMA data handoff][candidate-memory] | Check clean, flush and invalidate visibility and permission in the claimed coherence domain. |
| Zicbop | Candidate matched the three ACT4 prefetch hint cases | Retain legal execution even when the hints are ignored. |
| Zicboz | Candidate Linux checks one zeroed 64-byte block. [CBO/DMA replay][candidate-memory] checks all bytes and adjacent guards in M/HS/VS | Check M/HS/VS permission coverage and the effects on adjacent memory across the qualifying regions. |
| Zfhmin | Matched candidate scalar ACT4, excluding only full Zfh/Zvfh requirements | Replay half-precision transfer and conversion cases with FP exceptions, rounding, and NaN-boxing rules enabled. |
| Zkt | [Scalar form inventory and pipeline comparisons][pipeline-acceptance], rerun of [public frontend redirects through retirement][redirect-timing], and [inductive EX, MEM/retirement, multiply and GPR write-control checks][control-proof], plus the [connected scalar pipeline][connected-timing] | Qualify still-uncovered execution and frontend states before advertising Zkt. Distinguish sampled end-to-end behavior from a CPU-wide guarantee. |
| V | Candidate full-V ACT4 fixture 2,301/2,301 and Linux RVV workload | Audit uncovered legal encodings, VLEN/ELEN, mask and tail policy, memory restart, and OS/guest context transitions. |
| Zvfhmin | Candidate full-V fixture includes the binary16 vector subset | Check the required widen/narrow conversions and FP state under the candidate vector configuration. |
| Zvbb | Candidate full-V fixture includes all four tested element widths | Match instruction and operand-form coverage to the full requirement, including widening and masking. |
| Zvkt | [88,704 sampled timing pairs across all 22 SEW/LMUL geometries, per RAM model][candidate-memory], [inductive arithmetic scheduling and vector-register write controls][control-proof], and [connected vector scheduler and pipeline queues][connected-timing] | These checks have separate boundaries. Close the composed control argument, including concrete register state, frontend and retirement interactions, before advertising Zvkt. |
| Zihintntl | Candidate matched eight ACT4 hint cases | Retain legal execution without requiring a particular cache policy. |
| Zicond | Candidate ACT4 and timing tests cover both conditional-zero encodings | Retain checks for dependencies and full-width operands. |
| Zimop | All 40 applicable cases pass on the candidate | Retain zero-result and legal decode checks. |
| Zcmop | Candidate matched the compressed ACT4 suite | Retain legal reserved-hint handling. |
| Zcb | Candidate matched compressed ACT4 with the H/V dependency set | Audit uncovered decode and memory/ALU cases. |
| Zfa | Candidate matched applicable F/D cases in the scalar ACT4 suite | Retain corner-case checks for signed zeros, NaNs, rounding and flags. |
| Zawrs | Candidate matched ACT4 (3/3), including guest NTO timeouts | Retain coverage for interrupt wake, reservation loss, and the machine/guest timeout distinction. |
| Supm | Updated candidate passes 61/61 upstream Linux userspace cases | Retain the same Linux configuration and task-transition checks when updating the advertised userspace contract. |

### Candidate main-memory scope

The bounded simulator decodes 128 MiB at `0x80000000` through
`0x87ffffff`. This is the RAM region classified as normal memory in
the RTL, before any page-selected memory-type override. The
[standalone discovery device tree](../platform/riscv_cpu_rva23_candidate.dts)
inherits a 64 MiB RAM window from its RVV fixture. Linux enumeration of
that smaller window does not qualify the remainder of the simulator RAM.
Separate host and two-stage guest bare-metal window probes cover both
sides of the 64 MiB boundary and near the upper end of simulator RAM.
The guest aperture fixture also supports sampling each scratch page and
each intervening boundary under active Sv39 and Sv39x4. The modeled DMA is not a cache-snooping agent. Its
shared buffers are covered by a software-managed CBO handoff, not a
coherent DMA or multi-hart claim.
Boot ROM, MMIO and unmapped regions are outside this main-memory claim.
See the [address-decode RTL](../src/eei.sv) and the
[load/store classification](../src/memunit.sv). The decoder and the
existing probes are not a platform-wide coherence or forward-progress
guarantee. The `ram-map` proof checks that the live decoder, fetch
eligibility and load/store classification agree on the aperture for
every physical address in this configuration. Distinct aligned RAM
words cannot alias in the modeled word index. A test's aligned
`.tohost` mailbox temporarily replaces one word of RAM routing by a
debug device and is not part of the normal Linux memory map. This
static proof does not cover translation, PMP, or RAM service under
contention.

### S64 additions

| Requirement | Existing evidence | Acceptance check |
| --- | --- | --- |
| Zifencei | Candidate ACT4 and [posted-store ordering at all 16 word offsets, with hit/miss and delayed RAM][qualification] | Retain the bus-trace ordering check across changes to the store buffer and memory path. |
| Ss1p13 | Candidate IRQ build passes 93/93 selected Supervisor 1.13/Sha cases and [54/54 additional Supervisor/exception cases][supervisor-act4]. [HS trap-entry and return checks](TEST_STATUS.md#supervisor-113-scope) independently exercise the interrupt-enable stack. | Audit the remaining applicable 1.13 behavior before updating the advertised version. |
| Svbare | [Repeated Bare/Sv39 transitions select the expected data and instruction locations without changing tables][trap-modes] | Keep the functional transition tests with the supported translation modes. |
| Sv39 | Candidate nested translation probes and Linux. [All three Sv39 leaf sizes][leaf-sizes] pass HS fetch/load plus 4 KiB and 2 MiB remaps | Broaden the cross-product of legal permissions, fault classes and maintenance paths in HS and VS. |
| Svade | Supervisor ACT4, plus [13 matched HS/VS/G cases including implicit page-table reads][supervisor-contracts] | Retain the no-hardware-update and software-retry checks when adding other page modes or backends. |
| Ssccptr | ACT4 hardware-walk case and [Sv39 table-level rotation](TEST_STATUS.md#ssccptr-at-the-edge-of-discovery-ram), including the final word of the qualifying 128 MiB RAM window, matched Sail | Retain boundary and table-level checks when changing address decode or walk service. |
| Sstvecd | Linux, direct-base readback, and [actual HS traps at a four-byte-aligned Direct vector that is not eight-byte-aligned][supervisor-contracts] | Retain the runtime trap and readback checks for the advertised address range. |
| Sstvala | Candidate ACT4 and original instruction-value checks, [matched HS page faults][supervisor-contracts], and [HS/U access-fault and misaligned-atomic addresses][trap-modes] | Retain exact PC and value checks, and review newly exposed fault classes when platform capabilities change. |
| Sscounterenw | Matched ACT4, existing mode-specific reads and [independent write/set/clear of all four nonconstant HPM enable bits][pipeline-acceptance] | Keep coverage synchronized with the candidate's exposed HPM slots. |
| Svpbmt | Candidate matched ACT4 ([6/6][priv-act4]) and [two-stage PBMT controls, including live M/HS PBMTE changes and synchronized retry](TEST_STATUS.md#guest-svpbmt-in-two-stage-translation) | Retain the effective-type, fault and maintenance tests. Keep page-selected types separate from physical region declarations. |
| Svinval | Candidate matched ACT4 ([6/6][priv-act4]) and guest invalidation regressions. [HS superpage remap][leaf-sizes] uses the ordered sequence | Verify ordering and invalidation effects across the supported stages and modes not yet exercised. |
| Svnapot | Candidate matched ACT4 ([7/7][priv-act4]), including reserved-PTE checks. [Full-range 64 KiB remaps](TEST_STATUS.md#svnapot-contiguous-range-and-remap) match Sail for all 16 slices across HS, VS and G-stage. | Retain all-slice fetch, load, store and maintenance checks when changing the page walker or TLB. |
| Sstc | Candidate [directed timer checks](TEST_STATUS.md#experimental-h-with-svinval-and-sstc), including virtual-time carry and wrap, HS/VS routes and host software IRQ priority over a pending guest timer, checked against Sail, plus selected ACT4 on the IRQ build | Retain dual-source pending-clear and the checked routes and priority case. Audit other simultaneous interrupt conditions. |
| Sscofpmf | Candidate matched ACT4 ([26/26][priv-act4]) and directed mode/overflow-priority checks | Replay overflow handling, mode filtering, visibility and delivery with the full exposed counter bank. |
| Ssnpm | Candidate matched ACT4 ([52/52][priv-act4]) after restoring cache-management guest fault classification | Retain cases for both `senvcfg` and `henvcfg`; keep the separate Linux userspace check. |
| Ssu64xl | Matched ACT4, directed privilege-width check and 64-bit Linux userspace | Verify UXL=64 and legal WARL readback with the candidate configuration. |
| Sha | Candidate Supervisor/H ACT4 and directed privilege checks | Close all eight component checks below before claiming Sha. |

#### Sha components

| Component | Existing evidence | Acceptance check |
| --- | --- | --- |
| H | Candidate guest translation, memory access and trap tests; [both post-MXR builds passed the full KVM guest BusyBox replay][post-mxr-replay] | Verify the remaining H architectural cases independently of Linux. |
| Ssstateen | [Matched all four banks, open HS/VS access and separate M/H gate denials][supervisor-contracts], plus the IRQ-build ACT4 subset | Retain the implemented-state mask and bank tests when adding optional state. |
| Shcounterenw | [Independent write/set/clear on each of the candidate's four nonconstant HPM enable bits][pipeline-acceptance] | Keep the writable-bit checks synchronized with the exposed counter set and retain the guest permission tests. |
| Shvstvala | VS/VU illegal encodings, [exact delegated VS page-fault addresses][supervisor-contracts] and [VS/VU access-fault and misaligned-atomic addresses][trap-modes] | Retain guest trap-value and host-bank independence checks. Audit additional trap causes as the candidate exposes them. |
| Shtvala | [Matched explicit fetch/load/store and implicit guest page-table read addresses][supervisor-contracts], plus earlier nested-translation regressions | Retain the explicit and implicit fault-address tests across the supported translation configurations. |
| Shvstvecd | Selected Sha ACT4, guest base readback and [actual VS traps at a four-byte-aligned Direct vector that is not eight-byte-aligned][supervisor-contracts] | Retain both guest CSR readback and actual guest trap entry. |
| Shvsatpa | [Repeated VS Bare/Sv39 transitions with G-stage both Bare and active][trap-modes], and legal CSR readback | Keep the VS-stage capabilities in sync with every supervisor page scheme added in the future. |
| Shgatpa | [Repeated functional G-stage Bare/Sv39x4 changes][trap-modes], and legal CSR readback | Keep the G-stage capabilities in sync with every supervisor page scheme added in the future. |

### Single-configuration RVA23 test gate

Run the [upstream RVA23 test selection][rva23-act] locally against one
discovery simulator built with the external-interrupt fixture. The
fixture provides test stimuli only and is not the normal Linux or
physical board configuration. This gate freezes the core configuration
and records the actual simulator, ROM, ACT revision, reference inputs,
selected counts, ELF hashes and UART verdicts. It does not submit a
test report or obtain a certificate.

```sh
bash tools/run-rva23-certificate.sh
```

The driver invokes upstream `make CERTIFICATE=RVA23` without a manual
extension include/exclude filter. An ACT-selected case with no ELF
remains in the denominator as not run. A compiled case needs both its
named RVCP UART pass and a matching simulator result. A timeout or an
inconsistent result is not a pass. A reported test failure is an
observation that still needs classification as a DUT, harness or
reference issue. The aggregate counts cannot close requirements with no
applicable upstream test.

Use the tables above for the spec-to-evidence review. In particular,
retain the separate Zkt/Zvkt control checks and platform PMA analysis.
Selection of a required extension in the ACT test model is not itself
evidence that the extension is fully implemented. A Linux/KVM result on
the no-injector binary stays attached to that binary.

The first run selected and executed **3,224 test files in 82 suites**,
with **3,222 passes, two test-reported failures and zero not run**. The
same 3,224 Sail signatures were produced by both the standard upstream
tool setup and a replay using the image's preinstalled Ruby/uv tools.
The frozen simulator and ACT4 ROM/configuration hashes were checked
before and after the run. There was no separate selected Zkt, Zvkt,
Supm or Ss1p13 suite. Supervisor instruction, CSR, exception and interrupt
suites still contribute to the supervisor review. The new
`Privileged_ISA_1_13` reference is distinct from the earlier probe,
whose UDB declared S/Sm 1.13 but whose Sail file selected 1.12.

The two failures from the first pass have been classified:

| ACT case | Disposition |
| --- | --- |
| `H_hcsr_access-00` | **Confirmed and fixed in the discovery profile.** The original DUT masked writable `hedeleg` bits 18 and 19. The fix makes both writable as required by Privileged ISA 1.13. This is a register-behavior change, not an implementation of the corresponding exception sources. See the [hypervisor delegation table][h-delegation]. |
| `InterruptsS_wfi_timeout_VS-00` | **Reference-policy difference.** The DUT takes an immediate VS virtual-instruction exception where Sail's global WFI-as-NOP mode does not. The architecture allows the immediate exception under VTW. With only the Sail wait setting changed in a separate diagnostic run, the frozen DUT passes that VS test, while the S and U timeout tests now disagree because the DUT completes their WFI without waiting. Keep the original ACT failures visible. See the [virtual WFI rules][h-wfi]. |

The follow-up replay used the same 3,224 ELFs byte for byte, with the
original Sail inputs, boot ROM and simulator build flags. It recorded
**3,223 passes, one test-reported failure and zero not run**. Only
`H_hcsr_access-00` changed from fail to pass. The VS WFI result remains
a raw failure and no reference or WFI policy was changed. The
[upstream test plan][wfi-testplan] allows bounded completion as an
alternative to the specified trap. Its pinned test binary still checks
one Sail-derived signature. A [separate architectural check][qualification-followup]
accepts either allowed outcome and rejects wrong exceptions, wrong fault
values and missing completion. [Upstream test-plan tracking][wfi-tracking]
also identifies the need to accept the legal outcomes. The local check
does not replace the upstream verdict or record a waiver. A later
targeted `InterruptsS` replay at upstream revision `cbde3200e60f`
with the original Sail model configuration still recorded the same case
as the only failure (**25/26**, none unrun). This is a slice, not a new
full certificate run.

The independent
`make test-rv64-hedeleg EXPERIMENTAL_RVA23_DISCOVERY=1` regression checks
write, set, clear and readback from M and HS. It also checks that bits
outside the write mask stay zero and that `medeleg` is unchanged. The
same 1.13 test fails on the original simulator. The legacy integration
profile also passes the directed test with bits 18 and 19 still fixed
at zero.

Both scalar redirect timing and the 22-geometry vector timing matrix
were replayed on the original frozen executable. The scalar comparison
matched 64 encodings with 32 operand pairs each. The vector comparison
matched 88,704 operand pairs. Neither is an all-state timing guarantee.
The [separate Linux Supm selftest](TEST_STATUS.md#experimental-linux-supm-userspace)
also passed **61/61**, with no skips, on that executable using
the archived Linux 6.13 boot and RAM images with verified SHA-256.
The PMA suites selected here passed, including 20 Zicclsm tests,
but the static address proof and external tests do not cover every
ordering or forward-progress case.

### Next acceptance gates

1. **Freeze the release configuration.** Qualify the single-hart opt-in
   simulator. Record the source revision, build flags, executable and
   firmware hashes, and reference inputs. Both post-MXR simulator builds
   pass [Linux/RVV, Supm and the KVM guest][post-mxr-replay]. Keep these
   results separate from the matching ACT4 build with the IRQ fixture.
   The [v0.1.0-rc.1 verification manifest](releases/v0.1.0-rc.1-evidence.json)
   records the separate final replay after the vector alignment correction.
   The DE0-CV and default simulator builds are outside its scope.
2. **Resolve the ACT4 disposition.** The pinned raw result is
   **3,223/3,224**, with no case left unrun. Keep the VS WFI case recorded
   as a raw failure. The independent [guest WFI matrix][guest-wfi-matrix]
   and raw UART diagnostic justify the local architectural disposition.
   They do not waive the upstream verdict. For a clean upstream result,
   replay a checker that accepts the permitted outcomes, or record an
   applicable upstream disposition. Keep historical probe baselines
   separate, including the [Bare-mode PMP results][pmp-boundary].
3. **Close requirements not settled by the ACT4 count.** Record evidence
   and explicit assumptions for each mandatory row above. Finish the
   qualifying RAM PMA and LR/SC progress argument through the cache and
   translation paths, including mappings and acceptance at each upstream cut. The normal
   RAM backend timing and urgent I/D/DMA RAM service now have
   separate [proofs][lrsc-progress]. A [composed MemUnit/D-cache proof][translated-atomic-cache]
   connects the PTE and atomic request and reply paths under bounded backend
   service. [Finite DMA interference checks](TEST_STATUS.md#recovery-after-a-finite-overlapping-dma-write)
   add proved single- and repeated-overlap bus retry and full-CPU
   Bare and guest trace checks. The first interference-free attempt
   succeeds under the bus harness service assumptions. This is not an
   end-to-end proof for every compliant loop or schedule.
   Close the Zkt/Zvkt timing argument across the applicable frontend,
   execution and writeback controls. The connected scalar and vector
   proofs span ID admission through retirement under shared external
   stalls and redirects. A separate [full-CPU timing replay][live-register-timing]
   exercises adjacent register producers and consumers, including a
   vector comparison writing `v0` for a data-dependent merge. The
   replay is sampled evidence. The [public index edge
   replay][public-index-edges] extends it for gather and slide.
   An inductive miter complements the replay for one live-register
   vector sequence, not the full CPU.
   Audit Supervisor 1.13 and all Sha components against the implemented CSR, trap, interrupt and translation behavior,
   with directed tests for applicable cases missing from the selected suites.
4. **Publish a bounded claim only after those checks close.** Update the
   advertised features, document the claimed configuration and RAM scope,
   then rerun the release configuration and archive the reproducible
   manifest with the release. Distinguish project validation evidence from
   any separate RISC-V certification result.

[vector-alignment]: TEST_STATUS.md#discovery-vector-element-alignment
[guest-wfi-matrix]: TEST_STATUS.md#guest-wfi-controls-and-act4-disposition
[public-index-edges]: TEST_STATUS.md#public-gather-and-slide-index-edges
[live-register-timing]: TEST_STATUS.md#live-register-producerconsumer-timing
[post-mxr-replay]: TEST_STATUS.md#privileged-113-delta-review
[translated-atomic-cache]: TEST_STATUS.md#cold-two-stage-lrsc-translation
[qualification-followup]: TEST_STATUS.md#rva23-qualification-after-the-hedeleg-fix
[wfi-testplan]: https://github.com/riscv/riscv-arch-test/blob/8885b81f0ec407feed6e17ec17da5f8728429357/testplans/priv/InterruptsS.yaml
[wfi-tracking]: https://github.com/riscv/riscv-arch-test/issues/2511
[rva23-spec]: https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html
[rva23-act]: https://github.com/riscv/riscv-arch-test/blob/8885b81f0ec407feed6e17ec17da5f8728429357/docs/RVA23Cert.md
[h-delegation]: https://docs.riscv.org/reference/isa/v20240411/_attachments/riscv-privileged.pdf#page=138
[h-wfi]: https://docs.riscv.org/reference/isa/v20240411/_attachments/riscv-privileged.pdf#page=136
[discovery]: TEST_STATUS.md#opt-in-linux-isa-discovery-candidate
[core-act4]: TEST_STATUS.md#core-act4-with-the-discovery-reference
[fp-atomic]: TEST_STATUS.md#floating-point-and-atomic-act4-with-the-discovery-reference
[linux-fp]: TEST_STATUS.md#linux-lp64d-context-switching
[scalar-act4]: TEST_STATUS.md#additional-scalar-act4-suites-on-the-combined-reference
[supervisor-act4]: TEST_STATUS.md#additional-supervisor-113-and-exception-checks
[supervisor-contracts]: TEST_STATUS.md#supervisor-and-sha-architectural-contracts
[trap-modes]: TEST_STATUS.md#memory-trap-values-and-live-translation-mode-changes
[priv-act4]: TEST_STATUS.md#privileged-memory-and-counter-act4-with-the-discovery-reference
[qualification]: TEST_STATUS.md#discovery-qualification-follow-up
[pipeline-acceptance]: TEST_STATUS.md#pipeline-and-platform-acceptance-evidence
[redirect-timing]: TEST_STATUS.md#scalar-timing-with-public-frontend-redirects
[control-proof]: TEST_STATUS.md#inductive-control-and-ram-contracts
[candidate-memory]: TEST_STATUS.md#candidate-vector-timing-and-memory-path-acceptance
[candidate-replay]: TEST_STATUS.md#candidate-acceptance-replay
[leaf-sizes]: TEST_STATUS.md#sv39-leaf-sizes-and-translation-maintenance
[lrsc-progress]: TEST_STATUS.md#constrained-lrsc-progress-across-the-simulation-ram-path
[cold-lrsc]: TEST_STATUS.md#cold-two-stage-lrsc-translation
[dcache-ptw]: TEST_STATUS.md#page-table-reads-through-the-write-through-d-cache
[connected-timing]: TEST_STATUS.md#connected-timing-control-checks
[kvm-boot]: TEST_STATUS.md#full-kvm-guest-boot-on-the-discovery-candidate
[pmp-boundary]: TEST_STATUS.md#pmp-boundary-results-and-disposition

## Physical implementation

The documented DE0-CV build passes timing checks at 20 MHz and runs Linux with
an interactive UART shell. Physical timing closure and ISA/profile conformance
are separate properties; passing one does not prove the other. See
[current status](CURRENT_STATUS.md) and [test status](TEST_STATUS.md).
