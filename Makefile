# ===============================================
# Makefile for SystemVerilog + Verilator project
# ===============================================

PROJECT     = core
TOP_MODULE  = core_top
TB_PROGRAM  = tb/tb_verilator.cpp

# ツール
VERILATOR = verilator
PYTHON ?= python3
RISCV_PREFIX ?= riscv64-unknown-elf-
RISCV_GCC ?= $(RISCV_PREFIX)gcc
RISCV_OBJCOPY ?= $(RISCV_PREFIX)objcopy
RISCV_CFLAGS ?= -march=rv64ima_zicsr -mabi=lp64 -mcmodel=medany -nostdlib -nostartfiles
DTC ?= dtc
# Separate opt-in simulation platform for testing software discovery.
# This is not a claim of full RVA23S64 conformance.
EXPERIMENTAL_RVA23_DISCOVERY ?= 0
ifeq ($(EXPERIMENTAL_RVA23_DISCOVERY),1)
override EXPERIMENTAL_RVA23_INTEGRATION = 1
else ifneq ($(EXPERIMENTAL_RVA23_DISCOVERY),0)
$(error EXPERIMENTAL_RVA23_DISCOVERY must be 0 or 1)
endif
EXPERIMENTAL_RVA23_INTEGRATION ?= 0
ifeq ($(EXPERIMENTAL_RVA23_INTEGRATION),1)
# One simulator to exercise the combined implementation. This is not an ISA
# profile declaration. Linux discovery stays in the individual test DTBs.
override CACHE_BLOCK_BYTES = 64
override SIM_RAM_BOUNDED = 1
override EXPERIMENTAL_BITMANIP = 1
override EXPERIMENTAL_MOP = 1
override EXPERIMENTAL_ZFA = 1
override EXPERIMENTAL_ZICBOM = 1
override EXPERIMENTAL_ZICBOZ = 1
override EXPERIMENTAL_ZAWRS = 1
override EXPERIMENTAL_SSNPM = 1
override EXPERIMENTAL_SSTC = 1
override EXPERIMENTAL_SVINVAL = 1
override EXPERIMENTAL_SVNAPOT = 1
override EXPERIMENTAL_SVPBMT = 1
override EXPERIMENTAL_SSCOFPMF = 1
override EXPERIMENTAL_ZICCLSM = 1
override EXPERIMENTAL_VECTOR_FP = 1
override EXPERIMENTAL_H_KVM = 1
override EXPERIMENTAL_SHA_STATEEN = 1
else ifneq ($(EXPERIMENTAL_RVA23_INTEGRATION),0)
$(error EXPERIMENTAL_RVA23_INTEGRATION must be 0 or 1)
endif
CACHE_BLOCK_BYTES ?= 32
DCACHE_LINE_COUNT ?= 128
DCACHE_STORE_BUFFER_DEPTH ?= 4
DCACHE_WRITE_BACK ?= 0
DCACHE_DATA_RAM_STYLE ?= 0
RAM_LATENCY_SHIM ?= 0
ICACHE_LINE_COUNT ?= 128
ICACHE_DATA_RAM_STYLE ?= 0
BP_PHT_ENTRIES ?= 128
BP_ENABLE ?= 1
BP_BTB_ENTRIES ?= 32
BP_RAS_ENTRIES ?= 8
VERILATOR_DEFINES = -DSVCPU_DCACHE_LINE_COUNT=$(DCACHE_LINE_COUNT) -DSVCPU_DCACHE_STORE_BUFFER_DEPTH=$(DCACHE_STORE_BUFFER_DEPTH) -DSVCPU_DCACHE_WRITE_BACK=$(DCACHE_WRITE_BACK) -DSVCPU_DCACHE_DATA_RAM_STYLE=$(DCACHE_DATA_RAM_STYLE)
VERILATOR_DEFINES += -DSVCPU_ICACHE_LINE_COUNT=$(ICACHE_LINE_COUNT) -DSVCPU_ICACHE_DATA_RAM_STYLE=$(ICACHE_DATA_RAM_STYLE)
VERILATOR_DEFINES += -DSVCPU_BP_PHT_ENTRIES=$(BP_PHT_ENTRIES) -DSVCPU_BP_BTB_ENTRIES=$(BP_BTB_ENTRIES) -DSVCPU_BP_RAS_ENTRIES=$(BP_RAS_ENTRIES)
VERILATOR_DEFINES += -DSVCPU_BP_ENABLE=$(BP_ENABLE)
ifeq ($(CACHE_BLOCK_BYTES),64)
VERILATOR_DEFINES += -DSVCPU_CACHE_BLOCK_BYTES=64
else ifneq ($(CACHE_BLOCK_BYTES),32)
$(error CACHE_BLOCK_BYTES must be 32 or 64)
endif
# TLB entries per translation unit (performance only). The define is added only
# for a non-default size so the default build record is unchanged.
TLB_ENTRIES ?= 8
ifneq ($(TLB_ENTRIES),8)
VERILATOR_DEFINES += -DSVCPU_TLB_ENTRIES=$(TLB_ENTRIES)
endif
# Carry-chain PMP compares on the critical checkers (same results; board timing).
PMP_CARRY_COMPARE ?= 0
ifeq ($(EXPERIMENTAL_RVA23_DISCOVERY),1)
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_RVA23_DISCOVERY=1
endif
ACT4_EXT_IRQ ?= 0
ifeq ($(ACT4_EXT_IRQ),1)
VERILATOR_DEFINES += -DSVCPU_ACT4_EXT_IRQ=1
endif
# Development-only FP builds. Only the RV64GC simulator advertises FP in misa.
EXPERIMENTAL_FP_STATE ?= 0
EXPERIMENTAL_FP_ARITH ?= 0
EXPERIMENTAL_RV64GC ?= 0
EXPERIMENTAL_BITMANIP ?= 0
EXPERIMENTAL_MOP ?= 0
EXPERIMENTAL_ZICBOZ ?= 0
EXPERIMENTAL_ZICBOM ?= 0
EXPERIMENTAL_SVNAPOT ?= 0
EXPERIMENTAL_SVPBMT ?= 0
EXPERIMENTAL_SSCOFPMF ?= 0
EXPERIMENTAL_ZICCLSM ?= 0
EXPERIMENTAL_VECTOR_CFG ?= 0
EXPERIMENTAL_VECTOR_INT ?= 0
EXPERIMENTAL_VECTOR_LDST ?= 0
EXPERIMENTAL_VECTOR_FP ?= 0
ifeq ($(EXPERIMENTAL_VECTOR_FP),1)
override EXPERIMENTAL_VECTOR_LDST = 1
override EXPERIMENTAL_ZFHMIN = 1
endif
ifeq ($(EXPERIMENTAL_VECTOR_LDST),1)
override EXPERIMENTAL_VECTOR_INT = 1
endif
ifeq ($(EXPERIMENTAL_VECTOR_INT),1)
override EXPERIMENTAL_VECTOR_CFG = 1
endif
EXPERIMENTAL_ZAWRS ?= 0
EXPERIMENTAL_SSNPM ?= 0
EXPERIMENTAL_SSTC ?= 0
EXPERIMENTAL_SVINVAL ?= 0
EXPERIMENTAL_H_BARE ?= 0
EXPERIMENTAL_H_VS_SV39 ?= 0
EXPERIMENTAL_H_G_SV39X4 ?= 0
EXPERIMENTAL_H_VMEM ?= 0
EXPERIMENTAL_H_KVM ?= 0
EXPERIMENTAL_SHA_STATEEN ?= 0
ifneq ($(filter 1,$(EXPERIMENTAL_SHA_STATEEN) $(EXPERIMENTAL_H_KVM)),)
override EXPERIMENTAL_H_VMEM = 1
endif
ifeq ($(EXPERIMENTAL_H_KVM),1)
override EXPERIMENTAL_H_G_TLB = 1
endif
EXPERIMENTAL_H_G_TLB ?= 0
ifneq ($(filter 1,$(EXPERIMENTAL_H_VMEM) $(EXPERIMENTAL_H_G_TLB)),)
override EXPERIMENTAL_H_G_SV39X4 = 1
endif
ifeq ($(EXPERIMENTAL_H_G_SV39X4),1)
override EXPERIMENTAL_H_VS_SV39 = 1
endif
ifeq ($(EXPERIMENTAL_H_VS_SV39),1)
override EXPERIMENTAL_H_BARE = 1
endif
$(foreach ext,ZICBOZ ZICBOM SSTC SVINVAL SVNAPOT SVPBMT ZAWRS SSNPM SSCOFPMF ZICCLSM VECTOR_CFG VECTOR_INT VECTOR_LDST VECTOR_FP H_BARE H_VS_SV39 H_G_SV39X4 H_VMEM H_G_TLB H_KVM SHA_STATEEN,\
  $(if $(filter 1,$(EXPERIMENTAL_$(ext))),\
    $(eval VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_$(ext)=1),\
    $(if $(filter-out 0,$(EXPERIMENTAL_$(ext))),$(error EXPERIMENTAL_$(ext) must be 0 or 1))))
ifneq ($(filter 1,$(EXPERIMENTAL_ZICBOZ) $(EXPERIMENTAL_ZICBOM)),)
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_CMO=1
endif
ifneq ($(filter 1,$(EXPERIMENTAL_ZICBOM) $(EXPERIMENTAL_SVPBMT) $(EXPERIMENTAL_H_VS_SV39)),)
ifneq ($(DCACHE_WRITE_BACK),0)
$(error Zicbom, Svpbmt and H VS-stage paging require the write-through D-cache)
endif
endif
ifeq ($(EXPERIMENTAL_MOP),1)
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_MOP=1
else ifneq ($(EXPERIMENTAL_MOP),0)
$(error EXPERIMENTAL_MOP must be 0 or 1)
endif
EXPERIMENTAL_ZFHMIN ?= 0
EXPERIMENTAL_ZFA ?= 0
ifeq ($(EXPERIMENTAL_ZFA),1)
override EXPERIMENTAL_RV64GC = 1
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_ZFA=1
else ifneq ($(EXPERIMENTAL_ZFA),0)
$(error EXPERIMENTAL_ZFA must be 0 or 1)
endif
ifeq ($(EXPERIMENTAL_ZFHMIN),1)
override EXPERIMENTAL_RV64GC = 1
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_ZFHMIN=1
else ifneq ($(EXPERIMENTAL_ZFHMIN),0)
$(error EXPERIMENTAL_ZFHMIN must be 0 or 1)
endif
ifeq ($(EXPERIMENTAL_RV64GC),1)
override EXPERIMENTAL_FP_ARITH = 1
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_RV64GC=1
else ifneq ($(EXPERIMENTAL_RV64GC),0)
$(error EXPERIMENTAL_RV64GC must be 0 or 1)
endif
ifeq ($(EXPERIMENTAL_FP_ARITH),1)
override EXPERIMENTAL_FP_STATE = 1
else ifneq ($(EXPERIMENTAL_FP_ARITH),0)
$(error EXPERIMENTAL_FP_ARITH must be 0 or 1)
endif
ifeq ($(EXPERIMENTAL_FP_STATE),1)
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_FP_STATE=1
endif
ifneq ($(PMP_CARRY_COMPARE),0)
VERILATOR_DEFINES += -DSVCPU_PMP_CARRY_COMPARE=$(PMP_CARRY_COMPARE)
endif
# Simulation-only RAM latency shim (C3 M1). The source is added only when enabled,
# so the default file list and build are unchanged.
ifeq ($(RAM_LATENCY_SHIM),1)
VERILATOR_DEFINES += -DSVCPU_RAM_LATENCY_SHIM tb/model/membus_latency_shim.sv
endif

# Restrict environments may lack a working xargs, provide our shim.
export PATH := $(abspath tools):$(PATH)

# ディレクトリ
SRC_DIR   = src
OBJ_DIR   = obj_dir
INPUT_OBJ_DIR = obj_dir_input
TRACE_OBJ_DIR = obj_dir_trace
LOCKSTEP_OBJ_DIR = obj_dir_lockstep

# Whisper differential lockstep
WHISPER_DIR ?= whisper
WHISPER_BUILD_DIR ?= $(WHISPER_DIR)/build-Linux
WHISPER_LIB ?= $(WHISPER_BUILD_DIR)/librvcore.a
WHISPER_LOCKSTEP_DIR ?= tools/whisper_lockstep

LOCKSTEP_CPP_SRCS = \
	$(WHISPER_LOCKSTEP_DIR)/WhisperRef.cpp \
	$(WHISPER_DIR)/virtual_memory/VirtMem.cpp \
	$(WHISPER_DIR)/virtual_memory/Tlb.cpp \
	$(WHISPER_DIR)/pci/Pci.cpp \
	$(WHISPER_DIR)/pci/PciDev.cpp \
	$(WHISPER_DIR)/pci/virtio/Blk.cpp \
	$(WHISPER_DIR)/pci/virtio/Virtio.cpp

