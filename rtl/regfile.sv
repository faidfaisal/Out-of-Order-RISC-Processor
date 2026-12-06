// =============================================================================
// regfile.sv
// Architectural register file (committed state). Written only at retirement.
// =============================================================================
module regfile
  import core_pkg::*;
(
  input  logic     clk,
  input  logic     rst,
  input  logic     we_i,
  input  reg_idx_t waddr_i,
  input  word_t    wdata_i,
  input  reg_idx_t raddr_a_i,
  output word_t    rdata_a_o,
  input  reg_idx_t raddr_b_i,
  output word_t    rdata_b_o
);

  word_t regs [NUM_REGS];

  assign rdata_a_o = (raddr_a_i == '0) ? '0 : regs[raddr_a_i];
  assign rdata_b_o = (raddr_b_i == '0) ? '0 : regs[raddr_b_i];

  always_ff @(posedge clk) begin
    if (rst) begin
      for (int i = 0; i < NUM_REGS; i++) regs[i] <= '0;
    end else if (we_i && (waddr_i != '0)) begin
      regs[waddr_i] <= wdata_i;
    end
  end

endmodule
