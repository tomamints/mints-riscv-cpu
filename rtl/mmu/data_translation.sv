import eei::*;

module data_translation (
	input logic clk,
	input logic rst,
	input logic flush,
	input logic tlb_flush,

	input logic req_valid,
	output logic req_ready,
	input Addr req_va,
	input PrivMode req_priv_mode,
	input PmpAccessType req_access_type,
	input logic req_sum,
	input logic req_mxr,
	input UIntX satp,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	input UIntX hgatp,
	input logic gstage_mxr,
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	input logic pbmte,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	input logic gstage_pbmte,
`endif
	output Pbmt rsp_pbmt,
`endif
	input UIntX pmpcfg0,
	input PmpRegion [7:0] pmp_regions,

	output logic rsp_valid,
	input logic rsp_ready,
	output Addr rsp_pa,
	output logic rsp_fault,
	output Sv39Fault rsp_fault_detail,
	output CsrCause rsp_fault_cause,
	output Addr rsp_fault_value,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	output Addr rsp_fault_gpa_shift,
	output UIntX rsp_fault_inst,
`endif

	output logic ptw_mem_valid,
	output Addr ptw_mem_addr,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	output Pbmt ptw_mem_pbmt,
`endif
	input logic ptw_mem_ready,
	input logic ptw_mem_rvalid,
	input logic ptw_mem_error,
	input logic [MEMBUS_DATA_WIDTH-1:0] ptw_mem_rdata
);

	address_translation #(
		.PERF_NAME("DTLB")
	) translation (
		.clk(clk),
		.rst(rst),
		.flush(flush),
		.tlb_flush(tlb_flush),
		.req_valid(req_valid),
		.req_ready(req_ready),
		.req_va(req_va),
		.req_priv_mode(req_priv_mode),
		.req_access_type(req_access_type),
		.req_sum(req_sum),
		.req_mxr(req_mxr),
		.satp(satp),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.hgatp(hgatp),
		.gstage_mxr(gstage_mxr),
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.pbmte(pbmte),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.gstage_pbmte(gstage_pbmte),
`endif
		.rsp_pbmt(rsp_pbmt),
`endif
		.pmpcfg0(pmpcfg0),
		.pmp_regions(pmp_regions),
		.rsp_valid(rsp_valid),
		.rsp_ready(rsp_ready),
		.rsp_pa(rsp_pa),
		.rsp_fault(rsp_fault),
		.rsp_fault_detail(rsp_fault_detail),
		.rsp_fault_cause(rsp_fault_cause),
		.rsp_fault_value(rsp_fault_value),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.rsp_fault_gpa_shift(rsp_fault_gpa_shift),
		.rsp_fault_inst(rsp_fault_inst),
`endif
		.ptw_mem_valid(ptw_mem_valid),
		.ptw_mem_addr(ptw_mem_addr),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.ptw_mem_pbmt(ptw_mem_pbmt),
`endif
		.ptw_mem_ready(ptw_mem_ready),
		.ptw_mem_rvalid(ptw_mem_rvalid),
		.ptw_mem_error(ptw_mem_error),
		.ptw_mem_rdata(ptw_mem_rdata)
	);
endmodule : data_translation
