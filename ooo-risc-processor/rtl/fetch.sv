// =============================================================================
// fetch.sv
// Instruction fetch with static branch prediction and IF/ID pipeline register.
//   * 1 instruction per cycle from a single-cycle instruction ROM
//   * Pre-decode: JAL always predicted taken; conditional branches use
//     BTFN (backward-taken / forward-not-taken); JALR predicted fall-through
//   * Fetch stops after an ECALL (halt) until a redirect
// =============================================================================
module fetch
  import core_pkg::*;
#(
  parameter int IMEM_WORDS = 4096
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        stall_i,        // IF/ID occupied and not consumed
  input  logic        redirect_i,     // mispredict flush from commit
  input  word_t       redirect_pc_i,
  output logic        id_valid_o,
  output word_t       id_pc_o,
  output logic [31:0] id_instr_o,
  output logic        id_pred_taken_o
);

  localparam int IDX_W = $clog2(IMEM_WORDS);

  logic [31:0] imem [IMEM_WORDS];

  // Instruction memory image is loaded from +IMEM=<file.hex>
  initial begin
    string imem_file;
    for (int i = 0; i < IMEM_WORDS; i++) imem[i] = 32'h0000_0013; // NOP
    if ($value$plusargs("IMEM=%s", imem_file)) begin
      $readmemh(imem_file, imem);
    end
  end

  word_t       pc_q;
  logic        stopped_q;
  logic [31:0] instr;
  logic [6:0]  opcode;
  word_t       imm_b, imm_j, next_pc;
  logic        is_jal, is_br, is_sys, pred_taken;

  assign instr  = imem[pc_q[IDX_W+1:2]];
  assign opcode = instr[6:0];
  assign imm_b  = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  assign imm_j  = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};
  assign is_jal = (opcode == 7'b1101111);
  assign is_br  = (opcode == 7'b1100011);
  assign is_sys = (opcode == 7'b1110011);

  assign pred_taken = is_jal | (is_br & imm_b[31]);
  assign next_pc    = pred_taken ? (pc_q + (is_jal ? imm_j : imm_b)) : (pc_q + 32'd4);

  always_ff @(posedge clk) begin
    if (rst) begin
      pc_q            <= '0;
      stopped_q       <= 1'b0;
      id_valid_o      <= 1'b0;
      id_pc_o         <= '0;
      id_instr_o      <= '0;
      id_pred_taken_o <= 1'b0;
    end else if (redirect_i) begin
      pc_q       <= redirect_pc_i;
      stopped_q  <= 1'b0;
      id_valid_o <= 1'b0;
    end else if (!stall_i) begin
      if (!stopped_q) begin
        id_valid_o      <= 1'b1;
        id_pc_o         <= pc_q;
        id_instr_o      <= instr;
        id_pred_taken_o <= pred_taken;
        pc_q            <= next_pc;
        if (is_sys) stopped_q <= 1'b1;
      end else begin
        id_valid_o <= 1'b0;
      end
    end
  end

endmodule