LOCKSTEP_CPPFLAGS = \
	-I$(abspath $(WHISPER_DIR)) \
	-I$(abspath $(WHISPER_DIR)/pci) \
	-I$(abspath $(WHISPER_DIR)/pci/virtio) \
	-I$(abspath $(WHISPER_LOCKSTEP_DIR))

LOCKSTEP_LDFLAGS = $(abspath $(WHISPER_LIB)) -pthread -lz

OPENSBI_ELF ?= build/external/opensbi/build/platform/generic/firmware/fw_jump.elf

# トップモジュール名
TOP       = core_top

# テストベンチ (C++)
TB        = tb/tb_verilator.cpp

# ソースリスト
FILELIST  = core.f
RTL_SRCS  = $(shell sed '/^\#/d;/^$$/d' $(FILELIST))
# Simulation RAM backend: `sim` (default, src/memory.sv) or `sdram_model`
# (adapter -> bridge64 -> native16 @20 MHz -> clock-sampled SDRAM model with a
# through-adapter preloader). The sdram_model file list includes core.f.
RAM_BACKEND ?= sim
SDRAM_BACKEND_SRCS = rtl/bus/membus_sdram_adapter.sv fpga/de0-cv/sdram/rtl/sdram_bridge64.sv \
	fpga/de0-cv/sdram/rtl/sdram_native16.sv tb/model/sdram_cycle_model16.sv tb/model/sdram_preloader.sv
ifeq ($(RAM_BACKEND),sdram_model)
VERILATOR_DEFINES += -DSVCPU_RAM_SDRAM_MODEL
FILELIST = tb/model/sdram_backend.f
RTL_SRCS = $(shell sed '/^\#/d;/^$$/d' core.f) $(SDRAM_BACKEND_SRCS)
else ifneq ($(RAM_BACKEND),sim)
$(error RAM_BACKEND must be sim or sdram_model)
endif

ifeq ($(EXPERIMENTAL_BITMANIP),1)
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_BITMANIP=1
else ifneq ($(EXPERIMENTAL_BITMANIP),0)
$(error EXPERIMENTAL_BITMANIP must be 0 or 1)
endif

# Physical 8N1 UART backend for the common 20 MHz board clock. Default simulation
# keeps its byte/DPI backend. External RX is held idle by the C++ harness.
PHYSICAL_UART ?= 0
ifeq ($(PHYSICAL_UART),1)
UART_PHYSICAL_SRCS = rtl/peripheral/uart16550_regs.sv fpga/de0-cv/rtl/uart_baud_gen.sv \
	fpga/de0-cv/rtl/uart_tx.sv fpga/de0-cv/rtl/uart_rx.sv fpga/de0-cv/rtl/uart_phy.sv \
	rtl/peripheral/uart16550_serial.sv
VERILATOR_DEFINES += -DSVCPU_PHYSICAL_UART -CFLAGS -DENABLE_PHYSICAL_UART $(UART_PHYSICAL_SRCS)
RTL_SRCS += $(UART_PHYSICAL_SRCS)
else ifneq ($(PHYSICAL_UART),0)
$(error PHYSICAL_UART must be 0 or 1)
endif

ifeq ($(EXPERIMENTAL_VECTOR_INT),1)
VECTOR_INT_RTL = rtl/vector/vector_intunit.sv
RTL_SRCS += $(VECTOR_INT_RTL)
endif

# Verilator-only experimental FP arithmetic, independent of the default SoC.
ifeq ($(EXPERIMENTAL_FP_ARITH),1)
HARDFLOAT_SRC = build/external/HardFloat-1/source
HARDFLOAT_V = $(addprefix $(HARDFLOAT_SRC)/,HardFloat_primitives.v HardFloat_rawFN.v \
	isSigNaNRecFN.v fNToRecFN.v recFNToFN.v addRecFN.v mulRecFN.v mulAddRecFN.v \
	compareRecFN.v recFNToRecFN.v iNToRecFN.v recFNToIN.v RISCV/HardFloat_specialize.v) \
	build/external/HardFloat-1-verilator/divSqrtRecFN_small.v
HARDFLOAT_HEADERS = $(addprefix $(HARDFLOAT_SRC)/,HardFloat_consts.vi HardFloat_localFuncs.vi RISCV/HardFloat_specialize.vi)
FP_ARITH_RTL = rtl/fpu/fp_arith.sv rtl/fpu/fp_divsqrt.sv rtl/fpu/fp_convert.sv
ifeq ($(EXPERIMENTAL_VECTOR_FP),1)
FP_ARITH_RTL += rtl/fpu/fp_estimate.sv
endif
ifeq ($(EXPERIMENTAL_ZFA),1)
FP_ARITH_RTL += rtl/fpu/fp_zfa_round.sv
endif
FP_ARITH_LINT = rtl/fpu/hardfloat.verilator.vlt
RTL_SRCS += $(HARDFLOAT_V) $(HARDFLOAT_HEADERS) $(FP_ARITH_RTL) $(FP_ARITH_LINT)
VERILATOR_DEFINES += -DSVCPU_EXPERIMENTAL_FP_ARITH=1 -I$(HARDFLOAT_SRC) \
	-I$(HARDFLOAT_SRC)/RISCV $(FP_ARITH_LINT) $(HARDFLOAT_V) $(FP_ARITH_RTL)
endif

# 実行バイナリ名
SIM       = $(OBJ_DIR)/sim
INPUT_SIM = $(INPUT_OBJ_DIR)/sim
TRACE_SIM = $(TRACE_OBJ_DIR)/sim
LOCKSTEP_SIM = $(LOCKSTEP_OBJ_DIR)/sim
SIM_NAME = sim

# ラン用パラメータ
ROM ?= core/test/hex/sample_ecall.hex
RAM ?= $(ROM)
CYCLES ?= 20

