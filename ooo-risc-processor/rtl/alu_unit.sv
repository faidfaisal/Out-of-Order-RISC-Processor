// =============================================================================
// alu_unit.sv
// Single-cycle integer ALU with branch resolution. The result is held in an
// output register until the CDB arbiter grants it.
// =============================================================================
module alu_unit
  import core_pkg::*;
(
  input  logic      clk,
  input  logic      rst,
  input  logic      flush_i,
  input  logic      issue_i,
  input  rs_entry_t in_i,
  output logic      ready_o,
  output logic      req_o,
  output cdb_t      out_o,
  input  logic      grant_i
);

  word_t a, b, result, target, pc_plus4;
  logic  taken, is_ctrl, mispredict;
  cdb_t  out_q;

  assign a        = in_i.a.val;
  assign b        = in_i.b.val;
  assign pc_plus4 = in_i.pc + 32'd4;

  always_comb begin
    result  = '0;
    taken   = 1'b0;
    is_ctrl = 1'b0;
    target  = in_i.pc + in_i.imm;
    unique case (in_i.op)
      OP_ADD:  result = a + b;
      OP_SUB:  result = a - b;
      OP_SLL:  result = a << b[4:0];
      OP_SLT:  result = {31'b0, $signed(a) < $signed(b)};
      OP_SLTU: result = {31'b0, a < b};
      OP_XOR:  result = a ^ b;
      OP_SRL:  result = a >> b[4:0];
      OP_SRA:  result = word_t'($signed(a) >>> b[4:0]);
      OP_OR:   result = a | b;
      OP_AND:  result = a & b;
      OP_BEQ:  begin is_ctrl = 1'b1; taken = (a == b); end
      OP_BNE:  begin is_ctrl = 1'b1; taken = (a != b); end
      OP_BLT:  begin is_ctrl = 1'b1; taken = ($signed(a) <  $signed(b)); end
      OP_BGE:  begin is_ctrl = 1'b1; taken = ($signed(a) >= $signed(b)); end
      OP_BLTU: begin is_ctrl = 1'b1; taken = (a <  b); end
      OP_BGEU: begin is_ctrl = 1'b1; taken = (a >= b); end
      OP_JAL:  begin is_ctrl = 1'b1; taken = 1'b1; result = pc_plus4; end
      OP_JALR: begin is_ctrl = 1'b1; taken = 1'b1; result = pc_plus4;
                     target = (a + b) & ~32'd1; end
      default: result = '0;
    endcase
    mispredict = is_ctrl && (taken != in_i.pred_taken);
  end

  assign ready_o = !out_q.valid || grant_i;
  assign req_o   = out_q.valid;
  assign out_o   = out_q;

  always_ff @(posedge clk) begin
    if (rst || flush_i) begin
      out_q <= '0;
    end else if (issue_i) begin
      out_q.valid       <= 1'b1;
      out_q.tag         <= in_i.tag;
      out_q.value       <= result;
      out_q.mispredict  <= mispredict;
      out_q.redirect_pc <= taken ? target : pc_plus4;
    end else if (grant_i) begin
      out_q.valid <= 1'b0;
    end
  end

endmodule
