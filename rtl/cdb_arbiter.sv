// =============================================================================
// cdb_arbiter.sv
// Single common data bus shared by three producers.
// Fixed priority: LSU (loads) > MUL (long latency) > ALU.
// Losers keep their result in their output register and retry next cycle.
// =============================================================================
module cdb_arbiter
  import core_pkg::*;
(
  input  logic lsu_req_i,
  input  cdb_t lsu_i,
  input  logic mul_req_i,
  input  cdb_t mul_i,
  input  logic alu_req_i,
  input  cdb_t alu_i,
  output logic lsu_grant_o,
  output logic mul_grant_o,
  output logic alu_grant_o,
  output cdb_t cdb_o
);

  assign lsu_grant_o = lsu_req_i;
  assign mul_grant_o = mul_req_i && !lsu_req_i;
  assign alu_grant_o = alu_req_i && !lsu_req_i && !mul_req_i;

  always_comb begin
    if      (lsu_grant_o) cdb_o = lsu_i;
    else if (mul_grant_o) cdb_o = mul_i;
    else if (alu_grant_o) cdb_o = alu_i;
    else                  cdb_o = '0;
  end

endmodule