# テスト用パラメータ
TEST_BUILD_DIR ?= build/test
C_TEST_BUILD_DIR ?= $(TEST_BUILD_DIR)/c_tests
BOOTROM ?= $(TEST_BUILD_DIR)/bootrom.hex
BOOTROM_OBJ = $(TEST_BUILD_DIR)/bootrom.o
BOOTROM_BIN = $(TEST_BUILD_DIR)/bootrom.bin
TEST_DIR ?= core/test/share
TEST ?= rv32ui-p-simple
SUITE ?= rv32ui-p
TEST_OUT ?= results
TEST_TIMEOUT ?= 10
# The seeded vector workload stresses instruction fetch under RAM backpressure.
VECTOR_INT_TEST_TIMEOUT ?= 45
RAM_BASE ?= 0x80000000
TEST_ARGS ?=
TEST_RUNNER ?= tools/run_riscv_tests.py
DBG_ADDR ?= 0x40000000
C_TEST ?= debug_output
# C test sources and the shared harness (bootrom/entry/link script).
C_TEST_SRC_DIR ?= core/test
C_TEST_COMMON_DIR ?= tb/sw/common
BOOTROM_SRC ?= $(C_TEST_COMMON_DIR)/bootrom.S
C_TEST_ENTRY ?= $(C_TEST_COMMON_DIR)/entry.S
C_TEST_LD ?= $(C_TEST_COMMON_DIR)/link.ld
C_TEST_HARNESS_DEFS ?= -DDEBUG_MMIO_ADDR=$(DBG_ADDR) -DRAM_BASE_ADDR=$(RAM_BASE)
C_TEST_ELF = $(C_TEST_BUILD_DIR)/$(C_TEST).elf
C_TEST_BIN = $(C_TEST_BUILD_DIR)/$(C_TEST).bin
C_TEST_HEX = $(C_TEST_BUILD_DIR)/$(C_TEST).bin.hex
INPUT_TEXT ?= A
OS2_MIN_DIR ?= core/test/os2_min
OS2_MIN_CFLAGS ?= $(RISCV_CFLAGS) -std=gnu11 -fno-builtin
OS2_MIN_DEFS ?=
OS2_MIN_NAME ?= kernel
OS2_MIN_SRCS := $(wildcard $(OS2_MIN_DIR)/*.c) $(wildcard $(OS2_MIN_DIR)/*.S)
OS2_MIN_BUILD_DIR ?= build/os2_min
OS2_MIN_ELF = $(OS2_MIN_BUILD_DIR)/$(OS2_MIN_NAME).elf
OS2_MIN_BIN = $(OS2_MIN_BUILD_DIR)/$(OS2_MIN_NAME).bin
OS2_MIN_HEX = $(OS2_MIN_BUILD_DIR)/$(OS2_MIN_NAME).bin.hex
# Platform capacity profile (C3 M3c):
#   legacy  - default simulation platform, unchanged: 128 MiB RAM image, DTB
#             source 0x87f00000, outputs in build/platform/;
#   de0cv64 - DE0-CV board profile: 64 MiB RAM (bounded decode, full-range
#             normal/cacheable memory), 20 MHz timebase DTS, DTB source
#             0x83f00000, outputs in build/platform/de0cv64/ so the artifacts of
#             the two profiles never mix.
PLATFORM_PROFILE ?= legacy
ifeq ($(EXPERIMENTAL_RVA23_DISCOVERY),1)
ifneq ($(PLATFORM_PROFILE),legacy)
$(error EXPERIMENTAL_RVA23_DISCOVERY is only supported on the legacy simulation platform)
endif
endif
LINUX_BOOTROM_ADDR ?= 0x80000000
# Offset of OpenSBI's FDT copy (generic FW_JUMP_FDT_ADDR - FW_TEXT_START; the
# built fw_jump.elf has fw_next_arg1 = 0x82200000). Reserved in the RAM image.
LINUX_FDT_RELOC_OFFSET ?= 0x2200000
LINUX_FDT_RELOC_RESERVE ?= 0x10000
ifeq ($(PLATFORM_PROFILE),legacy)
ifeq ($(EXPERIMENTAL_RVA23_DISCOVERY),1)
PLATFORM_BUILD_DIR = build/platform/rva23-discovery
DTS ?= platform/riscv_cpu_rva23_candidate.dts
OBJ_DIR = obj_dir_rva23_discovery
INPUT_OBJ_DIR = obj_dir_rva23_discovery_input
TRACE_OBJ_DIR = obj_dir_rva23_discovery_trace
LOCKSTEP_OBJ_DIR = obj_dir_rva23_discovery_lockstep
else
PLATFORM_BUILD_DIR = build/platform
DTS ?= platform/riscv_cpu.dts
endif
LINUX_DTB_ADDR ?= 0x87f00000
LINUX_DTB_OFFSET ?= 0x7f00000
LINUX_RAM_SIZE ?= 0x8000000
# Opt in to the physical extent actually provisioned by the simulator.
SIM_RAM_BOUNDED ?= $(EXPERIMENTAL_SVPBMT)
ifeq ($(SIM_RAM_BOUNDED),1)
VERILATOR_DEFINES += -DSVCPU_RAM_SIZE_BYTES=$(shell printf %d $(LINUX_RAM_SIZE))
else ifneq ($(SIM_RAM_BOUNDED),0)
$(error SIM_RAM_BOUNDED must be 0 or 1)
endif
else ifeq ($(PLATFORM_PROFILE),de0cv64)
PLATFORM_BUILD_DIR = build/platform/de0cv64
DTS ?= platform/riscv_cpu_de0cv64.dts
LINUX_DTB_ADDR ?= 0x83f00000
LINUX_DTB_OFFSET ?= 0x3f00000
LINUX_RAM_SIZE ?= 0x4000000
# The board has exactly 64 MiB; checked at parse time, so it applies to every
# target (simulator builds included), not only to the image targets.
ifneq ($(shell printf %d $(LINUX_RAM_SIZE)),67108864)
$(error PLATFORM_PROFILE=de0cv64 requires LINUX_RAM_SIZE=0x4000000, got $(LINUX_RAM_SIZE))
endif
# RTL capacity, as a decimal value (no shell quoting of an SV literal).
VERILATOR_DEFINES += -DSVCPU_RAM_SIZE_BYTES=$(shell printf %d $(LINUX_RAM_SIZE))
# Profile-isolated simulator directories (a command-line OBJ_DIR still wins;
# the sim.cfg guard below rejects reusing a directory built for another config).
OBJ_DIR = obj_dir_de0cv64
INPUT_OBJ_DIR = obj_dir_input_de0cv64
TRACE_OBJ_DIR = obj_dir_trace_de0cv64
LOCKSTEP_OBJ_DIR = obj_dir_lockstep_de0cv64
else
$(error PLATFORM_PROFILE must be legacy or de0cv64)
endif
DTB ?= $(PLATFORM_BUILD_DIR)/riscv_cpu.dtb
LINUX_BOOTROM_SRC ?= platform/bootrom_linux.S
LINUX_BOOTROM_OBJ = $(PLATFORM_BUILD_DIR)/bootrom_linux.o
LINUX_BOOTROM_BIN = $(PLATFORM_BUILD_DIR)/bootrom_linux.bin
LINUX_BOOTROM_HEX = $(PLATFORM_BUILD_DIR)/bootrom_linux.hex
# Records the profile values; artifacts depend on it, so changing any value
# (for example LINUX_DTB_ADDR=...) rebuilds the bootrom, DTB and RAM images.
PLATFORM_CFG = $(PLATFORM_BUILD_DIR)/platform.cfg
BOOTARGS_CHECK_SRC ?= platform/bootargs_check.S
BOOTARGS_CHECK_ELF = $(PLATFORM_BUILD_DIR)/bootargs_check.elf
BOOTARGS_CHECK_BIN = $(PLATFORM_BUILD_DIR)/bootargs_check.bin
BOOTARGS_CHECK_RAM_HEX = $(PLATFORM_BUILD_DIR)/bootargs_check_ram.hex
OPENSBI_PAYLOAD_SRCS = platform/opensbi_payload_entry.S platform/opensbi_payload.c
OPENSBI_PAYLOAD_LD ?= platform/opensbi_payload.ld
OPENSBI_PAYLOAD_ELF = build/platform/opensbi_payload.elf
OPENSBI_PAYLOAD_BIN = build/platform/opensbi_payload.bin
OPENSBI_BIN ?=
OPENSBI_RAM_HEX = $(PLATFORM_BUILD_DIR)/opensbi_ram.hex
OPENSBI_CYCLES ?= 200000000
LINUX_IMAGE_BIN ?=
LINUX_IMAGE_OFFSET ?= 0x200000

# =====================================================
# ルール
# =====================================================

.PHONY: all build build-input build-trace build-lockstep run run-lockstep run-opensbi-lockstep clean dtb linux-bootrom-build linux-ram-image test-linux-bootargs opensbi-payload-build test-opensbi-payload opensbi-ram-image run-opensbi run-opensbi-input test test-one test-suite test-rv32ui test-rv32um test-rv32ua test-rv32uc test-rv32mi test-rv32si test-rv64ui test-rv64um test-rv64ua test-rv64uc test-rv64mi test-rv64si test-smoke bootrom-build c-test c-test-build test-output test-input test-input-interactive test-dma test-uart test-uart-input test-uart-regs test-uart-tx-irq test-uart-tx-seip test-uart-rx-seip test-mswi test-mtime os2-min-build test-os2-min test-os2-min-input test-os2-min-strap test-os2-min-sv39 test-os2-min-pmp test-os2-min-user test-custom-all test-riscv-all trace-c-test trace-output trace-dma



# 2️⃣ シミュレーション実行
run: $(SIM)
	$(SIM) $(ROM) $(RAM) $(CYCLES)

ifeq ($(EXPERIMENTAL_FP_ARITH),1)
$(HARDFLOAT_V) $(HARDFLOAT_HEADERS):
	@echo "Missing $@. Run: bash tools/setup-hardfloat.sh" >&2
	@exit 1
endif

# The sim.cfg guards (order-only) run before any use of an existing simulator.
$(SIM): $(RTL_SRCS) $(TB) $(FILELIST) | check-sim-cfg
	$(MAKE) build

$(INPUT_SIM): $(RTL_SRCS) $(TB) $(FILELIST) | check-input-sim-cfg
	$(MAKE) build-input

$(TRACE_SIM): $(RTL_SRCS) $(TB) $(FILELIST) | check-trace-sim-cfg
	$(MAKE) build-trace

$(LOCKSTEP_SIM): $(RTL_SRCS) $(TB) $(FILELIST) \
		$(WHISPER_LOCKSTEP_DIR)/WhisperRef.hpp \
		$(WHISPER_LOCKSTEP_DIR)/WhisperRef.cpp \
		$(WHISPER_LIB) \
		$(LOCKSTEP_CPP_SRCS) | check-lockstep-sim-cfg
	$(MAKE) build-lockstep

# Lockstep executable run.
# ROM/RAM are the same images consumed by the RTL simulator.
run-lockstep: $(LOCKSTEP_SIM)
	test -f "$(OPENSBI_ELF)" || (echo "Missing OPENSBI_ELF=$(OPENSBI_ELF)"; exit 1)
	test -f "$(DTB)" || (echo "Missing DTB=$(DTB)"; exit 1)
	WHISPER_OPENSBI_ELF="$(abspath $(OPENSBI_ELF))" \
	WHISPER_DTB="$(abspath $(DTB))" \
	DBG_ADDR="$(DBG_ADDR)" \
	$(LOCKSTEP_SIM) "$(ROM)" "$(RAM)" "$(CYCLES)" $(SIM_EXTRA_ARGS)

# 単体テスト実行
# 例: make test TEST=rv32ui-p-add
test test-one: $(SIM) bootrom-build
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_DIR) $(TEST) --rom $(BOOTROM) --ram_base $(RAM_BASE) -o $(TEST_OUT) -t $(TEST_TIMEOUT) $(TEST_ARGS)

# riscv-tests の suite 実行
# 例: make test-suite SUITE=rv32ui-p
test-suite: $(SIM) bootrom-build
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_DIR) $(SUITE) --rom $(BOOTROM) --ram_base $(RAM_BASE) -o $(TEST_OUT)/$(SUITE) -t $(TEST_TIMEOUT) $(TEST_ARGS)

test-rv32ui: SUITE=rv32ui-p
test-rv32ui: test-suite

test-rv32um: SUITE=rv32um-p
test-rv32um: test-suite

test-rv32ua: SUITE=rv32ua-p
test-rv32ua: test-suite

test-rv32uc: SUITE=rv32uc-p
test-rv32uc: test-suite

test-rv32mi: SUITE=rv32mi-p
test-rv32mi: test-suite

test-rv32si: SUITE=rv32si-p
test-rv32si: test-suite

.PHONY: build-rv64-div-rem-tests test-rv64-div-rem
build-rv64-div-rem-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-div-rem
	$(RISCV_GCC) -march=rv64imac_zicsr -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_div_rem_edges.S \
		-o $(TEST_BUILD_DIR)/rv64-div-rem/edges.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-div-rem/edges.elf $(TEST_BUILD_DIR)/rv64-div-rem/edges.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-div-rem/edges.bin > $(TEST_BUILD_DIR)/rv64-div-rem/edges.elf.bin.hex

test-rv64-div-rem: $(SIM) bootrom-build build-rv64-div-rem-tests
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-div-rem --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-div-rem -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-directed
test-rv64-directed: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rv64-directed
	set -e; for name in mconfigptr hpm_s hpm_u mip_seip minstret compressed_mtval fence_i stvec remw_zero pmp_upper_bank pmp_lock_csrs pmp_lock_access zicond zicond_illegal fetch_pma_bare fetch_pma_sv39 \
		data_pma_bare data_pma_sv39 ptw_pma sie_alias xret_mprv csr_views minstret_forward scounterenw priv_xlen \
		fetch_context_same fetch_context_interior fetch_context_split; do \
		elf=$(TEST_BUILD_DIR)/rv64-directed/$$name.elf; \
		src=tb/sw/directed/rv64_arch.S; \
		case $$name in fetch_context_*) src=tb/sw/directed/rv64_fetch_context.S;; esac; \
		$(RISCV_GCC) -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DEXPECT_ZICBOM=$(EXPERIMENTAL_ZICBOM) -DEXPECT_ZICBOZ=$(EXPERIMENTAL_ZICBOZ) \
			-DEXPECT_SSTC=$(EXPERIMENTAL_SSTC) -DEXPECT_SSNPM=$(EXPERIMENTAL_SSNPM) -DEXPECT_SVPBMT=$(EXPERIMENTAL_SVPBMT) -DEXPECT_SSCOFPMF=$(EXPERIMENTAL_SSCOFPMF) \
			-DEXPECT_H_BARE=$(EXPERIMENTAL_H_BARE) -DEXPECT_H_G_SV39X4=$(EXPERIMENTAL_H_G_SV39X4) \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name "$$src" -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-directed --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-directed -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Check supervisor timer control and CBO memory effects independently of ACT4.
.PHONY: test-rv64-rva23-dev
test-rv64-rva23-dev: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rv64-rva23-dev
	set -e; for name in zicbom zicboz sstc zawrs ssnpm; do \
		elf=$(TEST_BUILD_DIR)/rv64-rva23-dev/$$name.elf; \
		$(RISCV_GCC) -march=rv64imac_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DCACHE_BLOCK_BYTES=$(CACHE_BLOCK_BYTES) \
			-DTEST_$$name tb/sw/directed/rv64_rva23_dev.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-rva23-dev --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-rva23-dev -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Bare-mode guest fixtures shared by the opt-in RTL and reference simulators.
.PHONY: build-rv64-h-bare-tests
build-rv64-h-bare-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-bare
	set -e; for name in hs vs machine vu guards irq_vs irq_vtimer irq_vext irq_hs bare_mem; do \
		elf=$(TEST_BUILD_DIR)/rv64-h-bare/$$name.elf; \
		src=tb/sw/directed/rv64_h_bare_edges.S; test_name=$$name; irq=1; \
		case $$name in \
			hs|vs|machine) src=tb/sw/directed/rv64_h_bare.S;; \
			irq_vtimer) test_name=irq_vs; irq=5;; \
			irq_vext) test_name=irq_vs; irq=9;; \
		esac; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei_zicntr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$test_name -DVS_IRQ_CODE=$$irq "$$src" -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

.PHONY: test-rv64-h-bare
test-rv64-h-bare: $(SIM) bootrom-build build-rv64-h-bare-tests
	test "$(EXPERIMENTAL_H_BARE)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-bare --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-bare -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Test the profile-specific H delegation bits without relying on ACT4.
.PHONY: test-rv64-hedeleg
test-rv64-hedeleg: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_H_BARE)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-hedeleg
	$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
		-DEXPECT_HEDELEG_113=$(EXPERIMENTAL_RVA23_DISCOVERY) -T tb/sw/directed/rv64_arch.ld \
		tb/sw/directed/rv64_hedeleg.S -o $(TEST_BUILD_DIR)/rv64-hedeleg/hedeleg.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-hedeleg/hedeleg.elf $(TEST_BUILD_DIR)/rv64-hedeleg/hedeleg.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-hedeleg/hedeleg.bin > $(TEST_BUILD_DIR)/rv64-hedeleg/hedeleg.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-hedeleg --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-hedeleg -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Check both architecturally permitted VS WFI outcomes without changing ACT4.
.PHONY: test-rv64-vs-wfi-outcome
test-rv64-vs-wfi-outcome: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_RVA23_DISCOVERY)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome
	$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_vs_wfi_outcome.S \
		-o $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome/outcome.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome/outcome.elf $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome/outcome.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome/outcome.bin > $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome/outcome.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vs-wfi-outcome --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vs-wfi-outcome -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-wfi-guest-controls-tests test-rv64-wfi-guest-controls
build-rv64-wfi-guest-controls-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-wfi-guest-controls
	set -e; for vu in 0 1; do for tw in 0 1; do for vtw in 0 1; do \
		elf=$(TEST_BUILD_DIR)/rv64-wfi-guest-controls/vu-$$vu-tw-$$tw-vtw-$$vtw.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_VU=$$vu -DTEST_TW=$$tw -DTEST_VTW=$$vtw -T tb/sw/directed/rv64_arch.ld \
			tb/sw/directed/rv64_wfi_guest_controls.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done; done; done

test-rv64-wfi-guest-controls: $(SIM) bootrom-build build-rv64-wfi-guest-controls-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-wfi-guest-controls --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-wfi-guest-controls -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-sv39-leaf-tests test-rv64-sv39-leaf
build-rv64-sv39-leaf-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-sv39-leaf
	$(RISCV_GCC) -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_sv39_leaf_sizes.S \
		-o $(TEST_BUILD_DIR)/rv64-sv39-leaf/remap.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-sv39-leaf/remap.elf $(TEST_BUILD_DIR)/rv64-sv39-leaf/remap.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-sv39-leaf/remap.bin > $(TEST_BUILD_DIR)/rv64-sv39-leaf/remap.elf.bin.hex

test-rv64-sv39-leaf: $(SIM) bootrom-build build-rv64-sv39-leaf-tests
	test "$(EXPERIMENTAL_SVINVAL):$(RAM_BACKEND)" = 1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-sv39-leaf --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-sv39-leaf -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-svnapot-tests test-rv64-svnapot
build-rv64-svnapot-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-svnapot
	set -e; for stage in 0 1 2; do \
		for addr in 0 1; do \
			elf=$(TEST_BUILD_DIR)/rv64-svnapot/stage-$$stage-address-fence-$$addr.elf; \
			$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
				-DTEST_STAGE=$$stage -DTEST_PER_ADDRESS=$$addr -T tb/sw/directed/rv64_arch.ld \
				tb/sw/directed/rv64_svnapot_range.S -o "$$elf"; \
			$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
			$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
		done; \
	done

test-rv64-svnapot: $(SIM) bootrom-build build-rv64-svnapot-tests
	test "$(EXPERIMENTAL_SVNAPOT):$(EXPERIMENTAL_H_G_SV39X4):$(RAM_BACKEND)" = 1:1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-svnapot --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-svnapot -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-ssccptr-tests test-rv64-ssccptr
build-rv64-ssccptr-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-ssccptr
	set -e; for rotation in 0 1 2; do \
		elf=$(TEST_BUILD_DIR)/rv64-ssccptr/rotation-$$rotation.elf; \
		$(RISCV_GCC) -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_TABLE_ROTATION=$$rotation -T tb/sw/directed/rv64_arch.ld \
			tb/sw/directed/rv64_ssccptr_tables.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-ssccptr: $(SIM) bootrom-build build-rv64-ssccptr-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY):$(RAM_BACKEND)" = 1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-ssccptr --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-ssccptr -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-lrsc-dma-retry-tests test-rv64-lrsc-dma-retry
build-rv64-lrsc-dma-retry-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-lrsc-dma-retry
	set -e; for guest in 0 1; do for width in 0 1 2; do \
		elf=$(TEST_BUILD_DIR)/rv64-lrsc-dma-retry/guest-$$guest-width-$$width.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_GUEST=$$guest -DTEST_WIDTH=$$width -T tb/sw/directed/rv64_arch.ld \
			tb/sw/directed/rv64_lrsc_dma_retry.S -o "$$elf"; \
		set -- $$($(RISCV_PREFIX)nm -n "$$elf" | awk '$$3 ~ /^loop_(lr|end)$$/ {print $$1}'); \
		test "$$#" = 2 && test "$$((0x$$2 - 0x$$1))" = 64 || \
			{ echo "Expected sixteen linked instructions in $$elf"; exit 1; }; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done; done

test-rv64-lrsc-dma-retry: $(SIM) bootrom-build build-rv64-lrsc-dma-retry-tests
	test "$(EXPERIMENTAL_H_G_SV39X4):$(RAM_BACKEND)" = 1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-lrsc-dma-retry --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-lrsc-dma-retry -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# VS-stage paging fixtures with G-stage Bare.
.PHONY: build-rv64-h-vs-sv39-tests
build-rv64-h-vs-sv39-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-vs-sv39
	set -e; for name in context mprv fault fences; do \
		elf=$(TEST_BUILD_DIR)/rv64-h-vs-sv39/$$name.elf; \
		src=tb/sw/directed/rv64_h_vs_sv39_edges.S; \
		if test "$$name" = context; then src=tb/sw/directed/rv64_h_vs_sv39.S; fi; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name "$$src" -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

.PHONY: test-rv64-h-vs-sv39
test-rv64-h-vs-sv39: $(SIM) bootrom-build build-rv64-h-vs-sv39-tests
	test "$(EXPERIMENTAL_H_VS_SV39)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-vs-sv39 --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-vs-sv39 -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-h-g-sv39x4-tests
build-rv64-h-g-sv39x4-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-g-sv39x4
	set -e; for name in nested g_only load_fault store_fault fetch_fault implicit_fault vs_fault vstval pmp_fault mprv retry split_fetch cached_vs_remap cached_pmp lrsc_wlo lrsc_whi lrsc_d lrsc_posted lrsc_long $(if $(filter 1,$(EXPERIMENTAL_SVINVAL)),retry_hinval); do \
		elf=$(TEST_BUILD_DIR)/rv64-h-g-sv39x4/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_h_g_sv39x4.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

.PHONY: test-rv64-h-g-sv39x4
test-rv64-h-g-sv39x4: $(SIM) bootrom-build build-rv64-h-g-sv39x4-tests
	test "$(EXPERIMENTAL_H_G_SV39X4)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-g-sv39x4 --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-g-sv39x4 -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-svade-contract-tests test-rv64-svade-contract
build-rv64-svade-contract-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-svade-contract
	set -e; for stage in 0 1 2 3; do \
		for op in 0 1 2 3; do \
			if test $$stage = 3 && test $$op != 1; then continue; fi; \
			elf=$(TEST_BUILD_DIR)/rv64-svade-contract/stage-$$stage-op-$$op.elf; \
			$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
				-DTEST_STAGE=$$stage -DTEST_OP=$$op -T tb/sw/directed/rv64_arch.ld \
				tb/sw/directed/rv64_svade_contract.S -o "$$elf"; \
			$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
			$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
		done; \
	done

test-rv64-svade-contract: $(SIM) bootrom-build build-rv64-svade-contract-tests
	test "$(EXPERIMENTAL_H_G_SV39X4)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-svade-contract --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-svade-contract -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-h-vmem-tests
build-rv64-h-vmem-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-vmem
	set -e; for name in widths exec exec_sum vs_noexec g_noexec exec_pmp user guest mmode henvcfg $(if $(filter 1,$(EXPERIMENTAL_SSNPM)),ssnpm_vs ssnpm_vu ssnpm_hu ssnpm_hlvx); do \
		elf=$(TEST_BUILD_DIR)/rv64-h-vmem/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DEXPECT_STATEEN=$(EXPERIMENTAL_SHA_STATEEN) \
		-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_h_vmem.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

.PHONY: test-rv64-h-vmem
test-rv64-h-vmem: $(SIM) bootrom-build build-rv64-h-vmem-tests
	test "$(EXPERIMENTAL_H_VMEM)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-vmem --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-vmem -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-h-cbo
test-rv64-h-cbo: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_H_BARE):$(EXPERIMENTAL_ZICBOM):$(EXPERIMENTAL_ZICBOZ)" = 1:1:1
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-cbo
	$(RISCV_GCC) -march=rv64imach_zicsr_zifencei_zicbom_zicboz -mabi=lp64 -nostdlib -mno-relax \
		-DEXPECT_STATEEN=$(EXPERIMENTAL_SHA_STATEEN) -DCACHE_BLOCK_BYTES=$(CACHE_BLOCK_BYTES) \
		-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_h_cbo.S -o $(TEST_BUILD_DIR)/rv64-h-cbo/guest.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-h-cbo/guest.elf $(TEST_BUILD_DIR)/rv64-h-cbo/guest.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-h-cbo/guest.bin > $(TEST_BUILD_DIR)/rv64-h-cbo/guest.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-cbo --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-cbo -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-cbo-dma-tests test-rv64-cbo-dma
build-rv64-cbo-dma-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-cbo-dma
	set -e; for mode in 0 1 2; do \
		elf=$(TEST_BUILD_DIR)/rv64-cbo-dma/mode-$$mode.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zicbom_zicboz -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_MODE=$$mode -T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_cbo_dma_contract.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-cbo-dma: $(SIM) bootrom-build build-rv64-cbo-dma-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY):$(RAM_BACKEND)" = 1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-cbo-dma --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-cbo-dma -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-h-sstc-tests test-rv64-h-sstc
build-rv64-h-sstc-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-sstc
	set -e; for name in vstimer carry32 wrap64 vstimer-hs carry32-hs wrap64-hs; do \
		delta=0x100000; case $$name in carry32*) delta=0xffffffff;; wrap64*) delta=-1;; esac; \
		host=0; case $$name in *-hs) host=1;; esac; \
		elf=$(TEST_BUILD_DIR)/rv64-h-sstc/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DEXPECT_STATEEN=$(EXPERIMENTAL_SHA_STATEEN) -DTEST_TIME_DELTA=$$delta -DTEST_VSTI_TO_HS=$$host \
			-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_h_sstc.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
		-DEXPECT_STATEEN=$(EXPERIMENTAL_SHA_STATEEN) -T tb/sw/directed/rv64_arch.ld \
		tb/sw/directed/rv64_h_sstc_priority.S -o $(TEST_BUILD_DIR)/rv64-h-sstc/priority-hs.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-h-sstc/priority-hs.elf $(TEST_BUILD_DIR)/rv64-h-sstc/priority-hs.elf.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-h-sstc/priority-hs.elf.bin > $(TEST_BUILD_DIR)/rv64-h-sstc/priority-hs.elf.bin.hex

test-rv64-h-sstc: $(SIM) bootrom-build build-rv64-h-sstc-tests
	test "$(EXPERIMENTAL_H_BARE):$(EXPERIMENTAL_SSTC)" = 1:1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-sstc --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-sstc -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-sha-stateen-tests test-rv64-sha-stateen
build-rv64-sha-stateen-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-sha-stateen
	set -e; for name in gating banks; do \
		defs=; if test "$$name" = banks; then defs=-DTEST_OPEN_BANKS; fi; \
		elf=$(TEST_BUILD_DIR)/rv64-sha-stateen/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld $$defs tb/sw/directed/rv64_sha_stateen.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-sha-stateen: $(SIM) bootrom-build build-rv64-sha-stateen-tests
	test "$(EXPERIMENTAL_SHA_STATEEN)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-sha-stateen --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-sha-stateen -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-s64-csr-contract-tests test-rv64-s64-csr-contract
build-rv64-s64-csr-contract-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-s64-csr-contract
	set -e; for name in contract platform-msip; do \
		defs=; if test "$$name" = platform-msip; then defs=-DTEST_PLATFORM_MSIP; fi; \
		elf=$(TEST_BUILD_DIR)/rv64-s64-csr-contract/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld $$defs tb/sw/directed/rv64_s64_csr_contract.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-s64-csr-contract: $(SIM) bootrom-build build-rv64-s64-csr-contract-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-s64-csr-contract --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-s64-csr-contract -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Single-hart Linux in VS mode, with a separate G-stage monitor.
H_LINUX_DIR ?= build/h-linux
H_LINUX_CYCLES ?= 1800000000

$(H_LINUX_DIR)/monitor.elf: tb/sw/h-linux/monitor.S tb/sw/h-linux/monitor.ld
	mkdir -p "$(dir $@)"
	$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/h-linux/monitor.ld $< -o $@

$(H_LINUX_DIR)/monitor.bin: $(H_LINUX_DIR)/monitor.elf
	$(RISCV_OBJCOPY) -O binary $< $@

$(H_LINUX_DIR)/guest.dtb: tb/sw/h-linux/guest.dts
	mkdir -p "$(dir $@)"
	$(DTC) -I dts -O dtb -o $@ $<

.PHONY: test-rv64-h-linux
test-rv64-h-linux: $(SIM) bootrom-build $(H_LINUX_DIR)/monitor.bin $(H_LINUX_DIR)/guest.dtb
	test "$(EXPERIMENTAL_H_G_SV39X4)" = 1
	test -f "$(LINUX_IMAGE_BIN)" || { echo "Set LINUX_IMAGE_BIN to a Linux Image with BusyBox autotest"; exit 1; }
	$(PYTHON) tools/make_linux_ram_hex.py --payload "$(H_LINUX_DIR)/monitor.bin" \
		--dtb "$(H_LINUX_DIR)/guest.dtb" --dtb-offset 0x3f00000 --size 0x4000000 \
		--reserve 0x10000:0x1f0000:monitor-workspace \
		--blob "0x200000:$(LINUX_IMAGE_BIN)" -o "$(H_LINUX_DIR)/ram.hex"
	DBG_ADDR=$(DBG_ADDR) $(PYTHON) tools/run-h-linux-smoke.py --log "$(H_LINUX_DIR)/uart.log" -- \
		$(SIM) $(BOOTROM) "$(H_LINUX_DIR)/ram.hex" $(H_LINUX_CYCLES) $(SIM_EXTRA_ARGS)

PRIV_TVAL_TEST = rv64-priv-tval$(if $(filter 1,$(EXPERIMENTAL_H_G_SV39X4)),-h)
.PHONY: test-rv64-priv-tval
test-rv64-priv-tval: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/$(PRIV_TVAL_TEST)
	set -e; for mode in s u; do \
		elf=$(TEST_BUILD_DIR)/$(PRIV_TVAL_TEST)/stval-$$mode.elf; \
		$(RISCV_GCC) -march=rv64imac_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$mode tb/sw/directed/rv64_stval_instr.S -o "$$elf"; \
	done
ifeq ($(EXPERIMENTAL_H_G_SV39X4),1)
	set -e; for mode in vs vu; do \
		elf=$(TEST_BUILD_DIR)/$(PRIV_TVAL_TEST)/vstval-$$mode.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$mode tb/sw/directed/rv64_stval_instr.S -o "$$elf"; \
	done
	$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld -DTEST_guards -DVS_IRQ_CODE=1 -DEXPECT_GUARD_TVAL=1 \
		tb/sw/directed/rv64_h_bare_edges.S -o $(TEST_BUILD_DIR)/$(PRIV_TVAL_TEST)/hs-guest-instr.elf
endif
	set -e; for elf in $(TEST_BUILD_DIR)/$(PRIV_TVAL_TEST)/*.elf; do \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/$(PRIV_TVAL_TEST) --rom $(BOOTROM) \
		-o $(TEST_OUT)/$(PRIV_TVAL_TEST) -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-tval-memory-tests test-rv64-tval-memory
build-rv64-tval-memory-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-tval-memory
	set -e; for mode in 0 1 2 3 4 5; do \
		elf=$(TEST_BUILD_DIR)/rv64-tval-memory/mode-$$mode.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_MODE=$$mode -T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_tval_memory.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-tval-memory: $(SIM) bootrom-build build-rv64-tval-memory-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY):$(RAM_BACKEND)" = 1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-tval-memory --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-tval-memory -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-translation-modes-tests test-rv64-translation-modes
build-rv64-translation-modes-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-translation-modes
	set -e; for mode in 0 1 2 3; do \
		elf=$(TEST_BUILD_DIR)/rv64-translation-modes/mode-$$mode.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_MODE=$$mode -T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_translation_modes.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-translation-modes: $(SIM) bootrom-build build-rv64-translation-modes-tests
	test "$(EXPERIMENTAL_H_G_SV39X4)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-translation-modes --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-translation-modes -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rva23-discovery
test-rva23-discovery: $(SIM) $(DTB) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rva23-discovery
	$(PYTHON) tools/check-rva23-discovery.py $(OBJ_DIR)/sim.cfg $(DTB) \
		--expect $(EXPERIMENTAL_RVA23_DISCOVERY)
	$(RISCV_GCC) -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld -DEXPECT_DISCOVERY=$(EXPERIMENTAL_RVA23_DISCOVERY) \
		tb/sw/directed/rv64_discovery.S -o $(TEST_BUILD_DIR)/rva23-discovery/discovery.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rva23-discovery/discovery.elf $(TEST_BUILD_DIR)/rva23-discovery/discovery.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rva23-discovery/discovery.bin > $(TEST_BUILD_DIR)/rva23-discovery/discovery.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rva23-discovery --rom $(BOOTROM) \
		-o $(TEST_OUT)/rva23-discovery -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-vector-cfg
test-rv64-vector-cfg: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_VECTOR_CFG)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-vector-cfg
	$(RISCV_GCC) -march=rv64imac_zicsr_zve64x -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld -DEXPECT_VECTOR_INT=$(EXPERIMENTAL_VECTOR_INT) \
		-DEXPECT_MISA_V=$(EXPERIMENTAL_RVA23_DISCOVERY) tb/sw/directed/rv64_vector_cfg.S \
		-o $(TEST_BUILD_DIR)/rv64-vector-cfg/config.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-vector-cfg/config.elf $(TEST_BUILD_DIR)/rv64-vector-cfg/config.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-vector-cfg/config.bin > $(TEST_BUILD_DIR)/rv64-vector-cfg/config.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vector-cfg --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-cfg -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-vector-int
test-rv64-vector-int: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_VECTOR_INT)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-vector-int
	set -e; for name in integer layout resume traps interrupt zvbb gather pack fixed clip widen extend permute carry prefix whole_copy whole_end; do \
		elf=$(TEST_BUILD_DIR)/rv64-vector-int/$$name.elf; \
		$(RISCV_GCC) -march=rv64imac_zicsr_zve64x_zvbb -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_vector_int.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) tools/gen-vector-int-test.py $(TEST_BUILD_DIR)/rv64-vector-int/seeded.S
	$(RISCV_GCC) -march=rv64imac_zicsr_zve64x_zvbb -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld $(TEST_BUILD_DIR)/rv64-vector-int/seeded.S \
		-o $(TEST_BUILD_DIR)/rv64-vector-int/seeded.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-vector-int/seeded.elf $(TEST_BUILD_DIR)/rv64-vector-int/seeded.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-vector-int/seeded.bin > $(TEST_BUILD_DIR)/rv64-vector-int/seeded.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vector-int --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-int -t $(VECTOR_INT_TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-vector-ldst
test-rv64-vector-ldst: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_VECTOR_LDST)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-vector-ldst
	set -e; for name in geometry fault_load fault_store policy mask_source context mask_state whole_empty \
		whole_fault_load whole_fault_store stride strided_fault_load strided_fault_store mask_alu mask_alu_policy \
		indexed first_fault indexed_fault_load indexed_fault_store indexed_overlap_fault_load \
		segment segment_policy segment_fault_load segment_fault_store \
		segment_indexed_fault_load segment_indexed_fault_store vector_div vector_mul vector_reduce vector_wide; do \
		src=tb/sw/directed/rv64_vector_ldst.S; test_name=$$name; whole=0; strided=0; indexed=0; segment_indexed=0; \
		case $$name in \
			context|mask_state|whole_empty) src=tb/sw/directed/rv64_vector_state.S;; \
			mask_alu*) src=tb/sw/directed/rv64_vector_mask_alu.S;; \
			indexed|first_fault) src=tb/sw/directed/rv64_vector_extra_mem.S;; \
			segment_indexed_*) src=tb/sw/directed/rv64_vector_segment.S; test_name=segment_$${name#segment_indexed_}; segment_indexed=1;; \
			segment*) src=tb/sw/directed/rv64_vector_segment.S;; \
			vector_div) src=tb/sw/directed/rv64_vector_div.S;; \
			vector_mul|vector_reduce|vector_wide) src=tb/sw/directed/rv64_vector_mul_reduce.S;; \
			whole_*) test_name=$${name#whole_}; whole=1;; \
			strided_*) test_name=$${name#strided_}; strided=1;; \
			indexed_overlap_fault_load) test_name=fault_load; indexed=2;; \
			indexed_*) test_name=$${name#indexed_}; indexed=1;; \
		esac; \
		elf=$(TEST_BUILD_DIR)/rv64-vector-ldst/$$name.elf; \
		$(RISCV_GCC) -march=rv64imac_zicsr_zve64x -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$test_name -DEXPECT_SVPBMT=$(EXPERIMENTAL_SVPBMT) \
			-DEXPECT_VECTOR_MISALIGNED=$(EXPERIMENTAL_RVA23_DISCOVERY) \
			-DWHOLE_REGISTER=$$whole -DSTRIDED_ACCESS=$$strided -DINDEXED_ACCESS=$$indexed \
			-DINDEXED_SEGMENT=$$segment_indexed "$$src" -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vector-ldst --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-ldst -t $(VECTOR_INT_TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-vector-zicclsm-tests test-rv64-vector-zicclsm
build-rv64-vector-zicclsm-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-vector-zicclsm
	set -e; for mode in 0 1 2; do for sew in 16 32 64; do \
		elf=$(TEST_BUILD_DIR)/rv64-vector-zicclsm/mode-$$mode-e$$sew.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zve64x -mabi=lp64 -nostdlib -mno-relax \
			-DTEST_MODE=$$mode -DTEST_SEW=$$sew -T tb/sw/directed/rv64_arch.ld \
			tb/sw/directed/rv64_vector_zicclsm.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done; done

test-rv64-vector-zicclsm: $(SIM) bootrom-build build-rv64-vector-zicclsm-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY)" = 1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vector-zicclsm --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-zicclsm -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-vector-zicclsm-boundary
test-rv64-vector-zicclsm-boundary: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_RVA23_DISCOVERY)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary
	$(RISCV_GCC) -march=rv64imac_zicsr_zve64x -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_vector_zicclsm_boundary.S \
		-o $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary/boundary.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary/boundary.elf $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary/boundary.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary/boundary.bin > $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary/boundary.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vector-zicclsm-boundary --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-zicclsm-boundary -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-vector-fp
test-rv64-vector-fp: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_VECTOR_FP)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-vector-fp
	set -e; for name in arith flags convert iterative compare reduce integer_convert widen_arith estimate permute scalar_move policy; do \
		elf=$(TEST_BUILD_DIR)/rv64-vector-fp/$$name.elf; \
		$(RISCV_GCC) -march=rv64gcv_zvfhmin -mabi=lp64d -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_vector_fp.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-vector-fp --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-fp -t $(VECTOR_INT_TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

RV64_VECTOR_C_DIR = $(TEST_BUILD_DIR)/rv64-vector-c
RV64_VECTOR_C_ELF = $(RV64_VECTOR_C_DIR)/smoke.elf
RV64_VECTOR_C_OBJ = $(RV64_VECTOR_C_DIR)/workload.o
RV64_VECTOR_C_ARCH = -march=rv64gcv -mabi=lp64d -mno-relax -msmall-data-limit=0

# Build with a vectorizing RISC-V compiler, e.g. GCC 16 in the ACT4 image.
# Both the bare-metal test and the Linux test use this guarded workload.
$(RV64_VECTOR_C_OBJ): tb/sw/directed/rv64_vector_c.c Makefile
	mkdir -p $(dir $@)
	$(RISCV_GCC) $(RV64_VECTOR_C_ARCH) -O3 -mrvv-vector-bits=scalable \
		-ffp-contract=fast -ffreestanding -fno-builtin -fno-tree-loop-distribute-patterns \
		-fno-stack-protector -mcmodel=medany -c $< -o $@.tmp
	$(RISCV_PREFIX)objdump -d $@.tmp > $@.dis
	set -e; for pair in 'add_wide:^vwaddu[.]vv$$' 'split_pairs:^vlseg2e32[.]v$$' \
		'accumulate_wide:^(vfwcvt[.]f[.]f[.]v|vfwmacc[.]vv)$$'; do \
		func=$${pair%%:*}; pattern=$${pair#*:}; \
		$(RISCV_PREFIX)objdump -d --disassemble="$$func" $@.tmp | \
			awk -v pattern="$$pattern" '$$3 ~ pattern { found = 1 } END { exit !found }' || \
			{ echo "Expected vector instruction missing in $$func, see $@.dis" >&2; exit 1; }; \
	done
	mv $@.tmp $@

$(RV64_VECTOR_C_ELF): tb/sw/directed/rv64_vector_c_entry.S tb/sw/directed/rv64_arch.ld $(RV64_VECTOR_C_OBJ)
	$(RISCV_GCC) $(RV64_VECTOR_C_ARCH) -nostdlib -mcmodel=medany \
		-T tb/sw/directed/rv64_arch.ld $< $(RV64_VECTOR_C_OBJ) -o $@

.PHONY: build-rv64-vector-c-object build-rv64-vector-c test-rv64-vector-c
build-rv64-vector-c-object: $(RV64_VECTOR_C_OBJ)
build-rv64-vector-c: $(RV64_VECTOR_C_ELF)

test-rv64-vector-c: $(SIM) bootrom-build $(RV64_VECTOR_C_ELF)
	test "$(EXPERIMENTAL_VECTOR_FP)" = 1
	$(RISCV_OBJCOPY) -O binary $(RV64_VECTOR_C_ELF) $(RV64_VECTOR_C_ELF).bin
	$(PYTHON) tools/bin2hex.py 8 $(RV64_VECTOR_C_ELF).bin > $(RV64_VECTOR_C_ELF).bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(dir $(RV64_VECTOR_C_ELF)) --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-vector-c -t $(VECTOR_INT_TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-zvkt-slice-timing
test-zvkt-slice-timing: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_VECTOR_INT)" = 1
	$(PYTHON) tools/test-zkt-timing.py $(SIM) $(BOOTROM) $(TEST_OUT)/zvkt-slice-timing \
		--prefix $(RISCV_PREFIX) --vector-int $(TEST_ARGS)

.PHONY: test-zkt-timing
test-zkt-timing: $(SIM) bootrom-build
	$(PYTHON) tools/test-zkt-timing.py $(SIM) $(BOOTROM) $(TEST_OUT)/zkt-timing \
		--prefix $(RISCV_PREFIX) $(if $(filter 1,$(EXPERIMENTAL_BITMANIP)),--bitmanip) $(TEST_ARGS)

.PHONY: build-rv64-h-hpm-tests
build-rv64-h-hpm-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-hpm
	set -e; for name in filters cycles visibility irq_priority; do \
		elf=$(TEST_BUILD_DIR)/rv64-h-hpm/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_h_hpm.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

.PHONY: test-rv64-h-hpm
test-rv64-h-hpm: $(SIM) bootrom-build build-rv64-h-hpm-tests
	test "$(EXPERIMENTAL_H_BARE):$(EXPERIMENTAL_SSCOFPMF)" = 1:1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-hpm --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-hpm -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-hpm
test-rv64-hpm: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_SSCOFPMF)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-hpm
	set -e; for name in count overflow privilege; do \
		elf=$(TEST_BUILD_DIR)/rv64-hpm/$$name.elf; \
		$(RISCV_GCC) -march=rv64imac_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_hpm.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-hpm --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-hpm -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-h-counter-access
test-rv64-h-counter-access: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_H_G_SV39X4)" = 1 && test "$(EXPERIMENTAL_SSCOFPMF)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-counter-access
	set -e; for mode in s u vs vu; do \
		elf=$(TEST_BUILD_DIR)/rv64-h-counter-access/$$mode.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$mode tb/sw/directed/rv64_h_counter_access.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-counter-access --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-counter-access -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-zicclsm
test-rv64-zicclsm: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_ZICCLSM)" = 1
	mkdir -p $(TEST_BUILD_DIR)/rv64-zicclsm
	$(RISCV_GCC) -march=$(if $(filter 1,$(EXPERIMENTAL_RV64GC)),rv64imafdc_zicsr,rv64imac_zicsr) -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld -DEXPECT_SVPBMT=$(EXPERIMENTAL_SVPBMT) -DEXPECT_RV64GC=$(EXPERIMENTAL_RV64GC) \
		tb/sw/directed/rv64_zicclsm.S -o $(TEST_BUILD_DIR)/rv64-zicclsm/cross-page.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-zicclsm/cross-page.elf $(TEST_BUILD_DIR)/rv64-zicclsm/cross-page.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-zicclsm/cross-page.bin > $(TEST_BUILD_DIR)/rv64-zicclsm/cross-page.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-zicclsm --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-zicclsm -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-pma-windows
test-rv64-pma-windows: $(SIM) bootrom-build
	test "$(EXPERIMENTAL_RVA23_DISCOVERY):$(RAM_BACKEND)" = 1:sim
	grep -Eq '(^| )RAM_BACKEND=sim( |$$)' $(dir $(SIM))sim.cfg
	grep -Eq '(^| )-DSVCPU_EXPERIMENTAL_RVA23_DISCOVERY=1( |$$)' $(dir $(SIM))sim.cfg
	grep -Eq '(^| )-DSVCPU_CACHE_BLOCK_BYTES=64( |$$)' $(dir $(SIM))sim.cfg
	mkdir -p $(TEST_BUILD_DIR)/rv64-pma-windows
	set -e; for addr in 80040000 83ffff00 84000000 87ffff00 distinct; do \
		elf=$(TEST_BUILD_DIR)/rv64-pma-windows/ram-$$addr.elf; \
		if test "$$addr" = distinct; then \
			src=tb/sw/directed/rv64_pma_distinct.S; defs=; \
		else src=tb/sw/directed/rv64_pma_window.S; defs=-DPMA_TEST_BASE=0x$$addr; fi; \
		$(RISCV_GCC) -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld $$defs "$$src" -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-pma-windows --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-pma-windows -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Sample every scratch page in the fixed 128 MiB discovery RAM, including
# each adjacent cross-page access. The first four pages hold test state.
PMA_APERTURE_TIMEOUT ?= 1200
PMA_APERTURE_CHUNKS ?= $(if $(filter 1,$(RAM_LATENCY_SHIM)),16,1)
PMA_APERTURE_JOBS ?= 1
PMA_APERTURE_GUEST ?= 0
PMA_APERTURE_NAME = rv64-pma-aperture-$(if $(filter 1,$(PMA_APERTURE_GUEST)),guest-,)$(PMA_APERTURE_CHUNKS)
.PHONY: build-rv64-pma-aperture-tests test-rv64-pma-aperture
build-rv64-pma-aperture-tests:
	mkdir -p $(TEST_BUILD_DIR)/$(PMA_APERTURE_NAME)
	set -e; case "$(PMA_APERTURE_CHUNKS)" in 1|2|4|8|16|32|64) ;; *) exit 2;; esac; \
	chunk=$$((0x8000000 / $(PMA_APERTURE_CHUNKS))); \
	case "$(PMA_APERTURE_GUEST)" in 0) modes="0 1"; reserved=0x4000;; 1) modes=1; reserved=0x9000;; *) exit 2;; esac; \
	for mode in $$modes; do \
		i=0; while test "$$i" -lt "$(PMA_APERTURE_CHUNKS)"; do \
			first=$$((0x80000000 + i * chunk)); \
			end=$$((first + chunk)); \
			if test "$$i" = 0; then first=$$((first + reserved)); fi; \
			elf=$(TEST_BUILD_DIR)/$(PMA_APERTURE_NAME)/mode-$$mode-chunk-$$i.elf; \
			$(RISCV_GCC) -march=$(if $(filter 1,$(PMA_APERTURE_GUEST)),rv64imah,rv64ima)_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
				-T tb/sw/directed/rv64_arch.ld -DPMA_SV39=$$mode -DPMA_GUEST=$(PMA_APERTURE_GUEST) -DPMA_TEST_FIRST=$$first -DPMA_TEST_END=$$end \
				tb/sw/directed/rv64_pma_aperture.S -o "$$elf"; \
			$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
			$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
			i=$$((i + 1)); \
		done; \
	done

test-rv64-pma-aperture: $(SIM) bootrom-build build-rv64-pma-aperture-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY):$(RAM_BACKEND)" = 1:sim
	grep -Eq '(^| )-DSVCPU_RAM_SIZE_BYTES=134217728( |$$)' $(dir $(SIM))sim.cfg
	$(PYTHON) -u $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/$(PMA_APERTURE_NAME) --rom $(BOOTROM) \
		-o $(TEST_OUT)/$(PMA_APERTURE_NAME) -t $(PMA_APERTURE_TIMEOUT) --jobs $(PMA_APERTURE_JOBS) \
		--require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-guest-pma-tests test-rv64-guest-pma
build-rv64-guest-pma-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-guest-pma
	set -e; for addr in 80040000 83ffff00 84000000 87ffff00; do \
		elf=$(TEST_BUILD_DIR)/rv64-guest-pma/ram-$$addr.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-DPMA_GUEST=1 -DPMA_TEST_BASE=0x$$addr -T tb/sw/directed/rv64_arch.ld \
			tb/sw/directed/rv64_pma_window.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

test-rv64-guest-pma: $(SIM) bootrom-build build-rv64-guest-pma-tests
	test "$(EXPERIMENTAL_RVA23_DISCOVERY):$(RAM_BACKEND)" = 1:sim
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-guest-pma --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-guest-pma -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: build-rv64-h-svpbmt-tests
build-rv64-h-svpbmt-tests:
	mkdir -p $(TEST_BUILD_DIR)/rv64-h-svpbmt
	set -e; for name in inherit override vs_only g_only retag vs_retag g_disabled implicit_disabled vs_disabled vs_reserved menvcfg_sync henvcfg_sync; do \
		elf=$(TEST_BUILD_DIR)/rv64-h-svpbmt/$$name.elf; \
		$(RISCV_GCC) -march=rv64imach_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name -DEXPECT_STATEEN=$(EXPERIMENTAL_SHA_STATEEN) \
			tb/sw/directed/rv64_h_svpbmt.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done

.PHONY: test-rv64-h-svpbmt
test-rv64-h-svpbmt: $(SIM) bootrom-build build-rv64-h-svpbmt-tests
	test "$(EXPERIMENTAL_H_G_SV39X4):$(EXPERIMENTAL_SVPBMT)" = 1:1
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-h-svpbmt --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-h-svpbmt -t $(TEST_TIMEOUT) --require-pass-marker --sim-arg +TRACE_SVPBMT $(TEST_ARGS)
	$(PYTHON) tools/check-guest-svpbmt.py --nm $(RISCV_PREFIX)nm --guest-tlb $(EXPERIMENTAL_H_G_TLB) \
		$(TEST_BUILD_DIR)/rv64-h-svpbmt $(TEST_OUT)/rv64-h-svpbmt

.PHONY: test-rv64-svpbmt
test-rv64-svpbmt: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/svpbmt
	$(RISCV_GCC) -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -mno-relax \
		-T tb/sw/directed/rv64_arch.ld tb/sw/directed/rv64_svpbmt.S -o $(TEST_BUILD_DIR)/svpbmt/svpbmt.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/svpbmt/svpbmt.elf $(TEST_BUILD_DIR)/svpbmt/svpbmt.elf.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/svpbmt/svpbmt.elf.bin > $(TEST_BUILD_DIR)/svpbmt/svpbmt.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/svpbmt --rom $(BOOTROM) \
		-o $(TEST_OUT)/svpbmt -t $(TEST_TIMEOUT) --require-pass-marker --sim-arg +TRACE_SVPBMT $(TEST_ARGS)
	$(PYTHON) tools/check-svpbmt-fetch.py --nm $(RISCV_PREFIX)nm $(TEST_BUILD_DIR)/svpbmt/svpbmt.elf $(TEST_OUT)/svpbmt

.PHONY: test-rv64-bitmanip
test-rv64-bitmanip: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rv64-bitmanip
	$(RISCV_GCC) -march=rv64imac_zicsr_zba_zbb_zbs_zcb -mabi=lp64 -nostdlib -mno-relax \
		-DEXPECT_BITMANIP=$(EXPERIMENTAL_BITMANIP) -T tb/sw/directed/rv64_arch.ld \
		tb/sw/directed/rv64_bitmanip.S -o $(TEST_BUILD_DIR)/rv64-bitmanip/bitmanip.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-bitmanip/bitmanip.elf $(TEST_BUILD_DIR)/rv64-bitmanip/bitmanip.elf.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-bitmanip/bitmanip.elf.bin > $(TEST_BUILD_DIR)/rv64-bitmanip/bitmanip.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-bitmanip --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-bitmanip -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-zfhmin
test-rv64-zfhmin: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rv64-zfhmin
	$(RISCV_GCC) -march=rv64imafdc_zicsr_zfhmin -mabi=lp64d -nostdlib -mno-relax \
		-DEXPECT_ZFHMIN=$(EXPERIMENTAL_ZFHMIN) -T tb/sw/directed/rv64_arch.ld \
		tb/sw/directed/rv64_zfhmin.S -o $(TEST_BUILD_DIR)/rv64-zfhmin/zfhmin.elf
	$(RISCV_OBJCOPY) -O binary $(TEST_BUILD_DIR)/rv64-zfhmin/zfhmin.elf $(TEST_BUILD_DIR)/rv64-zfhmin/zfhmin.elf.bin
	$(PYTHON) tools/bin2hex.py 8 $(TEST_BUILD_DIR)/rv64-zfhmin/zfhmin.elf.bin > $(TEST_BUILD_DIR)/rv64-zfhmin/zfhmin.elf.bin.hex
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-zfhmin --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-zfhmin -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

.PHONY: test-rv64-scalar-extensions
test-rv64-scalar-extensions: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rv64-scalar-extensions
	set -e; for name in zfa mop hints; do \
		elf=$(TEST_BUILD_DIR)/rv64-scalar-extensions/$$name.elf; \
		$(RISCV_GCC) -march=rv64imafdc_zicsr_zfa_zihintpause_zihintntl_zicbop -mabi=lp64d -nostdlib -mno-relax \
			-DEXPECT_ZFA=$(EXPERIMENTAL_ZFA) -DEXPECT_MOP=$(EXPERIMENTAL_MOP) \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_scalar_extensions.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-scalar-extensions --rom $(BOOTROM) \
		-o $(TEST_OUT)/rv64-scalar-extensions -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

# Test the opt-in FP slice and the default build's refusal to execute it.
ifeq ($(EXPERIMENTAL_FP_STATE),1)
ifeq ($(EXPERIMENTAL_FP_ARITH),1)
RV64_FP_STATE_CASES = fp_csrs fp_moves fp_memory fp_load_fault fp_supervisor fp_compressed \
	fp_arith_control fp_fused fp_nonround fp_divsqrt fp_convert
else
RV64_FP_STATE_CASES = fp_csrs fp_moves fp_memory fp_load_fault fp_supervisor fp_compressed fp_scope
endif
else
RV64_FP_STATE_CASES = fp_disabled
endif

.PHONY: test-rv64-fp-state
test-rv64-fp-state: $(SIM) bootrom-build
	mkdir -p $(TEST_BUILD_DIR)/rv64-fp-state
	set -e; for name in $(RV64_FP_STATE_CASES); do \
		elf=$(TEST_BUILD_DIR)/rv64-fp-state/$$name.elf; \
		$(RISCV_GCC) -march=rv64imafdc_zicsr -mabi=lp64 -nostdlib -mno-relax \
			-DEXPECT_FP_ADVERTISED=$(EXPERIMENTAL_RV64GC) \
			-T tb/sw/directed/rv64_arch.ld -DTEST_$$name tb/sw/directed/rv64_fp_state.S -o "$$elf"; \
		$(RISCV_OBJCOPY) -O binary "$$elf" "$$elf.bin"; \
		$(PYTHON) tools/bin2hex.py 8 "$$elf.bin" > "$$elf.bin.hex"; \
	done
	$(PYTHON) $(TEST_RUNNER) $(SIM) $(TEST_BUILD_DIR)/rv64-fp-state $(RV64_FP_STATE_CASES) \
		--rom $(BOOTROM) -o $(TEST_OUT)/rv64-fp-state -t $(TEST_TIMEOUT) --require-pass-marker $(TEST_ARGS)

test-rv64ui: SUITE=rv64ui-p
test-rv64ui: test-suite

test-rv64um: SUITE=rv64um-p
test-rv64um: test-suite

test-rv64ua: SUITE=rv64ua-p
test-rv64ua: test-suite

test-rv64uc: SUITE=rv64uc-p
test-rv64uc: test-suite

test-rv64mi: SUITE=rv64mi-p
test-rv64mi: test-suite

test-rv64si: SUITE=rv64si-p
test-rv64si: test-suite

test-smoke: TEST=rv32ui-p-simple
test-smoke: test-one

$(C_TEST_BUILD_DIR)/%.elf: $(C_TEST_SRC_DIR)/%.c $(C_TEST_ENTRY) $(C_TEST_LD)
	mkdir -p $(C_TEST_BUILD_DIR)
	$(RISCV_GCC) $(RISCV_CFLAGS) $(C_TEST_HARNESS_DEFS) -T $(C_TEST_LD) $(C_TEST_ENTRY) $< -o $@

$(C_TEST_BUILD_DIR)/%.bin: $(C_TEST_BUILD_DIR)/%.elf
	$(RISCV_OBJCOPY) -O binary $< $@

$(C_TEST_BUILD_DIR)/%.bin.hex: $(C_TEST_BUILD_DIR)/%.bin
	$(PYTHON) tools/bin2hex.py 8 $< > $@

bootrom-build:
	mkdir -p $(TEST_BUILD_DIR)
	$(RISCV_GCC) $(RISCV_CFLAGS) $(C_TEST_HARNESS_DEFS) -c $(BOOTROM_SRC) -o $(BOOTROM_OBJ)
	$(RISCV_OBJCOPY) -O binary $(BOOTROM_OBJ) $(BOOTROM_BIN)
	$(PYTHON) tools/bin2hex.py 8 $(BOOTROM_BIN) > $(BOOTROM)

c-test-build:
	mkdir -p $(C_TEST_BUILD_DIR)
	$(RISCV_GCC) $(RISCV_CFLAGS) $(C_TEST_HARNESS_DEFS) -T $(C_TEST_LD) $(C_TEST_ENTRY) $(C_TEST_SRC_DIR)/$(C_TEST).c -o $(C_TEST_ELF)
	$(RISCV_OBJCOPY) -O binary $(C_TEST_ELF) $(C_TEST_BIN)
	$(PYTHON) tools/bin2hex.py 8 $(C_TEST_BIN) > $(C_TEST_HEX)

c-test: $(SIM) bootrom-build c-test-build
	DBG_ADDR=$(DBG_ADDR) $(SIM) $(BOOTROM) $(C_TEST_HEX) $(CYCLES)

dtb: $(DTB)

# ---- platform profile consistency: fail instead of building inconsistent images ----
.PHONY: check-platform-profile FORCE
check-platform-profile:
	@test $$(( $(LINUX_DTB_ADDR) )) -eq $$(( $(LINUX_BOOTROM_ADDR) + $(LINUX_DTB_OFFSET) )) || \
	  { echo "LINUX_DTB_ADDR $(LINUX_DTB_ADDR) != LINUX_BOOTROM_ADDR + LINUX_DTB_OFFSET"; exit 1; }
	@test $$(( $(LINUX_DTB_OFFSET) + 0x10000 )) -le $$(( $(LINUX_RAM_SIZE) )) || \
	  { echo "DTB source offset $(LINUX_DTB_OFFSET) leaves no room in LINUX_RAM_SIZE $(LINUX_RAM_SIZE)"; exit 1; }
	@if test "$(PLATFORM_PROFILE)" = de0cv64; then \
	  test $$(( $(LINUX_RAM_SIZE) )) -eq $$(( 0x4000000 )) || { echo "de0cv64 requires LINUX_RAM_SIZE 0x4000000"; exit 1; }; \
	fi

# The profile record is rewritten only when its content changes. It covers every
# value that affects the bootrom, bootargs check, DTB and RAM images.
PLATFORM_CFG_TEXT = PLATFORM_PROFILE=$(PLATFORM_PROFILE) DTS=$(DTS) DTC=$(DTC) \
	LINUX_BOOTROM_ADDR=$(LINUX_BOOTROM_ADDR) LINUX_DTB_ADDR=$(LINUX_DTB_ADDR) \
	LINUX_DTB_OFFSET=$(LINUX_DTB_OFFSET) LINUX_RAM_SIZE=$(LINUX_RAM_SIZE) \
	LINUX_FDT_RELOC_OFFSET=$(LINUX_FDT_RELOC_OFFSET) LINUX_FDT_RELOC_RESERVE=$(LINUX_FDT_RELOC_RESERVE) \
	LINUX_IMAGE_OFFSET=$(LINUX_IMAGE_OFFSET) RISCV_GCC=$(RISCV_GCC) RISCV_CFLAGS=$(RISCV_CFLAGS)

# Simulator build record: every value that changes the generated model. A sim
# directory built for one configuration is never reused for another: the guard
# fails with both records instead of silently reusing (or rebuilding over) it.
# Existing binaries without records must be rebuilt explicitly in a separate
# directory; their configuration cannot be inferred from the requested flags.
SIM_CFG_TEXT = PLATFORM_PROFILE=$(PLATFORM_PROFILE) RAM_BACKEND=$(RAM_BACKEND) \
	FILELIST=$(FILELIST) DEFINES=$(VERILATOR_DEFINES) FLAGS=$(VERILATOR_FLAGS)
define sim_cfg_guard
	@mkdir -p $(1)
	@if test -f $(1)/sim.cfg; then \
	  echo '$(SIM_CFG_TEXT) VARIANT=$(2)' | cmp -s - $(1)/sim.cfg || \
	  { echo "$(1) was built for: $$(cat $(1)/sim.cfg)"; echo "requested: $(SIM_CFG_TEXT) VARIANT=$(2)"; \
	    echo "use a different OBJ_DIR (profiles default to isolated directories)"; exit 1; }; \
	else \
	  if test -e $(1)/sim; then \
	    echo "$(1)/sim has no verified build record; use a new directory and build explicitly"; exit 1; \
	  fi; \
	fi
endef
# Explicit build targets (re)generate the model and then rewrite the record.
define sim_cfg_record
	@echo '$(SIM_CFG_TEXT) VARIANT=$(2)' > $(1)/sim.cfg
endef
.PHONY: check-sim-cfg check-input-sim-cfg check-trace-sim-cfg check-lockstep-sim-cfg
check-sim-cfg:
	$(call sim_cfg_guard,$(OBJ_DIR),plain)
check-input-sim-cfg:
	$(call sim_cfg_guard,$(INPUT_OBJ_DIR),input)
check-trace-sim-cfg:
	$(call sim_cfg_guard,$(TRACE_OBJ_DIR),trace)
check-lockstep-sim-cfg:
	$(call sim_cfg_guard,$(LOCKSTEP_OBJ_DIR),lockstep)
$(PLATFORM_CFG): FORCE
	@mkdir -p $(dir $@)
	@echo '$(PLATFORM_CFG_TEXT)' | cmp -s - $@ || echo '$(PLATFORM_CFG_TEXT)' > $@

# The discovery DT includes the existing vector/FP fixture definitions.
ifneq ($(filter platform/riscv_cpu_rva23_candidate.dts,$(DTS)),)
$(DTB): $(DTS) platform/riscv_cpu_rv64gcv.dts platform/riscv_cpu_rv64gc.dts
endif
$(DTB): $(DTS) $(PLATFORM_CFG) | check-platform-profile
	mkdir -p $(dir $@)
	$(DTC) -I dts -O dtb -o $@ $<

linux-bootrom-build: $(LINUX_BOOTROM_HEX)

$(LINUX_BOOTROM_HEX): $(LINUX_BOOTROM_SRC) tools/bin2hex.py $(PLATFORM_CFG) | check-platform-profile
	mkdir -p $(dir $@)
	$(RISCV_GCC) $(RISCV_CFLAGS) -DLINUX_DTB_ADDR=$(LINUX_DTB_ADDR) -c $< -o $(LINUX_BOOTROM_OBJ)
	$(RISCV_OBJCOPY) -O binary $(LINUX_BOOTROM_OBJ) $(LINUX_BOOTROM_BIN)
	$(PYTHON) tools/bin2hex.py 8 $(LINUX_BOOTROM_BIN) > $@

$(BOOTARGS_CHECK_BIN): $(BOOTARGS_CHECK_SRC) $(C_TEST_LD) $(PLATFORM_CFG) | check-platform-profile
	mkdir -p $(dir $@)
	$(RISCV_GCC) $(RISCV_CFLAGS) -DLINUX_DTB_ADDR=$(LINUX_DTB_ADDR) -T $(C_TEST_LD) $< -o $(BOOTARGS_CHECK_ELF)
	$(RISCV_OBJCOPY) -O binary $(BOOTARGS_CHECK_ELF) $@

linux-ram-image: $(BOOTARGS_CHECK_RAM_HEX)

$(BOOTARGS_CHECK_RAM_HEX): $(BOOTARGS_CHECK_BIN) $(DTB) $(PLATFORM_CFG)
	$(PYTHON) tools/make_linux_ram_hex.py --payload $(BOOTARGS_CHECK_BIN) --dtb $(DTB) --dtb-offset $(LINUX_DTB_OFFSET) --size $(LINUX_RAM_SIZE) --reserve $(LINUX_FDT_RELOC_OFFSET):$(LINUX_FDT_RELOC_RESERVE):opensbi-fdt-copy -o $@

test-linux-bootargs: CYCLES=20000
test-linux-bootargs: $(SIM) linux-bootrom-build linux-ram-image
	DBG_ADDR=$(DBG_ADDR) $(SIM) $(LINUX_BOOTROM_HEX) $(BOOTARGS_CHECK_RAM_HEX) $(CYCLES)

opensbi-payload-build: $(OPENSBI_PAYLOAD_BIN)

$(OPENSBI_PAYLOAD_BIN): $(OPENSBI_PAYLOAD_SRCS) $(OPENSBI_PAYLOAD_LD)
	mkdir -p $(dir $@)
	$(RISCV_GCC) -march=rv64ima_zicsr -mabi=lp64 -mcmodel=medany -nostdlib -nostartfiles -ffreestanding -fno-builtin -T $(OPENSBI_PAYLOAD_LD) $(OPENSBI_PAYLOAD_SRCS) -o $(OPENSBI_PAYLOAD_ELF)
	$(RISCV_OBJCOPY) -O binary $(OPENSBI_PAYLOAD_ELF) $@

test-opensbi-payload: LINUX_IMAGE_BIN=$(OPENSBI_PAYLOAD_BIN)
test-opensbi-payload: opensbi-payload-build run-opensbi

opensbi-ram-image: $(DTB) $(PLATFORM_CFG) | check-platform-profile
	test -n "$(OPENSBI_BIN)" || (echo "Set OPENSBI_BIN=/path/to/fw_jump.bin"; exit 1)
	if test -n "$(LINUX_IMAGE_BIN)"; then \
		$(PYTHON) tools/make_linux_ram_hex.py --payload $(OPENSBI_BIN) --dtb $(DTB) --dtb-offset $(LINUX_DTB_OFFSET) --size $(LINUX_RAM_SIZE) --reserve $(LINUX_FDT_RELOC_OFFSET):$(LINUX_FDT_RELOC_RESERVE):opensbi-fdt-copy --blob $(LINUX_IMAGE_OFFSET):$(LINUX_IMAGE_BIN) -o $(OPENSBI_RAM_HEX); \
	else \
		$(PYTHON) tools/make_linux_ram_hex.py --payload $(OPENSBI_BIN) --dtb $(DTB) --dtb-offset $(LINUX_DTB_OFFSET) --size $(LINUX_RAM_SIZE) --reserve $(LINUX_FDT_RELOC_OFFSET):$(LINUX_FDT_RELOC_RESERVE):opensbi-fdt-copy -o $(OPENSBI_RAM_HEX); \
	fi

run-opensbi: $(SIM) linux-bootrom-build opensbi-ram-image
	DBG_ADDR=$(DBG_ADDR) $(SIM) $(LINUX_BOOTROM_HEX) $(OPENSBI_RAM_HEX) $(OPENSBI_CYCLES) $(SIM_EXTRA_ARGS)

run-opensbi-input: $(INPUT_SIM) linux-bootrom-build opensbi-ram-image
	DBG_ADDR=$(DBG_ADDR) $(INPUT_SIM) $(LINUX_BOOTROM_HEX) $(OPENSBI_RAM_HEX) $(OPENSBI_CYCLES) $(SIM_EXTRA_ARGS)

run-opensbi-lockstep: $(LOCKSTEP_SIM) linux-bootrom-build opensbi-ram-image
	test -f "$(OPENSBI_ELF)" || (echo "Missing OPENSBI_ELF=$(OPENSBI_ELF)"; exit 1)
	test -f "$(DTB)" || (echo "Missing DTB=$(DTB)"; exit 1)
	if test -n "$(LINUX_IMAGE_BIN)"; then \
		WHISPER_OPENSBI_ELF="$(abspath $(OPENSBI_ELF))" \
		WHISPER_DTB="$(abspath $(DTB))" \
		WHISPER_LINUX="$(abspath $(LINUX_IMAGE_BIN))" \
		DBG_ADDR="$(DBG_ADDR)" \
		$(LOCKSTEP_SIM) "$(LINUX_BOOTROM_HEX)" "$(OPENSBI_RAM_HEX)" "$(OPENSBI_CYCLES)" $(SIM_EXTRA_ARGS); \
	else \
		WHISPER_OPENSBI_ELF="$(abspath $(OPENSBI_ELF))" \
		WHISPER_DTB="$(abspath $(DTB))" \
		DBG_ADDR="$(DBG_ADDR)" \
		$(LOCKSTEP_SIM) "$(LINUX_BOOTROM_HEX)" "$(OPENSBI_RAM_HEX)" "$(OPENSBI_CYCLES)" $(SIM_EXTRA_ARGS); \
	fi

test-output: C_TEST=debug_output
test-output: CYCLES=10000
test-output: c-test

test-input: C_TEST=debug_input
test-input: CYCLES=10000
test-input: $(INPUT_SIM) bootrom-build c-test-build
	printf '%s' '$(INPUT_TEXT)' | DBG_ADDR=$(DBG_ADDR) $(INPUT_SIM) $(BOOTROM) $(C_TEST_HEX) $(CYCLES)

test-input-interactive: C_TEST=debug_input
test-input-interactive: CYCLES=0
test-input-interactive: $(INPUT_SIM) bootrom-build c-test-build
	DBG_ADDR=$(DBG_ADDR) $(INPUT_SIM) $(BOOTROM) $(C_TEST_HEX) $(CYCLES) < /dev/tty

test-dma: C_TEST=debug_dma
test-dma: CYCLES=200000
test-dma: c-test

test-uart: C_TEST=uart_output
test-uart: CYCLES=20000
test-uart: c-test

test-uart-input: C_TEST=uart_input
test-uart-input: CYCLES=30000
test-uart-input: $(INPUT_SIM) bootrom-build c-test-build
	printf '%s' '$(INPUT_TEXT)' | DBG_ADDR=$(DBG_ADDR) $(INPUT_SIM) $(BOOTROM) $(C_TEST_HEX) $(CYCLES)

test-uart-regs: C_TEST=uart_regs
test-uart-regs: CYCLES=30000
test-uart-regs: c-test

test-uart-tx-irq: C_TEST=uart_tx_irq
test-uart-tx-irq: CYCLES=300000
test-uart-tx-irq: c-test

test-uart-tx-seip: C_TEST=uart_tx_seip
test-uart-tx-seip: CYCLES=300000
test-uart-tx-seip: c-test

test-uart-rx-seip: C_TEST=uart_rx_seip
test-uart-rx-seip: CYCLES=300000
test-uart-rx-seip: $(INPUT_SIM) bootrom-build c-test-build
	printf '%s' '$(INPUT_TEXT)' | DBG_ADDR=$(DBG_ADDR) $(INPUT_SIM) $(BOOTROM) $(C_TEST_HEX) $(CYCLES)

test-mswi: C_TEST=mswi
test-mswi: CYCLES=20000
test-mswi: c-test

test-mtime: C_TEST=mtime
test-mtime: CYCLES=1200000
test-mtime: c-test

os2-min-build:
	mkdir -p $(OS2_MIN_BUILD_DIR)
	$(RISCV_GCC) $(OS2_MIN_CFLAGS) $(OS2_MIN_DEFS) -T $(OS2_MIN_DIR)/kernel.ld $(OS2_MIN_SRCS) -o $(OS2_MIN_ELF)
	$(RISCV_OBJCOPY) -O binary $(OS2_MIN_ELF) $(OS2_MIN_BIN)
	$(PYTHON) tools/bin2hex.py 8 $(OS2_MIN_BIN) > $(OS2_MIN_HEX)

test-os2-min: CYCLES=500000
test-os2-min: OS2_MIN_DEFS=-DOS2_MIN_NO_INPUT
test-os2-min: $(SIM) bootrom-build os2-min-build
	DBG_ADDR=$(DBG_ADDR) $(SIM) $(BOOTROM) $(OS2_MIN_HEX) $(CYCLES)

test-os2-min-input: CYCLES=70000
test-os2-min-input: OS2_MIN_DEFS=-DOS2_MIN_INPUT
test-os2-min-input: OS2_MIN_NAME=kernel_input
test-os2-min-input: $(INPUT_SIM) bootrom-build os2-min-build
	printf '%s' '$(INPUT_TEXT)' | DBG_ADDR=$(DBG_ADDR) $(INPUT_SIM) $(BOOTROM) $(OS2_MIN_HEX) $(CYCLES)

test-os2-min-strap: CYCLES=50000
test-os2-min-strap: OS2_MIN_DEFS=-DOS2_MIN_STRAP
test-os2-min-strap: OS2_MIN_NAME=kernel_strap
test-os2-min-strap: $(SIM) bootrom-build os2-min-build
	DBG_ADDR=$(DBG_ADDR) $(SIM) $(BOOTROM) $(OS2_MIN_HEX) $(CYCLES)

test-os2-min-sv39: CYCLES=8000000
test-os2-min-sv39: OS2_MIN_DEFS=-DOS2_MIN_SV39
test-os2-min-sv39: OS2_MIN_NAME=kernel_sv39
test-os2-min-sv39: $(SIM) bootrom-build os2-min-build
	DBG_ADDR=$(DBG_ADDR) $(SIM) $(BOOTROM) $(OS2_MIN_HEX) $(CYCLES)

test-os2-min-pmp:
	$(MAKE) test-os2-min OS2_MIN_DEFS=-DOS2_MIN_PMP OS2_MIN_NAME=kernel_pmp CYCLES=500000

test-os2-min-user:
	$(MAKE) test-os2-min OS2_MIN_DEFS=-DOS2_MIN_USER OS2_MIN_NAME=kernel_user CYCLES=120000

test-custom-all:
	$(MAKE) test-output
	$(MAKE) test-input
	$(MAKE) test-dma
	$(MAKE) test-uart
	$(MAKE) test-uart-regs
	$(MAKE) test-uart-tx-irq
	$(MAKE) test-uart-tx-seip
	$(MAKE) test-uart-rx-seip INPUT_TEXT=Z
	$(MAKE) test-mswi
	$(MAKE) test-mtime
	$(MAKE) test-os2-min
	$(MAKE) test-os2-min-input
	$(MAKE) test-os2-min-strap
	$(MAKE) test-os2-min-pmp
	$(MAKE) test-os2-min-user
	$(MAKE) test-os2-min-sv39

test-riscv-all:
	@failed=0; \
	for suite in rv32ui-p rv32um-p rv32ua-p rv32uc-p rv32mi-p rv32si-p rv64ui-p rv64um-p rv64ua-p rv64uc-p rv64mi-p rv64si-p; do \
		echo "===== $$suite ====="; \
		$(MAKE) test-suite SUITE=$$suite TEST_OUT=results-full || failed=1; \
	done; \
	exit $$failed

trace-c-test: $(TRACE_SIM) bootrom-build c-test-build
	DBG_ADDR=$(DBG_ADDR) $(TRACE_SIM) $(BOOTROM) $(C_TEST_HEX) $(CYCLES)

trace-output: C_TEST=debug_output
trace-output: CYCLES=20000
trace-output: trace-c-test

trace-dma: C_TEST=debug_dma
trace-dma: CYCLES=200000
trace-dma: trace-c-test

# 3️⃣ クリーンアップ
clean:
	rm -rf $(OBJ_DIR)
	rm -rf $(INPUT_OBJ_DIR)
	rm -rf $(TRACE_OBJ_DIR)
	rm -rf $(LOCKSTEP_OBJ_DIR)
	rm -rf build
sim:
	verilator --cc $(VERILATOR_FLAGS) $(VERILATOR_DEFINES) -f $(FILELIST) $(VECTOR_INT_RTL) --exe $(TB_PROGRAM) --top-module $(TOP_MODULE) --Mdir $(OBJ_DIR)
	make -C $(OBJ_DIR) -f V$(TOP_MODULE).mk
	mv $(OBJ_DIR)/V$(TOP_MODULE) $(OBJ_DIR)/$(SIM_NAME)

build:
	mkdir -p $(OBJ_DIR)
	$(VERILATOR) --cc $(VERILATOR_DEFINES) -f $(FILELIST) $(VECTOR_INT_RTL) --exe $(TB) --top-module $(TOP) --Mdir $(OBJ_DIR)
	$(MAKE) -C $(OBJ_DIR) -f V$(TOP).mk
	mv $(OBJ_DIR)/V$(TOP) $(OBJ_DIR)/$(SIM_NAME)
	$(call sim_cfg_record,$(OBJ_DIR),plain)
	@echo "✅ Build complete. Run simulation with: make run"
	@echo "🧹 Cleaned build files."

build-input:
	mkdir -p $(INPUT_OBJ_DIR)
	$(VERILATOR) --cc $(VERILATOR_DEFINES) -DENABLE_DEBUG_INPUT -CFLAGS -DENABLE_DEBUG_INPUT -f $(FILELIST) $(VECTOR_INT_RTL) --exe $(TB) --top-module $(TOP) --Mdir $(INPUT_OBJ_DIR)
	make -C $(INPUT_OBJ_DIR) -f V$(TOP).mk
	mv $(INPUT_OBJ_DIR)/V$(TOP) $(INPUT_OBJ_DIR)/$(SIM_NAME)
	$(call sim_cfg_record,$(INPUT_OBJ_DIR),input)
	@echo "✅ Debug-input build complete. Run with: make test-input"

build-trace:
	mkdir -p $(TRACE_OBJ_DIR)
	$(VERILATOR) --trace --cc $(VERILATOR_DEFINES) -CFLAGS -DTRACE -f $(FILELIST) $(VECTOR_INT_RTL) --exe $(TB) --top-module $(TOP) --Mdir $(TRACE_OBJ_DIR)
	make -C $(TRACE_OBJ_DIR) -f V$(TOP).mk
	mv $(TRACE_OBJ_DIR)/V$(TOP) $(TRACE_OBJ_DIR)/$(SIM_NAME)
	$(call sim_cfg_record,$(TRACE_OBJ_DIR),trace)
	@echo "✅ Trace build complete. Run with: make trace-output or make trace-dma"


build-lockstep:
	test -f "$(WHISPER_LIB)" || (echo "Missing Whisper library: $(WHISPER_LIB)"; exit 1)
	$(VERILATOR) --cc \
		$(VERILATOR_DEFINES) \
		-DSVCPU_WHISPER_LOCKSTEP \
		-CFLAGS "-DSVCPU_WHISPER_LOCKSTEP -std=c++20 $(LOCKSTEP_CPPFLAGS)" \
		-LDFLAGS "$(LOCKSTEP_LDFLAGS)" \
		-f $(FILELIST) $(VECTOR_INT_RTL) \
		--exe $(abspath $(TB)) $(abspath $(LOCKSTEP_CPP_SRCS)) \
		--top-module $(TOP) \
		--Mdir $(LOCKSTEP_OBJ_DIR)
	$(MAKE) -C $(LOCKSTEP_OBJ_DIR) -f V$(TOP).mk \
		CFG_CXXFLAGS_STD="-std=gnu++20" \
		VM_CFLAGS="-Os"
	mv $(LOCKSTEP_OBJ_DIR)/V$(TOP) $(LOCKSTEP_OBJ_DIR)/$(SIM_NAME)
	$(call sim_cfg_record,$(LOCKSTEP_OBJ_DIR),lockstep)
	@echo "✅ Lockstep build complete: $(LOCKSTEP_SIM)"
