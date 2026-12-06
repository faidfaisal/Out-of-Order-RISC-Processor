// =============================================================================
// mul_unit.sv
// Multi-cycle (non-pipelined) RV32M multiplier: MUL, MULH, MULHSU, MULHU.
// LATENCY cycles from issue to result-ready; result waits in an output
// register for a CDB grant.
// =============================================================================
module mul_unit
  import core_pkg::*;
#(
  parameter int LATENCY = 4
)(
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

  localparam int CNT_W = (LATENCY > 1) ? $clog2(LATENCY) : 1;

  logic             busy_q;
  logic [CNT_W-1:0] cnt_q;
  op_e              op_q;
  word_t            a_q, b_q;
  rob_tag_t         tag_q;
  cdb_t             out_q;

  logic signed [65:0] prod;
  word_t              result;

  // 33x33 signed multiply covers all signed/unsigned combinations
  always_comb begin
    logic signed [32:0] sa, sb;
    sa = (op_q == OP_MULHU)                       ? {1'b0, a_q} : {a_q[31], a_q};
    sb = (op_q == OP_MULHU || op_q == OP_MULHSU)  ? {1'b0, b_q} : {b_q[31], b_q};
    prod = sa * sb;
    unique case (op_q)
      OP_MUL:  result = prod[31:0];
      default: result = prod[63:32];
    endcase
  end

  assign ready_o = !busy_q && (!out_q.valid || grant_i);
  assign req_o   = out_q.valid;
  assign out_o   = out_q;

  always_ff @(posedge clk) begin
    if (rst || flush_i) begin
      busy_q <= 1'b0;
      cnt_q  <= '0;
      out_q  <= '0;
    end else begin
      if (out_q.valid && grant_i) out_q.valid <= 1'b0;

      if (busy_q) begin
        if (cnt_q == '0) begin
          busy_q            <= 1'b0;
          out_q.valid       <= 1'b1;
          out_q.tag         <= tag_q;
          out_q.value       <= result;
          out_q.mispredict  <= 1'b0;
          out_q.redirect_pc <= '0;
        end else begin
          cnt_q <= cnt_q - 1'b1;
        end
      end

      if (issue_i) begin
        busy_q <= 1'b1;
        cnt_q  <= CNT_W'(LATENCY - 1);
        op_q   <= in_i.op;
        a_q    <= in_i.a.val;
        b_q    <= in_i.b.val;
        tag_q  <= in_i.tag;
      end
    end
  end

endmodule
