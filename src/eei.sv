package eei;

`ifdef SVCPU_CACHE_BLOCK_BYTES
	localparam int unsigned CACHE_BLOCK_BYTES = `SVCPU_CACHE_BLOCK_BYTES;
`else
	localparam int unsigned CACHE_BLOCK_BYTES = 32;
`endif

	//定数定義
	localparam int unsigned XLEN = 64; //レジスタのながさ
	localparam int unsigned ILEN = 32; //命令の最大幅（今回は32、圧縮は16?）
	localparam int unsigned IALIGN = 16; //C命令

	typedef logic [XLEN-1:0] UIntX;
	typedef logic [31:0]     UInt32;
	typedef logic [63:0]     UInt64;
	typedef logic [ILEN-1:0] Inst;
	typedef logic [XLEN-1:0] Addr;
	typedef logic signed [XLEN-1:0] SIntX;
	typedef logic signed [31:0] SInt32;
	typedef logic signed [63:0] SInt64;

`ifdef SVCPU_EXPERIMENTAL_H_VMEM
	typedef enum logic [2:0] {
		PMP_ACCESS_READ = 3'd0,
		PMP_ACCESS_WRITE = 3'd1,
		PMP_ACCESS_EXEC = 3'd2,
		PMP_ACCESS_READ_OR_WRITE = 3'd3,
		// Load whose translation needs X and whose final PA needs R and X.
		PMP_ACCESS_EXEC_READ = 3'd4
	} PmpAccessType;
`else
	typedef enum logic [1:0] {
		PMP_ACCESS_READ  = 2'b00,
		PMP_ACCESS_WRITE = 2'b01,
		PMP_ACCESS_EXEC  = 2'b10,
		PMP_ACCESS_READ_OR_WRITE = 2'b11
	} PmpAccessType;
`endif

	// One PMP entry decoded to lower/upper byte bounds by
	// pmp_region_decode (once per core, shared by every pmp_checker).
	// NA4 and NAPOT use inclusive upper bounds, TOR an exclusive one. `all` marks a
	// NAPOT entry covering the whole address space; !valid = OFF or empty TOR.
	typedef struct packed {
		logic        valid;
		logic        all;
		logic [63:0] start;
		logic [63:0] upper;
		logic        upper_inclusive;
	} PmpRegion;

	typedef enum logic [4:0] {
		SV39_FAULT_NONE              = 5'd0,
		SV39_FAULT_ADDR_INVALID      = 5'd1,
		SV39_FAULT_PTE_MEM_ERROR     = 5'd2,
		SV39_FAULT_PTE_INVALID       = 5'd3,
		SV39_FAULT_W_NO_R            = 5'd4,
		SV39_FAULT_RESERVED          = 5'd5,
		SV39_FAULT_NONLEAF_AT_L0     = 5'd6,
		SV39_FAULT_SUPERPAGE         = 5'd7,
		SV39_FAULT_FETCH_X           = 5'd8,
		SV39_FAULT_LOAD_R            = 5'd9,
		SV39_FAULT_STORE_W           = 5'd10,
		SV39_FAULT_PTE_A             = 5'd11,
		SV39_FAULT_PTE_D             = 5'd12,
		SV39_FAULT_PTE_U             = 5'd13,
		SV39_FAULT_PTE_SUM           = 5'd14
	} Sv39Fault;

	localparam UIntX MACHINE_IMPLEMENTATION_ID = 1;
	localparam UIntX PMPCFG0_WMASK = UIntX'(64'h9f9f_9f9f_9f9f_9f9f);
	localparam UIntX PMPADDR_WMASK = UIntX'(64'h003f_ffff_ffff_ffff);

	localparam UInt64 MSTATUS_UXL = 64'd2 << 32;
	localparam UInt64 MSTATUS_SXL = 64'd2 << 34;

	// Page-based memory type from a leaf PTE. Reserved encodings never
	// reach the memory paths.
	typedef enum logic [1:0] {PBMT_PMA, PBMT_NC, PBMT_IO, PBMT_RESERVED} Pbmt;

	// memory bus data
	localparam int MEMBUS_DATA_WIDTH = 64;

	//RAM
	// Capacity profile (C3 M3c). Without SVCPU_RAM_SIZE_BYTES the legacy
	// simulation profile is kept bit-for-bit:
	//   - RAM_ADDR_WIDTH = 24 (2^24 64-bit words = 128 MiB simulation array),
	//   - every address >= MMAP_RAM_BEGIN decodes as RAM (no upper bound),
	//   - the "normal memory" range used by the caches and memunit (cacheable,
	//     misaligned-capable, fast store) ends at BEGIN + 2^24 bytes = 16 MiB,
	//     the historical value of `(1 << RAM_ADDR_WIDTH)`.
	// With SVCPU_RAM_SIZE_BYTES (board profile, e.g. 64 MiB) the size is the one
	// source: array depth, a bounded RAM decode and the normal range all derive
	// from it, so no address above the RAM can alias into it.
	localparam int RAM_DATA_WIDTH = 64;
	localparam Addr MMAP_RAM_BEGIN = Addr'(64'h8000_0000);
// RAM_SIZE_VALID is checked at elaboration in src/top.sv (non-zero, a power of
// two, a multiple of 8, and BEGIN + SIZE without 64-bit overflow).
`ifdef SVCPU_RAM_SIZE_BYTES
	localparam Addr RAM_SIZE_BYTES = Addr'(`SVCPU_RAM_SIZE_BYTES);
	localparam int  RAM_ADDR_WIDTH = $clog2(RAM_SIZE_BYTES / 8);
	localparam bit  RAM_DECODE_BOUNDED = 1'b1;
	localparam bit  RAM_SIZE_VALID = RAM_SIZE_BYTES != 0 &&
	                                 (RAM_SIZE_BYTES & (RAM_SIZE_BYTES - 1)) == 0 &&
	                                 RAM_SIZE_BYTES[2:0] == 3'b000 &&
	                                 RAM_SIZE_BYTES <= ~MMAP_RAM_BEGIN;
	localparam Addr MMAP_RAM_LIMIT = MMAP_RAM_BEGIN + RAM_SIZE_BYTES;      // first byte above RAM
	localparam Addr MMAP_RAM_NORMAL_END = MMAP_RAM_LIMIT;
