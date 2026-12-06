// =============================================================================
// soc_top.sv
// Simulation top: out-of-order core + L1 D-cache + main memory.
// Flat ports so the Verilator C++ harness can drive and observe it directly.
// =============================================================================
module soc_top
  import core_pkg::*;
#(
  parameter bit IN_ORDER_ISSUE = 1'b0,
  parameter int RS_ALU_DEPTH   = 4,
  parameter int RS_MUL_DEPTH   = 2,
  parameter int LSQ_DEPTH      = 8,
  parameter int MUL_LATENCY    = 4,
  parameter int DC_SETS        = 16,
  parameter int LINE_WORDS     = 4,
  parameter int MEM_LATENCY    = 10,
  parameter int MEM_WORDS      = 16384,
  parameter int IMEM_WORDS     = 4096
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        cache_flush_i,
  output logic        cache_flush_done_o,
  output logic        halted_o,
  // Retirement trace
  output logic        commit_valid_o,
  output logic [31:0] commit_pc_o,
  output logic        commit_we_o,
  output logic [4:0]  commit_rd_o,
  output logic [31:0] commit_value_o,
  output logic        commit_is_store_o,
  output logic [31:0] commit_st_addr_o,
  output logic [31:0] commit_st_data_o,
  output logic        commit_is_halt_o,
  // Performance counters
  output logic [31:0] perf_cycles_o,
  output logic [31:0] perf_instret_o,
  output logic [31:0] perf_branches_o,
  output logic [31:0] perf_mispredicts_o,
  output logic [31:0] perf_loads_o,
  output logic [31:0] perf_stores_o,
  output logic [31:0] perf_stall_rob_o,
  output logic [31:0] perf_stall_rs_o,
  output logic [31:0] perf_stall_lsq_o,
  output logic [31:0] perf_cdb_conflicts_o,
  output logic [31:0] perf_dc_hits_o,
  output logic [31:0] perf_dc_misses_o,
  output logic [31:0] perf_dc_writebacks_o
);

  logic                     dc_req_valid, dc_req_ready, dc_req_we, dc_resp_valid;
  word_t                    dc_req_addr, dc_req_wdata, dc_resp_rdata;
  logic                     mem_req_valid, mem_req_ready, mem_req_we, mem_resp_valid;
  logic [31:0]              mem_req_addr;
  logic [LINE_WORDS*32-1:0] mem_req_wdata, mem_resp_rdata;

  core_top #(
    .IN_ORDER_ISSUE (IN_ORDER_ISSUE),
    .RS_ALU_DEPTH   (RS_ALU_DEPTH),
    .RS_MUL_DEPTH   (RS_MUL_DEPTH),
    .LSQ_DEPTH      (LSQ_DEPTH),
    .MUL_LATENCY    (MUL_LATENCY),
    .IMEM_WORDS     (IMEM_WORDS)
  ) u_core (
    .clk, .rst,
    .dc_req_valid_o       (dc_req_valid),
    .dc_req_ready_i       (dc_req_ready),
    .dc_req_we_o          (dc_req_we),
    .dc_req_addr_o        (dc_req_addr),
    .dc_req_wdata_o       (dc_req_wdata),
    .dc_resp_valid_i      (dc_resp_valid),
    .dc_resp_rdata_i      (dc_resp_rdata),
    .halted_o             (halted_o),
    .commit_valid_o       (commit_valid_o),
    .commit_pc_o          (commit_pc_o),
    .commit_we_o          (commit_we_o),
    .commit_rd_o          (commit_rd_o),
    .commit_value_o       (commit_value_o),
    .commit_is_store_o    (commit_is_store_o),
    .commit_st_addr_o     (commit_st_addr_o),
    .commit_st_data_o     (commit_st_data_o),
    .commit_is_halt_o     (commit_is_halt_o),
    .perf_cycles_o        (perf_cycles_o),
    .perf_instret_o       (perf_instret_o),
    .perf_branches_o      (perf_branches_o),
    .perf_mispredicts_o   (perf_mispredicts_o),
    .perf_loads_o         (perf_loads_o),
    .perf_stores_o        (perf_stores_o),
    .perf_stall_rob_o     (perf_stall_rob_o),
    .perf_stall_rs_o      (perf_stall_rs_o),
    .perf_stall_lsq_o     (perf_stall_lsq_o),
    .perf_cdb_conflicts_o (perf_cdb_conflicts_o)
  );

  dcache #(.SETS(DC_SETS), .LINE_WORDS(LINE_WORDS)) u_dcache (
    .clk, .rst,
    .req_valid_i       (dc_req_valid),
    .req_ready_o       (dc_req_ready),
    .req_we_i          (dc_req_we),
    .req_addr_i        (dc_req_addr),
    .req_wdata_i       (dc_req_wdata),
    .resp_valid_o      (dc_resp_valid),
    .resp_rdata_o      (dc_resp_rdata),
    .flush_req_i       (cache_flush_i),
    .flush_done_o      (cache_flush_done_o),
    .mem_req_valid_o   (mem_req_valid),
    .mem_req_ready_i   (mem_req_ready),
    .mem_req_we_o      (mem_req_we),
    .mem_req_addr_o    (mem_req_addr),
    .mem_req_wdata_o   (mem_req_wdata),
    .mem_resp_valid_i  (mem_resp_valid),
    .mem_resp_rdata_i  (mem_resp_rdata),
    .stat_hits_o       (perf_dc_hits_o),
    .stat_misses_o     (perf_dc_misses_o),
    .stat_writebacks_o (perf_dc_writebacks_o)
  );

  main_memory #(.WORDS(MEM_WORDS), .LINE_WORDS(LINE_WORDS), .LATENCY(MEM_LATENCY)) u_mem (
    .clk, .rst,
    .req_valid_i  (mem_req_valid),
    .req_ready_o  (mem_req_ready),
    .req_we_i     (mem_req_we),
    .req_addr_i   (mem_req_addr),
    .req_wdata_i  (mem_req_wdata),
    .resp_valid_o (mem_resp_valid),
    .resp_rdata_o (mem_resp_rdata)
  );

endmodule
