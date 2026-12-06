// =============================================================================
// core_top.sv
// Out-of-order RISC core (Tomasulo algorithm with a reorder buffer).
//
//   Fetch -> IF/ID -> Decode/Rename/Dispatch -> {RS_ALU, RS_MUL, LSQ}
//         -> {ALU, MUL, LSU} -> CDB -> ROB -> in-order Commit -> ARF
//
// Single-issue front end, out-of-order issue/execute/complete, in-order
// retirement with precise mispredict recovery at commit.
// =============================================================================
module core_top
  import core_pkg::*;
#(
  parameter bit IN_ORDER_ISSUE = 1'b0,   // 1 = in-order issue baseline
  parameter int RS_ALU_DEPTH   = 4,
  parameter int RS_MUL_DEPTH   = 2,
  parameter int LSQ_DEPTH      = 8,
  parameter int MUL_LATENCY    = 4,
  parameter int IMEM_WORDS     = 4096
)(
  input  logic        clk,
  input  logic        rst,
  // Data-cache port
  output logic        dc_req_valid_o,
  input  logic        dc_req_ready_i,
  output logic        dc_req_we_o,
  output word_t       dc_req_addr_o,
  output word_t       dc_req_wdata_o,
  input  logic        dc_resp_valid_i,
  input  word_t       dc_resp_rdata_i,
  // Status
  output logic        halted_o,
  // Retirement trace (for co-simulation against the golden model)
  output logic        commit_valid_o,
  output word_t       commit_pc_o,
  output logic        commit_we_o,
  output reg_idx_t    commit_rd_o,
  output word_t       commit_value_o,
  output logic        commit_is_store_o,
  output word_t       commit_st_addr_o,
  output word_t       commit_st_data_o,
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
  output logic [31:0] perf_cdb_conflicts_o
);

  // ---------------------------------------------------------------------------
  // Signals
  // ---------------------------------------------------------------------------
  logic        flush;
  word_t       flush_pc;

  logic        id_valid, id_pred_taken;
  word_t       id_pc;
  logic [31:0] id_instr;
  uop_t        uop;

  // Rename
  logic        rat_busy_a, rat_busy_b;
  rob_tag_t    rat_tag_a, rat_tag_b;
  word_t       arf_a, arf_b;
  logic        rob_done_a, rob_done_b;
  word_t       rob_val_a, rob_val_b;
  opnd_t       opnd_a, opnd_b;

  // ROB
  logic        rob_full;
  rob_tag_t    rob_tail, rob_head;
  logic        ou_valid;
  rob_tag_t    ou_tag;
  logic        commit_valid, commit_we, commit_is_store, commit_is_halt;
  logic        commit_is_ctrl, commit_mispredict, commit_store_req, halted;
  rob_tag_t    commit_tag;
  word_t       commit_pc, commit_value;
  reg_idx_t    commit_rd;

  // Dispatch
  logic        rs_alu_full, rs_mul_full, lsq_full;
  logic        res_ok, dispatch, stall_rob, stall_rs, stall_lsq;
  logic        disp_alu, disp_mul, disp_lsq;
  rs_entry_t   disp_rs_entry;
  lsq_entry_t  disp_lsq_entry;
  rob_alloc_t  rob_alloc;

  // Execution
  cdb_t        cdb, alu_out, mul_out, lsu_out;
  logic        alu_issue, mul_issue, alu_ready, mul_ready;
  rs_entry_t   alu_in, mul_in;
  logic        alu_req, mul_req, lsu_req;
  logic        alu_grant, mul_grant, lsu_grant;

  // LSQ <-> ROB
  logic        st_ready, ld_issue, store_done;
  rob_tag_t    st_ready_tag, ld_issue_tag;
  word_t       st_addr, st_data;

  // ---------------------------------------------------------------------------
  // Front end
  // ---------------------------------------------------------------------------
  fetch #(.IMEM_WORDS(IMEM_WORDS)) u_fetch (
    .clk, .rst,
    .stall_i         (id_valid && !dispatch),
    .redirect_i      (flush),
    .redirect_pc_i   (flush_pc),
    .id_valid_o      (id_valid),
    .id_pc_o         (id_pc),
    .id_instr_o      (id_instr),
    .id_pred_taken_o (id_pred_taken)
  );

  decoder u_decoder (
    .valid_i      (id_valid),
    .pc_i         (id_pc),
    .instr_i      (id_instr),
    .pred_taken_i (id_pred_taken),
    .uop_o        (uop)
  );

  // ---------------------------------------------------------------------------
  // Rename: RAT + ARF + ROB value lookup + CDB bypass
  // ---------------------------------------------------------------------------
  rat u_rat (
    .clk, .rst,
    .flush_i      (flush),
    .rs1_i        (uop.rs1),
    .rs2_i        (uop.rs2),
    .rs1_busy_o   (rat_busy_a),
    .rs1_tag_o    (rat_tag_a),
    .rs2_busy_o   (rat_busy_b),
    .rs2_tag_o    (rat_tag_b),
    .disp_we_i    (dispatch && uop.writes_rd),
    .disp_rd_i    (uop.rd),
    .disp_tag_i   (rob_tail),
    .commit_we_i  (commit_valid && commit_we),
    .commit_rd_i  (commit_rd),
    .commit_tag_i (commit_tag)
  );

  regfile u_arf (
    .clk, .rst,
    .we_i      (commit_valid && commit_we),
    .waddr_i   (commit_rd),
    .wdata_i   (commit_value),
    .raddr_a_i (uop.rs1),
    .rdata_a_o (arf_a),
    .raddr_b_i (uop.rs2),
    .rdata_b_o (arf_b)
  );

  function automatic opnd_t rename_src(
    input logic busy, input rob_tag_t tag, input word_t arf_val,
    input logic rob_done, input word_t rob_val, input cdb_t c);
    opnd_t o;
    o.tag = tag;
    o.rdy = 1'b1;
    o.val = arf_val;
    if (busy) begin
      if (rob_done) begin
        o.val = rob_val;
      end else if (c.valid && (c.tag == tag)) begin
        o.val = c.value;
      end else begin
        o.rdy = 1'b0;
        o.val = '0;
      end
    end
    return o;
  endfunction

  always_comb begin
    // Operand A: rs1 / PC / zero
    opnd_a     = '0;
    opnd_a.rdy = 1'b1;
    if (uop.use_rs1 && (uop.rs1 != '0))
      opnd_a = rename_src(rat_busy_a, rat_tag_a, arf_a, rob_done_a, rob_val_a, cdb);
    else if (uop.src1_pc)
      opnd_a.val = uop.pc;

    // Operand B: immediate / rs2 / zero
    opnd_b     = '0;
    opnd_b.rdy = 1'b1;
    if (uop.src2_imm)
      opnd_b.val = uop.imm;
    else if (uop.use_rs2 && (uop.rs2 != '0))
      opnd_b = rename_src(rat_busy_b, rat_tag_b, arf_b, rob_done_b, rob_val_b, cdb);
  end

  // ---------------------------------------------------------------------------
  // Dispatch
  // ---------------------------------------------------------------------------
  always_comb begin
    unique case (uop.fu)
      FU_ALU:  res_ok = !rs_alu_full;
      FU_MUL:  res_ok = !rs_mul_full;
      FU_LSU:  res_ok = !lsq_full;
      default: res_ok = 1'b1;
    endcase
  end

  assign dispatch  = uop.valid && !rob_full && res_ok && !flush && !halted;
  assign disp_alu  = dispatch && (uop.fu == FU_ALU);
  assign disp_mul  = dispatch && (uop.fu == FU_MUL);
  assign disp_lsq  = dispatch && (uop.fu == FU_LSU);

  assign stall_rob = uop.valid && !flush && rob_full;
  assign stall_rs  = uop.valid && !flush && !rob_full && !res_ok && (uop.fu != FU_LSU);
  assign stall_lsq = uop.valid && !flush && !rob_full && !res_ok && (uop.fu == FU_LSU);

  always_comb begin
    disp_rs_entry            = '0;
    disp_rs_entry.valid      = 1'b1;
    disp_rs_entry.tag        = rob_tail;
    disp_rs_entry.op         = uop.op;
    disp_rs_entry.pc         = uop.pc;
    disp_rs_entry.imm        = uop.imm;
    disp_rs_entry.pred_taken = uop.pred_taken;
    disp_rs_entry.a          = opnd_a;
    disp_rs_entry.b          = opnd_b;

    disp_lsq_entry           = '0;
    disp_lsq_entry.valid     = 1'b1;
    disp_lsq_entry.is_store  = uop.is_store;
    disp_lsq_entry.tag       = rob_tail;
    disp_lsq_entry.base      = opnd_a;
    disp_lsq_entry.data      = opnd_b;
    disp_lsq_entry.imm       = uop.imm;
    disp_lsq_entry.reported  = 1'b0;

    rob_alloc.pc        = uop.pc;
    rob_alloc.rd        = uop.rd;
    rob_alloc.writes_rd = uop.writes_rd;
    rob_alloc.is_store  = uop.is_store;
    rob_alloc.is_halt   = uop.is_halt;
    rob_alloc.is_ctrl   = uop.is_ctrl;
    rob_alloc.done      = (uop.fu == FU_NONE);
  end

  // ---------------------------------------------------------------------------
  // Reorder buffer
  // ---------------------------------------------------------------------------
  rob u_rob (
    .clk, .rst,
    .alloc_i             (dispatch),
    .alloc_data_i        (rob_alloc),
    .tail_tag_o          (rob_tail),
    .full_o              (rob_full),
    .head_tag_o          (rob_head),
    .rd_tag_a_i          (rat_tag_a),
    .rd_done_a_o         (rob_done_a),
    .rd_val_a_o          (rob_val_a),
    .rd_tag_b_i          (rat_tag_b),
    .rd_done_b_o         (rob_done_b),
    .rd_val_b_o          (rob_val_b),
    .iss_alu_i           (alu_issue),
    .iss_alu_tag_i       (alu_in.tag),
    .iss_mul_i           (mul_issue),
    .iss_mul_tag_i       (mul_in.tag),
    .iss_lsu_i           (ld_issue),
    .iss_lsu_tag_i       (ld_issue_tag),
    .cdb_i               (cdb),
    .st_ready_i          (st_ready),
    .st_ready_tag_i      (st_ready_tag),
    .commit_store_req_o  (commit_store_req),
    .store_done_i        (store_done),
    .commit_valid_o      (commit_valid),
    .commit_tag_o        (commit_tag),
    .commit_pc_o         (commit_pc),
    .commit_rd_o         (commit_rd),
    .commit_we_o         (commit_we),
    .commit_value_o      (commit_value),
    .commit_is_store_o   (commit_is_store),
    .commit_is_halt_o    (commit_is_halt),
    .commit_is_ctrl_o    (commit_is_ctrl),
    .commit_mispredict_o (commit_mispredict),
    .flush_o             (flush),
    .flush_pc_o          (flush_pc),
    .halted_o            (halted),
    .ou_valid_o          (ou_valid),
    .ou_tag_o            (ou_tag)
  );

  // ---------------------------------------------------------------------------
  // Reservation stations and functional units
  // ---------------------------------------------------------------------------
  reservation_station #(.DEPTH(RS_ALU_DEPTH), .IN_ORDER(IN_ORDER_ISSUE)) u_rs_alu (
    .clk, .rst,
    .flush_i       (flush),
    .disp_i        (disp_alu),
    .disp_entry_i  (disp_rs_entry),
    .full_o        (rs_alu_full),
    .cdb_i         (cdb),
    .rob_head_i    (rob_head),
    .ou_valid_i    (ou_valid),
    .ou_tag_i      (ou_tag),
    .fu_ready_i    (alu_ready),
    .issue_o       (alu_issue),
    .issue_entry_o (alu_in)
  );

  reservation_station #(.DEPTH(RS_MUL_DEPTH), .IN_ORDER(IN_ORDER_ISSUE)) u_rs_mul (
    .clk, .rst,
    .flush_i       (flush),
    .disp_i        (disp_mul),
    .disp_entry_i  (disp_rs_entry),
    .full_o        (rs_mul_full),
    .cdb_i         (cdb),
    .rob_head_i    (rob_head),
    .ou_valid_i    (ou_valid),
    .ou_tag_i      (ou_tag),
    .fu_ready_i    (mul_ready),
    .issue_o       (mul_issue),
    .issue_entry_o (mul_in)
  );

  alu_unit u_alu (
    .clk, .rst,
    .flush_i (flush),
    .issue_i (alu_issue),
    .in_i    (alu_in),
    .ready_o (alu_ready),
    .req_o   (alu_req),
    .out_o   (alu_out),
    .grant_i (alu_grant)
  );

  mul_unit #(.LATENCY(MUL_LATENCY)) u_mul (
    .clk, .rst,
    .flush_i (flush),
    .issue_i (mul_issue),
    .in_i    (mul_in),
    .ready_o (mul_ready),
    .req_o   (mul_req),
    .out_o   (mul_out),
    .grant_i (mul_grant)
  );

  lsq #(.DEPTH(LSQ_DEPTH), .IN_ORDER(IN_ORDER_ISSUE)) u_lsq (
    .clk, .rst,
    .flush_i            (flush),
    .disp_i             (disp_lsq),
    .disp_entry_i       (disp_lsq_entry),
    .full_o             (lsq_full),
    .cdb_i              (cdb),
    .ou_valid_i         (ou_valid),
    .ou_tag_i           (ou_tag),
    .st_ready_o         (st_ready),
    .st_ready_tag_o     (st_ready_tag),
    .ld_issue_o         (ld_issue),
    .ld_issue_tag_o     (ld_issue_tag),
    .commit_store_req_i (commit_store_req),
    .rob_head_tag_i     (rob_head),
    .store_done_o       (store_done),
    .store_addr_o       (st_addr),
    .store_data_o       (st_data),
    .dc_req_valid_o     (dc_req_valid_o),
    .dc_req_ready_i     (dc_req_ready_i),
    .dc_req_we_o        (dc_req_we_o),
    .dc_req_addr_o      (dc_req_addr_o),
    .dc_req_wdata_o     (dc_req_wdata_o),
    .dc_resp_valid_i    (dc_resp_valid_i),
    .dc_resp_rdata_i    (dc_resp_rdata_i),
    .req_o              (lsu_req),
    .out_o              (lsu_out),
    .grant_i            (lsu_grant)
  );

  cdb_arbiter u_cdb (
    .lsu_req_i   (lsu_req),
    .lsu_i       (lsu_out),
    .mul_req_i   (mul_req),
    .mul_i       (mul_out),
    .alu_req_i   (alu_req),
    .alu_i       (alu_out),
    .lsu_grant_o (lsu_grant),
    .mul_grant_o (mul_grant),
    .alu_grant_o (alu_grant),
    .cdb_o       (cdb)
  );

  // ---------------------------------------------------------------------------
  // Outputs
  // ---------------------------------------------------------------------------
  assign halted_o          = halted;
  assign commit_valid_o    = commit_valid;
  assign commit_pc_o       = commit_pc;
  assign commit_we_o       = commit_we;
  assign commit_rd_o       = commit_rd;
  assign commit_value_o    = commit_value;
  assign commit_is_store_o = commit_is_store;
  assign commit_st_addr_o  = st_addr;
  assign commit_st_data_o  = st_data;
  assign commit_is_halt_o  = commit_is_halt;

  // ---------------------------------------------------------------------------
  // Performance counters
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      perf_cycles_o        <= '0;
      perf_instret_o       <= '0;
      perf_branches_o      <= '0;
      perf_mispredicts_o   <= '0;
      perf_loads_o         <= '0;
      perf_stores_o        <= '0;
      perf_stall_rob_o     <= '0;
      perf_stall_rs_o      <= '0;
      perf_stall_lsq_o     <= '0;
      perf_cdb_conflicts_o <= '0;
    end else if (!halted) begin
      perf_cycles_o <= perf_cycles_o + 1;
      if (commit_valid)                      perf_instret_o     <= perf_instret_o + 1;
      if (commit_valid && commit_is_ctrl)    perf_branches_o    <= perf_branches_o + 1;
      if (commit_valid && commit_mispredict) perf_mispredicts_o <= perf_mispredicts_o + 1;
      if (ld_issue)                          perf_loads_o       <= perf_loads_o + 1;
      if (commit_valid && commit_is_store)   perf_stores_o      <= perf_stores_o + 1;
      if (stall_rob)                         perf_stall_rob_o   <= perf_stall_rob_o + 1;
      if (stall_rs)                          perf_stall_rs_o    <= perf_stall_rs_o + 1;
      if (stall_lsq)                         perf_stall_lsq_o   <= perf_stall_lsq_o + 1;
      if ((alu_req && !alu_grant) || (mul_req && !mul_grant))
        perf_cdb_conflicts_o <= perf_cdb_conflicts_o + 1;
    end
  end

endmodule
