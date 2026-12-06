// =============================================================================
// reservation_station.sv
// Generic reservation station (used for the ALU and the multiplier).
//   * Operands are captured by value or by ROB tag at dispatch
//   * Waiting operands snoop the CDB; wakeup and select happen in the same
//     cycle (CDB bypass) so dependent single-cycle ops can issue back-to-back
//   * Oldest-ready-first select, age computed relative to the ROB head
//   * IN_ORDER=1 restricts issue to the globally oldest un-issued instruction
//     (used to build an in-order-issue baseline for comparison)
// =============================================================================
module reservation_station
  import core_pkg::*;
#(
  parameter int DEPTH    = 4,
  parameter bit IN_ORDER = 1'b0
)(
  input  logic      clk,
  input  logic      rst,
  input  logic      flush_i,
  // Dispatch
  input  logic      disp_i,
  input  rs_entry_t disp_entry_i,
  output logic      full_o,
  // Wakeup
  input  cdb_t      cdb_i,
  // Age / ordering information
  input  rob_tag_t  rob_head_i,
  input  logic      ou_valid_i,
  input  rob_tag_t  ou_tag_i,
  // Issue
  input  logic      fu_ready_i,
  output logic      issue_o,
  output rs_entry_t issue_entry_o
);

  localparam int IDX_W = (DEPTH > 1) ? $clog2(DEPTH) : 1;

  rs_entry_t ent_q [DEPTH];
  rs_entry_t eff   [DEPTH];   // entries with this cycle's CDB wakeup applied

  logic [IDX_W-1:0] sel_idx, free_idx;
  logic             found;
  rob_tag_t         best_age;

  // Wakeup view
  always_comb begin
    for (int i = 0; i < DEPTH; i++) begin
      eff[i]   = ent_q[i];
      eff[i].a = wakeup(ent_q[i].a, cdb_i);
      eff[i].b = wakeup(ent_q[i].b, cdb_i);
    end
  end

  // Select: oldest ready entry
  always_comb begin
    found    = 1'b0;
    sel_idx  = '0;
    best_age = '1;
    for (int i = 0; i < DEPTH; i++) begin
      rob_tag_t age;
      logic     eligible;
      age      = eff[i].tag - rob_head_i;
      eligible = eff[i].valid && eff[i].a.rdy && eff[i].b.rdy &&
                 (!IN_ORDER || (ou_valid_i && (eff[i].tag == ou_tag_i)));
      if (eligible && (!found || (age < best_age))) begin
        found    = 1'b1;
        sel_idx  = IDX_W'(i);
        best_age = age;
      end
    end
  end

  assign issue_o       = found && fu_ready_i;
  assign issue_entry_o = eff[sel_idx];

  // Free slot
  always_comb begin
    full_o   = 1'b1;
    free_idx = '0;
    for (int i = DEPTH - 1; i >= 0; i--) begin
      if (!ent_q[i].valid) begin
        full_o   = 1'b0;
        free_idx = IDX_W'(i);
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst || flush_i) begin
      for (int i = 0; i < DEPTH; i++) ent_q[i] <= '0;
    end else begin
      for (int i = 0; i < DEPTH; i++) begin
        if (ent_q[i].valid) ent_q[i] <= eff[i];
      end
      if (issue_o) ent_q[sel_idx].valid <= 1'b0;
      if (disp_i) begin
        ent_q[free_idx]       <= disp_entry_i;
        ent_q[free_idx].valid <= 1'b1;
      end
    end
  end

endmodule
