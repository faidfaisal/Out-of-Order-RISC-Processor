// =============================================================================
// rat.sv
// Register Alias Table (rename map). For every architectural register it
// records whether the newest value is still in flight and, if so, the ROB
// entry that will produce it. Speculative mappings are discarded on flush;
// because recovery happens at commit, the architectural register file then
// holds exactly the correct state.
// =============================================================================
module rat
  import core_pkg::*;
(
  input  logic     clk,
  input  logic     rst,
  input  logic     flush_i,
  // Rename lookups
  input  reg_idx_t rs1_i,
  input  reg_idx_t rs2_i,
  output logic     rs1_busy_o,
  output rob_tag_t rs1_tag_o,
  output logic     rs2_busy_o,
  output rob_tag_t rs2_tag_o,
  // New mapping from dispatch
  input  logic     disp_we_i,
  input  reg_idx_t disp_rd_i,
  input  rob_tag_t disp_tag_i,
  // Retirement
  input  logic     commit_we_i,
  input  reg_idx_t commit_rd_i,
  input  rob_tag_t commit_tag_i
);

  logic     busy_q [NUM_REGS];
  rob_tag_t tag_q  [NUM_REGS];

  assign rs1_busy_o = busy_q[rs1_i];
  assign rs1_tag_o  = tag_q[rs1_i];
  assign rs2_busy_o = busy_q[rs2_i];
  assign rs2_tag_o  = tag_q[rs2_i];

  always_ff @(posedge clk) begin
    if (rst || flush_i) begin
      for (int i = 0; i < NUM_REGS; i++) begin
        busy_q[i] <= 1'b0;
        tag_q[i]  <= '0;
      end
    end else begin
      // Clear mapping when its producer retires (only if not re-renamed since)
      if (commit_we_i && busy_q[commit_rd_i] && (tag_q[commit_rd_i] == commit_tag_i))
        busy_q[commit_rd_i] <= 1'b0;
      // A same-cycle dispatch to the same register takes priority
      if (disp_we_i) begin
        busy_q[disp_rd_i] <= 1'b1;
        tag_q[disp_rd_i]  <= disp_tag_i;
      end
    end
  end

endmodule
