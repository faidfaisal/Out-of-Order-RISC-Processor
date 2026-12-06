// =============================================================================
// decoder.sv
// Combinational RV32IM-subset decoder -> micro-op.
//   Supported: LUI AUIPC JAL JALR BEQ BNE BLT BGE BLTU BGEU LW SW
//              ADDI SLTI SLTIU XORI ORI ANDI SLLI SRLI SRAI
//              ADD SUB SLL SLT SLTU XOR SRL SRA OR AND
//              MUL MULH MULHSU MULHU, ECALL/EBREAK (halt)
//   Anything else decodes to a NOP (allocates a ROB entry, writes nothing).
// =============================================================================
module decoder
  import core_pkg::*;
(
  input  logic        valid_i,
  input  word_t       pc_i,
  input  logic [31:0] instr_i,
  input  logic        pred_taken_i,
  output uop_t        uop_o
);

  logic [6:0] opcode;
  logic [2:0] funct3;
  logic [6:0] funct7;
  word_t imm_i, imm_s, imm_b, imm_u, imm_j;

  assign opcode = instr_i[6:0];
  assign funct3 = instr_i[14:12];
  assign funct7 = instr_i[31:25];

  assign imm_i = {{20{instr_i[31]}}, instr_i[31:20]};
  assign imm_s = {{20{instr_i[31]}}, instr_i[31:25], instr_i[11:7]};
  assign imm_b = {{19{instr_i[31]}}, instr_i[31], instr_i[7], instr_i[30:25], instr_i[11:8], 1'b0};
  assign imm_u = {instr_i[31:12], 12'b0};
  assign imm_j = {{11{instr_i[31]}}, instr_i[31], instr_i[19:12], instr_i[20], instr_i[30:21], 1'b0};

  always_comb begin
    uop_o            = '0;
    uop_o.valid      = valid_i;
    uop_o.pc         = pc_i;
    uop_o.rs1        = instr_i[19:15];
    uop_o.rs2        = instr_i[24:20];
    uop_o.rd         = instr_i[11:7];
    uop_o.pred_taken = pred_taken_i;
    uop_o.fu         = FU_ALU;
    uop_o.op         = OP_ADD;          // default NOP = add x0, x0, x0

    unique case (opcode)
      7'b0110111: begin // LUI
        uop_o.src2_imm  = 1'b1;
        uop_o.imm       = imm_u;
        uop_o.writes_rd = 1'b1;
      end
      7'b0010111: begin // AUIPC
        uop_o.src1_pc   = 1'b1;
        uop_o.src2_imm  = 1'b1;
        uop_o.imm       = imm_u;
        uop_o.writes_rd = 1'b1;
      end
      7'b1101111: begin // JAL
        uop_o.op        = OP_JAL;
        uop_o.is_ctrl   = 1'b1;
        uop_o.imm       = imm_j;
        uop_o.writes_rd = 1'b1;
      end
      7'b1100111: begin // JALR
        uop_o.op        = OP_JALR;
        uop_o.is_ctrl   = 1'b1;
        uop_o.use_rs1   = 1'b1;
        uop_o.src2_imm  = 1'b1;
        uop_o.imm       = imm_i;
        uop_o.writes_rd = 1'b1;
      end
      7'b1100011: begin // BRANCH
        uop_o.is_ctrl = 1'b1;
        uop_o.use_rs1 = 1'b1;
        uop_o.use_rs2 = 1'b1;
        uop_o.imm     = imm_b;
        unique case (funct3)
          3'b000:  uop_o.op = OP_BEQ;
          3'b001:  uop_o.op = OP_BNE;
          3'b100:  uop_o.op = OP_BLT;
          3'b101:  uop_o.op = OP_BGE;
          3'b110:  uop_o.op = OP_BLTU;
          3'b111:  uop_o.op = OP_BGEU;
          default: begin uop_o.op = OP_ADD; uop_o.is_ctrl = 1'b0;
                         uop_o.use_rs1 = 1'b0; uop_o.use_rs2 = 1'b0; end
        endcase
      end
      7'b0000011: begin // LOAD (LW)
        if (funct3 == 3'b010) begin
          uop_o.fu        = FU_LSU;
          uop_o.is_load   = 1'b1;
          uop_o.use_rs1   = 1'b1;
          uop_o.imm       = imm_i;
          uop_o.writes_rd = 1'b1;
        end
      end
      7'b0100011: begin // STORE (SW)
        if (funct3 == 3'b010) begin
          uop_o.fu       = FU_LSU;
          uop_o.is_store = 1'b1;
          uop_o.use_rs1  = 1'b1;
          uop_o.use_rs2  = 1'b1;
          uop_o.imm      = imm_s;
        end
      end
      7'b0010011: begin // OP-IMM
        uop_o.use_rs1   = 1'b1;
        uop_o.src2_imm  = 1'b1;
        uop_o.imm       = imm_i;
        uop_o.writes_rd = 1'b1;
        unique case (funct3)
          3'b000: uop_o.op = OP_ADD;
          3'b010: uop_o.op = OP_SLT;
          3'b011: uop_o.op = OP_SLTU;
          3'b100: uop_o.op = OP_XOR;
          3'b110: uop_o.op = OP_OR;
          3'b111: uop_o.op = OP_AND;
          3'b001: uop_o.op = OP_SLL;
          3'b101: uop_o.op = funct7[5] ? OP_SRA : OP_SRL;
          default: uop_o.op = OP_ADD;
        endcase
      end
      7'b0110011: begin // OP
        uop_o.use_rs1   = 1'b1;
        uop_o.use_rs2   = 1'b1;
        uop_o.writes_rd = 1'b1;
        if (funct7 == 7'b0000001) begin
          // RV32M multiply (divide not implemented -> NOP)
          uop_o.fu = FU_MUL;
          unique case (funct3)
            3'b000: uop_o.op = OP_MUL;
            3'b001: uop_o.op = OP_MULH;
            3'b010: uop_o.op = OP_MULHSU;
            3'b011: uop_o.op = OP_MULHU;
            default: begin
              uop_o.fu = FU_ALU; uop_o.op = OP_ADD;
              uop_o.use_rs1 = 1'b0; uop_o.use_rs2 = 1'b0; uop_o.writes_rd = 1'b0;
            end
          endcase
        end else begin
          unique case (funct3)
            3'b000: uop_o.op = funct7[5] ? OP_SUB : OP_ADD;
            3'b001: uop_o.op = OP_SLL;
            3'b010: uop_o.op = OP_SLT;
            3'b011: uop_o.op = OP_SLTU;
            3'b100: uop_o.op = OP_XOR;
            3'b101: uop_o.op = funct7[5] ? OP_SRA : OP_SRL;
            3'b110: uop_o.op = OP_OR;
            3'b111: uop_o.op = OP_AND;
            default: uop_o.op = OP_ADD;
          endcase
        end
      end
      7'b1110011: begin // SYSTEM: ECALL / EBREAK -> halt
        uop_o.fu      = FU_NONE;
        uop_o.is_halt = 1'b1;
      end
      default: ; // NOP
    endcase

    // Writes to x0 are discarded at rename time
    if (uop_o.rd == 5'd0) uop_o.writes_rd = 1'b0;
  end

endmodule
