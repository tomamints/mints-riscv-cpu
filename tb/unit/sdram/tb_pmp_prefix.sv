`timescale 1ns/1ps
module tb_pmp_prefix #(
    parameter bit CARRY_COMPARE = 1'b0
);
    import eei::*;
    PrivMode mode;
    PmpAccessType kind;
    logic[63:0] start,size,cfg,pa[8];
    logic actual,expected;
    // Shared bounds use exclusive TOR / inclusive NA4 and NAPOT upper endpoints.
    PmpRegion [7:0] regions;
    pmp_region_decode decode(.pmpcfg0(cfg),.pmpaddr0(pa[0]),.pmpaddr1(pa[1]),.pmpaddr2(pa[2]),
        .pmpaddr3(pa[3]),.pmpaddr4(pa[4]),.pmpaddr5(pa[5]),.pmpaddr6(pa[6]),.pmpaddr7(pa[7]),
        .regions(regions));
    pmp_checker #(.CARRY_COMPARE(CARRY_COMPARE)) dut(.priv_mode(mode),.access_start(start),.access_size(size),.access_type(kind),
        .pmpcfg0(cfg),.pmp_regions(regions),.allow(actual));
    pmp_checker_reference reference(.priv_mode(mode),.access_start(start),.access_size(size),.access_type(kind),
        .pmpcfg0(cfg),.pmpaddr0(pa[0]),.pmpaddr1(pa[1]),.pmpaddr2(pa[2]),.pmpaddr3(pa[3]),
        .pmpaddr4(pa[4]),.pmpaddr5(pa[5]),.pmpaddr6(pa[6]),.pmpaddr7(pa[7]),.allow(expected));
    logic[63:0] rng=64'h20261110c0ffee01;
    function automatic logic[63:0] random64();
        rng^=rng<<13;rng^=rng>>7;rng^=rng<<17;return rng;
    endfunction
    // The historical reference bypasses M-mode entirely. Use separate
    // range arithmetic to evaluate first match and L for M-mode accesses.
    function automatic logic machine_expected();
        logic [64:0] access_end, lo, hi;
        logic permission;
        if (size == 0) return 1'b1;
        access_end = {1'b0, start} + {1'b0, size};
        for (int i = 0; i < 8; i++) begin
            lo = {1'b0, regions[i].start};
            hi = {1'b0, regions[i].upper} + 65'(regions[i].upper_inclusive);
            permission = int'(kind) < 3 && cfg[8*i + int'(kind)];
            if (regions[i].valid && (regions[i].all || ({1'b0, start} < hi && lo < access_end))) begin
                if (!regions[i].all && ({1'b0, start} < lo || hi < access_end))
                    return 1'b0;
                return !cfg[8*i + 7] || permission;
            end
        end
        return 1'b1;
    endfunction

    int checks=0;
    task automatic check();
        #1;
        if(actual!==(mode == M ? machine_expected() : expected))$fatal(1,"PMP mismatch start=%h size=%h cfg=%h mode=%0d kind=%0d",start,size,cfg,mode,kind);
        checks++;
    endtask
    task automatic check_na4(input logic allow);
        #1;
        if (actual !== allow)
            $fatal(1,"NA4 mismatch start=%h size=%h cfg=%h mode=%0d kind=%0d expected=%b",
                start,size,cfg,mode,kind,allow);
        checks++;
    endtask

    // Sizes 15/16/17 straddle the narrow/full-width decrement boundary.
    initial begin
        mode=S;kind=PMP_ACCESS_READ;cfg=0;start=0;size=0;
        for(int j=0;j<8;j++)pa[j]=0;
        // Every trailing-one length at every priority slot, with accesses at
        // both region boundaries, zero size, wrapping addresses and huge sizes.
        for(int j=0;j<8;j++)for(int k=0;k<=64;k++)begin
            logic[63:0] mask,base,last;
            for(int z=0;z<8;z++)pa[z]=0;
            cfg=64'h1f<<(j*8);
            pa[j]=(random64() << (k+1)) | ((64'h1<<k)-1);
            if(k==64)pa[j]='1;
            mask=k>=61 ? '1 : (64'h1<<(k+3))-1;
            base=(pa[j]<<2)&~mask;last=base|mask;
            for(int b=0;b<6;b++)begin
                case(b)
                    0:start=base-1;1:start=base;2:start=base+1;
                    3:start=last-1;4:start=last;5:start=last+1;
                endcase
                for(int s=0;s<11;s++)begin
                    case(s)
                        0:size=0;1:size=1;2:size=2;3:size=4;4:size=8;
                        5:size=64'h8000000000000000;6:size='1;7:size=random64();
                        8:size=15;9:size=16;10:size=17;
                    endcase
                    check();
                end
            end
        end
        // TOR at every slot: ordered, reversed (empty) and equal bounds, regions
        // ending at the top of the address space, accesses at both boundaries.
        for(int j=0;j<8;j++)for(int v=0;v<6;v++)begin
            logic[63:0] lo,hi;
            for(int z=0;z<8;z++)pa[z]=0;
            cfg=64'h0f<<(j*8);          // TOR, RWX
            lo=random64()>>3;hi=random64()>>3;
            case(v)
                0:if(lo>hi)begin logic[63:0] t;t=lo;lo=hi;hi=t;end
                1:if(lo<hi)begin logic[63:0] t;t=lo;lo=hi;hi=t;end
                2:hi=lo;
                3:hi='1;                // region end = top of the address space
                4:begin lo='1;hi='1;end
                5:begin lo=0;hi=random64()>>40;end
            endcase
            if(j>0)pa[j-1]=lo;
            pa[j]=hi;
            for(int b=0;b<6;b++)begin
                logic[63:0] rs,re;
                rs=(j==0)?0:(lo<<2);re=hi<<2;
                case(b)
                    0:start=rs-1;1:start=rs;2:start=rs+1;
                    3:start=re-1;4:start=re;5:start=re+1;
                endcase
                for(int s=0;s<11;s++)begin
                    case(s)
                        0:size=0;1:size=1;2:size=2;3:size=4;4:size=8;
                        5:size=re-start;6:size='1;7:size=random64();
                        8:size=15;9:size=16;10:size=17;
                    endcase
                    check();
                end
            end
        end
        // Test M-mode priority and partial matches with a locked 16-byte
        // NAPOT region overlapping an unlocked lower-numbered TOR region.
        mode=M; kind=PMP_ACCESS_WRITE; start=64'h1000; size=8;
        cfg=64'h9808;
        for(int j=0;j<8;j++)pa[j]=0;
        pa[0]=64'h402; pa[1]=64'h401;
        check();                        // Entry 0 wins and skips W.
        size=16; check();               // Entry 0 matches only half.
        start=64'h1008; size=8; check(); // Entry 1 wins and denies W.
        start=64'h1010; check();         // Unmatched M-mode access.

        // Mixed TOR/NAPOT/OFF regions, permissions, priority and privilege.
        for(int n=0;n<100000;n++)begin
            mode=PrivMode'(random64()%4);kind=PmpAccessType'(random64()%4);
            cfg=random64();start=random64();size=random64();
            for(int j=0;j<8;j++)begin
                pa[j]=random64();
                // The historical implementation interpreted NA4 as OFF.
                if (cfg[j*8+3 +: 2] == 2'b10) cfg[j*8+3 +: 2]=2'b00;
            end
            check();
        end

        // Independent NA4 expectations calculated from byte offsets, including
        // the top of the supported PA space and a lower-priority fallback.
        for (int j=0;j<8;j++) for (int region=0;region<2;region++) begin
            logic [63:0] base;
            base = region == 0 ? 64'h1000 : (PMPADDR_WMASK << 2);
            for (int locked=0;locked<2;locked++) begin
                for (int z=0;z<8;z++) pa[z]=0;
                pa[j]=base >> 2;
                cfg=(64'h11 | (locked != 0 ? 64'h80 : 64'h0)) << (8*j); // R only.
                if (j<7) begin
                    cfg |= 64'h1f << (8*(j+1)); // Lower-priority RWX fallback.
                    pa[j+1]=PMPADDR_WMASK;
                end
                for (int m=0;m<4;m++) if (m!=2) begin
                    mode=PrivMode'(m);
                    for (int k=0;k<3;k++) begin
                        kind=PmpAccessType'(k);
                        for (int offset=-1;offset<=4;offset++) begin
                            start=base+64'(offset);
                            for (int n=0;n<5;n++) begin
                                int width;
                                logic allowed;
                                width=n==0 ? 0 : (1 << (n-1));
                                size=64'(width);
                                if (width==0) allowed=(mode==M); // No bytes match an entry.
                                else if (offset>=4 || offset+width<=0) allowed=(mode==M || j<7);
                                else if (offset<0 || offset+width>4) allowed=1'b0;
                                else allowed=(mode==M && locked==0) || kind==PMP_ACCESS_READ;
                                check_na4(allowed);
                            end
                        end
                    end
                end
            end
        end
        $display("PMP_PREFIX_PASS checks=%0d carry_compare=%0d",checks,CARRY_COMPARE);$finish;
    end
endmodule
