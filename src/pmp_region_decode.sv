import eei::*;

// Decodes the 8 PMP entries (pmpcfg0 A fields + pmpaddr0..7) into byte ranges
// once per core; every pmp_checker compares accesses against these ranges.
// The ranges depend only on the PMP CSRs, so sharing them is exact.
//   TOR:   [pmpaddr[i-1] << 2, pmpaddr[i] << 2), valid only if non-empty
//   NAPOT: k trailing ones encode 2**(k+3) bytes; all = whole address space
//   NA4:   [pmpaddr[i] << 2, (pmpaddr[i] << 2) + 4)
//   OFF:   not valid
module pmp_region_decode (
    input  UIntX pmpcfg0,
    input  UIntX pmpaddr0,
    input  UIntX pmpaddr1,
    input  UIntX pmpaddr2,
    input  UIntX pmpaddr3,
    input  UIntX pmpaddr4,
    input  UIntX pmpaddr5,
    input  UIntX pmpaddr6,
    input  UIntX pmpaddr7,
    output PmpRegion [7:0] regions
);
    // Natural alignment mask, with NAPOT size-1 by prefix AND.
    function automatic Addr natural_mask(input Addr pmpaddr, input logic napot);
        Addr mask;
        logic low_bits_one;
        mask = Addr'({napot, 2'b11});
        low_bits_one = napot;
        for (int bit_index = 3; bit_index < XLEN; bit_index++) begin
            low_bits_one = low_bits_one && pmpaddr[bit_index-3];
            mask[bit_index] = low_bits_one;
        end
        return mask;
    endfunction

    always_comb begin
        Addr addr [0:7];
        addr[0] = pmpaddr0;
        addr[1] = pmpaddr1;
        addr[2] = pmpaddr2;
        addr[3] = pmpaddr3;
        addr[4] = pmpaddr4;
        addr[5] = pmpaddr5;
        addr[6] = pmpaddr6;
        addr[7] = pmpaddr7;
        for (int i = 0; i < 8; i++) begin
            Addr mask;
            logic napot;
            regions[i] = '0;
            napot = pmpcfg0[i*8 + 3];
            mask = natural_mask(addr[i], napot);
            unique case (pmpcfg0[i*8 + 3 +: 2])
                2'b01: begin    // TOR
                    regions[i].start = (i == 0) ? Addr'(0) : (addr[i - 1] << 2);
                    regions[i].upper = addr[i] << 2;
                    regions[i].valid = regions[i].start < regions[i].upper;
                end
                2'b10, 2'b11: begin    // NA4 and NAPOT
                    regions[i].valid = 1'b1;
                    regions[i].all = napot && (((addr[i] & PMPADDR_WMASK) == PMPADDR_WMASK) || (&mask));
                    regions[i].start = (addr[i] << 2) & ~mask;
                    // Inclusive natural-alignment upper bound avoids a shared XLEN-bit
                    // incrementer for every entry; checker adjusts its threshold.
                    regions[i].upper = (addr[i] << 2) | mask;
                    regions[i].upper_inclusive = 1'b1;
                end
                default: ;
            endcase
        end
    end
endmodule : pmp_region_decode