`else
	localparam int  RAM_ADDR_WIDTH = 24;
	localparam Addr RAM_SIZE_BYTES = Addr'(1) << (RAM_ADDR_WIDTH + 3);
	localparam bit  RAM_DECODE_BOUNDED = 1'b0;
	localparam bit  RAM_SIZE_VALID = 1'b1;
	localparam Addr MMAP_RAM_LIMIT = MMAP_RAM_BEGIN + RAM_SIZE_BYTES;      // unused: decode unbounded
	localparam Addr MMAP_RAM_NORMAL_END = MMAP_RAM_BEGIN + (Addr'(1) << RAM_ADDR_WIDTH);
`endif

	//ROM
	localparam int ROM_ADDR_WIDTH = 9;
	localparam int ROM_DATA_WIDTH = 64;
	localparam Addr MMAP_ROM_BEGIN = Addr'(64'h1000);
	localparam Addr MMAP_ROM_END   = Addr'(MMAP_ROM_BEGIN + 64'h3ff);

	//ACLINT
	localparam Addr MMAP_ACLINT_BEGIN = Addr'(64'h200_0000);
	localparam Addr MMAP_ACLINT_MSIP = 0;
	localparam Addr MMAP_ACLINT_MTIMECMP = Addr'(64'h4000);
	localparam Addr MMAP_ACLINT_MTIME = Addr'(64'h7ff8);
	localparam Addr MMAP_CLINT_MTIME = Addr'(64'hbff8);
	localparam Addr MMAP_ACLINT_SETSSIP = Addr'(64'h8000);
	localparam Addr MMAP_ACLINT_SETSTIP = Addr'(64'h8008);
	localparam Addr MMAP_ACLINT_END = MMAP_ACLINT_BEGIN + Addr'(64'hbfff);

	// PLIC (SiFive-compatible subset)
	localparam int unsigned PLIC_NUM_SOURCES = 32;
	localparam int unsigned PLIC_UART_IRQ = 10;
	localparam Addr MMAP_PLIC_BEGIN = Addr'(64'h0c00_0000);
	localparam Addr MMAP_PLIC_END   = MMAP_PLIC_BEGIN + Addr'(64'h03ff_ffff);
	localparam Addr PLIC_PRIORITY_BASE = Addr'(64'h000000);
	localparam Addr PLIC_PENDING_BASE = Addr'(64'h001000);
	localparam Addr PLIC_ENABLE_BASE = Addr'(64'h002000);
	localparam Addr PLIC_CONTEXT_BASE = Addr'(64'h200000);
	localparam Addr PLIC_CONTEXT_STRIDE = Addr'(64'h001000);
	localparam int unsigned PLIC_CONTEXT_M = 0;
	localparam int unsigned PLIC_CONTEXT_S = 1;

	//DMA
	localparam Addr MMAP_DMA_BEGIN  = Addr'(64'h3000_0000);
	localparam Addr MMAP_DMA_CTRL   = Addr'(64'h00); // 32-bitでも64-bitでもOK
	localparam Addr MMAP_DMA_STATUS = Addr'(64'h08); // ここから8バイト刻み
	localparam Addr MMAP_DMA_SRC    = Addr'(64'h10); // 64-bit
	localparam Addr MMAP_DMA_DST    = Addr'(64'h18); // 64-bit
	localparam Addr MMAP_DMA_LEN    = Addr'(64'h20); // 32-bit (or 64)
	localparam Addr MMAP_DMA_END    = MMAP_DMA_BEGIN + Addr'(64'h0FFF);

	// UART (NS16550A compatible, byte-spaced registers)
	localparam Addr MMAP_UART_BEGIN = Addr'(64'h1000_0000);
	localparam Addr MMAP_UART_END   = MMAP_UART_BEGIN + Addr'(64'h00ff);
	localparam Addr UART_REG_RBR_THR_DLL = Addr'(64'h00);
	localparam Addr UART_REG_IER_DLM     = Addr'(64'h01);
	localparam Addr UART_REG_IIR_FCR     = Addr'(64'h02);
	localparam Addr UART_REG_LCR         = Addr'(64'h03);
	localparam Addr UART_REG_MCR         = Addr'(64'h04);
	localparam Addr UART_REG_LSR         = Addr'(64'h05);
	localparam Addr UART_REG_MSR         = Addr'(64'h06);
	localparam Addr UART_REG_SCR         = Addr'(64'h07);


    typedef enum logic [3:0] {
        MMAP_UNKNOWN,
        MMAP_RAM,
        MMAP_ROM,
        MMAP_DEBUG,
        MMAP_ACLINT,
        MMAP_PLIC,
        MMAP_DMA,
        MMAP_UART
    } MmapDevice;

    function automatic logic mmap_is_ram(input Addr pa);
        return pa >= MMAP_RAM_BEGIN && (!RAM_DECODE_BOUNDED || pa < MMAP_RAM_LIMIT);
    endfunction

    function automatic logic mmap_is_rom(input Addr pa);
        return MMAP_ROM_BEGIN <= pa && pa <= MMAP_ROM_END;
    endfunction

    function automatic MmapDevice mmap_decode(input Addr pa, input Addr dbg_addr);
