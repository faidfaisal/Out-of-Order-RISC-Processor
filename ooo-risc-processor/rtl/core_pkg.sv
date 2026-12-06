// =============================================================================
// core_pkg.sv
// Shared parameters, types and structs for the out-of-order RISC core.
// =============================================================================
package core_pkg;

  // ---------------------------------------------------------------------------
  // Global parameters
  // ---------------------------------------------------------------------------
  localparam int XLEN      = 32;
  localparam int NUM_REGS  = 32;
  localparam int ROB_DEPTH = 16;                 // reorder buffer entries
  localparam int ROB_W     = $clog2(ROB_DEPTH);  // ROB tag width

  typedef logic [XLEN-1:0]  word_t;
  typedef logic [ROB_W-1:0] rob_tag_t;
  typedef logic [4:0]       reg_idx_t;

  // ---------------------------------------------------------------------------
  // Functional unit classes
  // ---------------------------------------------------------------------------
  typedef enum logic [1:0] {
    FU_ALU  = 2'd0,   // integer ALU + branch resolution (1 cycle)
    FU_MUL  = 2'd1,   // multiplier (multi-cycle)
    FU_LSU  = 2'd2,   // load/store unit
    FU_NONE = 2'd3    // no execution needed (ECALL / halt)
  } fu_e;

  // ---------------------------------------------------------------------------
  // Micro-operations
  // ---------------------------------------------------------------------------
  typedef enum logic [4:0] {
    OP_ADD,  OP_SUB,  OP_SLL,  OP_SLT,  OP_SLTU,
    OP_XOR,  OP_SRL,  OP_SRA,  OP_OR,   OP_AND,
    OP_BEQ,  OP_BNE,  OP_BLT,  OP_BGE,  OP_BLTU, OP_BGEU,
    OP_JAL,  OP_JALR,
    OP_MUL,  OP_MULH, OP_MULHSU, OP_MULHU
  } op_e;

  // Decoded instruction (output of the decoder, input to rename/dispatch)
  typedef struct packed {
    logic     valid;
    word_t    pc;
    fu_e      fu;
    op_e      op;
    logic     is_load;
    logic     is_store;
    logic     is_ctrl;      // branch / jal / jalr
    logic     is_halt;      // ECALL / EBREAK terminate simulation
    logic     use_rs1;      // operand A comes from rs1
    logic     use_rs2;      // operand B (or store data) comes from rs2
    logic     src1_pc;      // operand A = PC   (AUIPC)
    logic     src2_imm;     // operand B = imm  (I/U-type ALU ops, JALR)
    reg_idx_t rs1;
    reg_idx_t rs2;
    reg_idx_t rd;
    logic     writes_rd;    // rd != x0 and instruction writes a register
    word_t    imm;
    logic     pred_taken;   // front-end prediction (BTFN / JAL)
  } uop_t;

  // Renamed source operand: either a value or the ROB tag that will produce it
  typedef struct packed {
    logic     rdy;
    rob_tag_t tag;
    word_t    val;
  } opnd_t;

  // Reservation-station entry (ALU and MUL stations)
  typedef struct packed {
    logic     valid;
    rob_tag_t tag;          // destination ROB entry
    op_e      op;
    word_t    pc;
    word_t    imm;
    logic     pred_taken;
    opnd_t    a;
    opnd_t    b;
  } rs_entry_t;

  // Load/store queue entry
  typedef struct packed {
    logic     valid;
    logic     is_store;
    rob_tag_t tag;
    opnd_t    base;         // rs1
    opnd_t    data;         // rs2 (stores only)
    word_t    imm;
    logic     reported;     // store: "address+data ready" already sent to ROB
  } lsq_entry_t;

  // Common data bus packet
  typedef struct packed {
    logic     valid;
    rob_tag_t tag;
    word_t    value;
    logic     mispredict;   // control-flow instruction resolved against prediction
    word_t    redirect_pc;  // correct next PC when mispredict = 1
  } cdb_t;

  // ROB allocation request
  typedef struct packed {
    word_t    pc;
    reg_idx_t rd;
    logic     writes_rd;
    logic     is_store;
    logic     is_halt;
    logic     is_ctrl;
    logic     done;         // already complete at dispatch (halt)
  } rob_alloc_t;

  // Wake an operand if the CDB is broadcasting the tag it waits for
  function automatic opnd_t wakeup(input opnd_t o, input cdb_t c);
    opnd_t r;
    r = o;
    if (!o.rdy && c.valid && (c.tag == o.tag)) begin
      r.rdy = 1'b1;
      r.val = c.value;
    end
    return r;
  endfunction

endpackage
