// =============================================================================
// rob.sv
// Reorder buffer. Circular queue allocated in program order at dispatch,
// completed out of order from the CDB, retired in order at the head.
//   * Holds speculative results (ROB-based renaming: tag = ROB index)
//   * Precise recovery: a mispredicted control instruction flushes the whole
//     machine when it reaches the head and redirects fetch
//   * Stores perform their cache write at the head (handshake with the LSQ)
//   * Tracks per-entry "issued" bits to support an in-order-issue baseline
// =============================================================================
module rob
  import core_pkg::*;
(
  input  logic       clk,
  input  logic       rst,
  // Allocation (dispatch)
  input  logic       alloc_i,
  input  rob_alloc_t alloc_data_i,
  output rob_tag_t   tail_tag_o,
  output logic       full_o,
  output rob_tag_t   head_tag_o,
  // Operand read ports used by rename
  input  rob_tag_t   rd_tag_a_i,
  output logic       rd_done_a_o,
  output word_t      rd_val_a_o,
  input  rob_tag_t   rd_tag_b_i,
  output logic       rd_done_b_o,
  output word_t      rd_val_b_o,
  // Issue notifications (for oldest-unissued tracking)
  input  logic       iss_alu_i,
  input  rob_tag_t   iss_alu_tag_i,
  input  logic       iss_mul_i,
  input  rob_tag_t   iss_mul_tag_i,
  input  logic       iss_lsu_i,
  input  rob_tag_t   iss_lsu_tag_i,
  // Completion
  input  cdb_t       cdb_i,
  input  logic       st_ready_i,      // store address+data known
  input  rob_tag_t   st_ready_tag_i,
  // Store retirement handshake
  output logic       commit_store_req_o,
  input  logic       store_done_i,
  // Retirement outputs
  output logic       commit_valid_o,
  output rob_tag_t   commit_tag_o,
  output word_t      commit_pc_o,
  output reg_idx_t   commit_rd_o,
  output logic       commit_we_o,
  output word_t      commit_value_o,
  output logic       commit_is_store_o,
  output logic       commit_is_halt_o,
  output logic       commit_is_ctrl_o,
  output logic       commit_mispredict_o,
  // Recovery
  output logic       flush_o,
  output word_t      flush_pc_o,
  output logic       halted_o,
  // Oldest instruction that has not issued yet
  output logic       ou_valid_o,
  output rob_tag_t   ou_tag_o
);

  logic     valid_q    [ROB_DEPTH];
  logic     done_q     [ROB_DEPTH];
  logic     issued_q   [ROB_DEPTH];
  word_t    pc_q       [ROB_DEPTH];
  reg_idx_t rd_q       [ROB_DEPTH];
  logic     wr_q       [ROB_DEPTH];
  word_t    value_q    [ROB_DEPTH];
  logic     store_q    [ROB_DEPTH];
  logic     halt_q     [ROB_DEPTH];
  logic     ctrl_q     [ROB_DEPTH];
  logic     mispred_q  [ROB_DEPTH];
  word_t    redirect_q [ROB_DEPTH];

  rob_tag_t        head_q, tail_q;
  logic [ROB_W:0]  count_q;
  logic            halted_q;
  logic            head_ready;

  assign tail_tag_o = tail_q;
  assign head_tag_o = head_q;
  assign full_o     = (count_q == (ROB_W+1)'(ROB_DEPTH));
  assign halted_o   = halted_q;

  assign rd_done_a_o = done_q[rd_tag_a_i];
  assign rd_val_a_o  = value_q[rd_tag_a_i];
  assign rd_done_b_o = done_q[rd_tag_b_i];
  assign rd_val_b_o  = value_q[rd_tag_b_i];

  // ---------------------------------------------------------------------------
  // Retirement
  // ---------------------------------------------------------------------------
  assign head_ready         = valid_q[head_q] && done_q[head_q] && !halted_q;
  assign commit_store_req_o = head_ready && store_q[head_q];
  assign commit_valid_o     = head_ready && (!store_q[head_q] || store_done_i);

  assign commit_tag_o        = head_q;
  assign commit_pc_o         = pc_q[head_q];
  assign commit_rd_o         = rd_q[head_q];
  assign commit_we_o         = wr_q[head_q];
  assign commit_value_o      = value_q[head_q];
  assign commit_is_store_o   = store_q[head_q];
  assign commit_is_halt_o    = halt_q[head_q];
  assign commit_is_ctrl_o    = ctrl_q[head_q];
  assign commit_mispredict_o = mispred_q[head_q];

  assign flush_o    = commit_valid_o && mispred_q[head_q];
  assign flush_pc_o = redirect_q[head_q];

  // ---------------------------------------------------------------------------
  // Oldest un-issued entry (used only by the in-order-issue configuration)
  // ---------------------------------------------------------------------------
  always_comb begin
    ou_valid_o = 1'b0;
    ou_tag_o   = head_q;
    for (int i = ROB_DEPTH - 1; i >= 0; i--) begin
      rob_tag_t idx;
      idx = head_q + rob_tag_t'(i);
      if (valid_q[idx] && !issued_q[idx]) begin
        ou_valid_o = 1'b1;
        ou_tag_o   = idx;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // State update
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst || flush_o) begin
      for (int i = 0; i < ROB_DEPTH; i++) begin
        valid_q[i]  <= 1'b0;
        done_q[i]   <= 1'b0;
        issued_q[i] <= 1'b0;
      end
      head_q  <= '0;
      tail_q  <= '0;
      count_q <= '0;
      if (rst) halted_q <= 1'b0;
    end else begin
      // Allocate at tail
      if (alloc_i) begin
        valid_q[tail_q]    <= 1'b1;
        done_q[tail_q]     <= alloc_data_i.done;
        issued_q[tail_q]   <= alloc_data_i.done;
        pc_q[tail_q]       <= alloc_data_i.pc;
        rd_q[tail_q]       <= alloc_data_i.rd;
        wr_q[tail_q]       <= alloc_data_i.writes_rd;
        value_q[tail_q]    <= '0;
        store_q[tail_q]    <= alloc_data_i.is_store;
        halt_q[tail_q]     <= alloc_data_i.is_halt;
        ctrl_q[tail_q]     <= alloc_data_i.is_ctrl;
        mispred_q[tail_q]  <= 1'b0;
        redirect_q[tail_q] <= '0;
        tail_q             <= tail_q + 1'b1;
      end

      // Issue bookkeeping
      if (iss_alu_i) issued_q[iss_alu_tag_i] <= 1'b1;
      if (iss_mul_i) issued_q[iss_mul_tag_i] <= 1'b1;
      if (iss_lsu_i) issued_q[iss_lsu_tag_i] <= 1'b1;

      // Writeback from the CDB
      if (cdb_i.valid) begin
        done_q[cdb_i.tag]     <= 1'b1;
        issued_q[cdb_i.tag]   <= 1'b1;
        value_q[cdb_i.tag]    <= cdb_i.value;
        mispred_q[cdb_i.tag]  <= cdb_i.mispredict;
        redirect_q[cdb_i.tag] <= cdb_i.redirect_pc;
      end

      // Stores become "done" once address and data are known
      if (st_ready_i) begin
        done_q[st_ready_tag_i]   <= 1'b1;
        issued_q[st_ready_tag_i] <= 1'b1;
      end

      // Retire at head
      if (commit_valid_o) begin
        valid_q[head_q] <= 1'b0;
        head_q          <= head_q + 1'b1;
        if (halt_q[head_q]) halted_q <= 1'b1;
      end

      count_q <= count_q + {{ROB_W{1'b0}}, alloc_i} - {{ROB_W{1'b0}}, commit_valid_o};
    end
  end

endmodule