`ifdef SVCPU_BOARD_SD
        if (dbg_addr <= pa && pa <= dbg_addr + Addr'(87)) return MMAP_DEBUG;
`elsif SVCPU_BOARD_VGA
        if (dbg_addr <= pa && pa <= dbg_addr + Addr'(31)) return MMAP_DEBUG;
`else
        if (dbg_addr <= pa && pa <= dbg_addr + Addr'(7)) return MMAP_DEBUG;
`endif
        if (mmap_is_rom(pa)) return MMAP_ROM;
        if (MMAP_ACLINT_BEGIN <= pa && pa <= MMAP_ACLINT_END) return MMAP_ACLINT;
        if (MMAP_PLIC_BEGIN <= pa && pa <= MMAP_PLIC_END) return MMAP_PLIC;
        if (MMAP_DMA_BEGIN <= pa && pa <= MMAP_DMA_END) return MMAP_DMA;
        if (MMAP_UART_BEGIN <= pa && pa <= MMAP_UART_END) return MMAP_UART;
        if (mmap_is_ram(pa)) return MMAP_RAM;
        return MMAP_UNKNOWN;
    endfunction

	// reset vector
	localparam Addr INITIAL_PC = MMAP_ROM_BEGIN;

	localparam logic [6:0] OP_LUI       = 7'b0110111;//localparam→上書きできないように
	localparam logic [6:0] OP_AUIPC     = 7'b0010111;
	localparam logic [6:0] OP_OP        = 7'b0110011;
	localparam logic [6:0] OP_OP_IMM    = 7'b0010011;
	localparam logic [6:0] OP_OP_32     = 7'b0111011;
	localparam logic [6:0] OP_OP_IMM_32 = 7'b0011011;
	localparam logic [6:0] OP_JAL       = 7'b1101111;
	localparam logic [6:0] OP_JALR      = 7'b1100111;
	localparam logic [6:0] OP_BRANCH    = 7'b1100011;
	localparam logic [6:0] OP_LOAD      = 7'b0000011;
	localparam logic [6:0] OP_STORE     = 7'b0100011;
	localparam logic [6:0] OP_SYSTEM    = 7'b1110011;
	localparam logic [6:0] OP_MISC_MEM  = 7'b0001111;
	localparam logic [6:0] OP_AMO  = 7'b0101111;


	typedef enum logic [4:0] {
		LR = 5'b00010,
        SC = 5'b00011,
        SWAP = 5'b00001,
        ADD = 5'b00000,
        XOR = 5'b00100,
        AND = 5'b01100,
        OR = 5'b01000,
        MIN = 5'b10000,
        MAX = 5'b10100,
        MINU = 5'b11000,
        MAXU = 5'b11100
	} AMOOp;

	typedef enum logic [1:0] {
		M = 2'b11,
		S = 2'b01,
		U = 2'b00
	} PrivMode;

	typedef enum logic [11:0]{
		// Supervisor Trap Setup
        SSTATUS = 12'h100,
        SIE = 12'h104,
        STVEC = 12'h105,
        SCOUNTEREN = 12'h106,
        SENVCFG = 12'h10a,
        // Supervisor Trap Handling
        SSCRATCH = 12'h140,
        SEPC = 12'h141,
        SCAUSE = 12'h142,
        STVAL = 12'h143,
        SIP = 12'h144,
        // Supervisor Protection and Translation
        SATP = 12'h180,
        VSATP = 12'h280,
        HGATP = 12'h680,
		//Machine Infomation Registers
		MVENDORID = 12'hf11,
		MARCHID  = 12'hf12,
		MIMPID  = 12'hf13,
		MHARTID = 12'hf14,
		MCONFIGPTR = 12'hf15,
		//Machine Trap Setup
		MSTATUS = 12'h300,
		MISA    = 12'h301,
		MEDELEG = 12'h302,
		MIDELEG = 12'h303,
		MIE     = 12'h304,
		MTVEC   = 12'h305,
		MCOUNTEREN = 12'h306,
		PMPCFG0 = 12'h3a0,
		PMPADDR0 = 12'h3b0,
		PMPADDR1 = 12'h3b1,
		PMPADDR2 = 12'h3b2,
		PMPADDR3 = 12'h3b3,
		PMPADDR4 = 12'h3b4,
		PMPADDR5 = 12'h3b5,
		PMPADDR6 = 12'h3b6,
		PMPADDR7 = 12'h3b7,
		//Machine Trap Handling
		MSCRATCH = 12'h340,
		MEPC   = 12'h341,
		MCAUSE = 12'h342,
		MTVAL  = 12'h343,
		MIP    = 12'h344,
		// Machine Counter/Timers
		MCYCLE = 12'hB00,
		MINSTRET = 12'hB02,
		//Custom
		LED   = 12'h800,
		//Unpriviledged Counter/Timers
		CYCLE = 12'hC00,
		TIME  = 12'hC01,
		INSTRET = 12'hC02
	} CsrAddr;

	typedef enum UIntX{
		// Explicit 64-bit literals (UIntX): Quartus requires the enum literal
		// width to match the base type (Error 10355). Values are unchanged.
		INSTRUCTION_ADDRESS_MISALIGNED = 64'd0,
		INSTRUCTION_ACCESS_FAULT = 64'd1,
		ILLEGAL_INSTRUCTION = 64'd2,
		BREAKPOINT = 64'd3,
		LOAD_ADDRESS_MISALIGNED = 64'd4,
		LOAD_ACCESS_FAULT = 64'd5,
		STORE_AMO_ADDRESS_MISALIGNED = 64'd6,
		STORE_AMO_ACCESS_FAULT = 64'd7,
		ENVIRONMENT_CALL_FROM_U_MODE = 64'd8,
		ENVIRONMENT_CALL_FROM_M_MODE = 64'd11,
		INSTRUCTION_PAGE_FAULT = 64'd12,
		LOAD_PAGE_FAULT = 64'd13,
		STORE_AMO_PAGE_FAULT = 64'd15,
		INSTRUCTION_GUEST_PAGE_FAULT = 64'd20,
		LOAD_GUEST_PAGE_FAULT = 64'd21,
		STORE_AMO_GUEST_PAGE_FAULT = 64'd23,
		SUPERVISOR_SOFTWARE_INTERRUPT = 64'h8000_0000_0000_0001,
        MACHINE_SOFTWARE_INTERRUPT = 64'h8000_0000_0000_0003,
        SUPERVISOR_TIMER_INTERRUPT = 64'h8000_0000_0000_0005,
        MACHINE_TIMER_INTERRUPT = 64'h8000_0000_0000_0007,
        SUPERVISOR_EXTERNAL_INTERRUPT = 64'h8000_0000_0000_0009,
        MACHINE_EXTERNAL_INTERRUPT = 64'h8000_0000_0000_000b
		} CsrCause;



endpackage : eei
