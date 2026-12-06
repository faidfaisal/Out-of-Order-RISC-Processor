// =============================================================================
// lsq.sv
// Load/store queue + load/store unit.
//   * Entries are allocated in program order at dispatch and snoop the CDB
//     for their base address / store data
//   * Memory is accessed only from the queue head, so all older stores have
//     already retired when a load reads the cache (conservative memory
//     disambiguation: no store->load forwarding, no ordering violations)
//   * Loads execute speculatively; results are broadcast on the CDB
//   * Stores report "ready" to the ROB once address and data are known, and
//     write the cache only when they reach the ROB head (precise state)
//   * A load in flight during a flush is drained and its response discarded
// =============================================================================
module lsq
  import core_pkg::*;
#(
  parameter int DEPTH    = 8,
  parameter bit IN_ORDER = 1'b0
)(
  input  logic       clk,
  input  logic       rst,
  input  logic       flush_i,
  // Dispatch
  input  logic       disp_i,
  input  lsq_entry_t disp_entry_i,
  output logic       full_o,
  // Wakeup
  input  cdb_t       cdb_i,
  // Ordering
  input  logic       ou_valid_i,
  input  rob_tag_t   ou_tag_i,
  // ROB interface
  output logic       st_ready_o,
  output rob_tag_t   st_ready_tag_o,
  output logic       ld_issue_o,
  output rob_tag_t   ld_issue_tag_o,
  input  logic       commit_store_req_i,
  input  rob_tag_t   rob_head_tag_i,
  output logic       store_done_o,
  output word_t      store_addr_o,     // for commit trace
  output word_t      store_data_o,
  // Data cache
  output logic       dc_req_valid_o,
  input  logic       dc_req_ready_i,
  output logic       dc_req_we_o,
  output word_t      dc_req_addr_o,
  output word_t      dc_req_wdata_o,
  input  logic       dc_resp_valid_i,
  input  word_t      dc_resp_rdata_i,
  // CDB
  output logic       req_o,
  output cdb_t       out_o,
  input  logic       grant_i
);

  localparam int IDX_W = $clog2(DEPTH);

  typedef enum logic [1:0] {S_IDLE, S_LD_WAIT, S_ST_WAIT, S_DISCARD} state_e;

  lsq_entry_t       ent_q [DEPTH];
  lsq_entry_t       eff   [DEPTH];
  logic [IDX_W-1:0] head_q, tail_q;
  logic [IDX_W:0]   count_q;
  state_e           state_q;
  rob_tag_t         pend_tag_q;
  cdb_t             out_q;

  lsq_entry_t       h;
  word_t            h_addr;
  logic             pop;
  logic [IDX_W-1:0] st_idx;

  assign full_o = (count_q == (IDX_W+1)'(DEPTH));
  assign req_o  = out_q.valid;
  assign out_o  = out_q;

  // CDB wakeup view
  always_comb begin
    for (int i = 0; i < DEPTH; i++) begin
      eff[i]      = ent_q[i];
      eff[i].base = wakeup(ent_q[i].base, cdb_i);
      eff[i].data = wakeup(ent_q[i].data, cdb_i);
    end
  end

  assign h      = eff[head_q];
  assign h_addr = h.base.val + h.imm;

  assign store_addr_o = {h_addr[31:2], 2'b00};
  assign store_data_o = h.data.val;

  // Store-ready reporting: oldest store whose address and data are known
  always_comb begin
    st_ready_o     = 1'b0;
    st_idx         = '0;
    st_ready_tag_o = '0;
    for (int i = DEPTH - 1; i >= 0; i--) begin
      logic [IDX_W-1:0] idx;
      idx = head_q + IDX_W'(i);
      if (eff[idx].valid && eff[idx].is_store && !eff[idx].reported &&
          eff[idx].base.rdy && eff[idx].data.rdy &&
          (!IN_ORDER || (ou_valid_i && (eff[idx].tag == ou_tag_i)))) begin
        st_ready_o     = 1'b1;
        st_idx         = idx;
        st_ready_tag_o = eff[idx].tag;
      end
    end
  end

  // Head execution
  always_comb begin
    dc_req_valid_o = 1'b0;
    dc_req_we_o    = 1'b0;
    dc_req_addr_o  = {h_addr[31:2], 2'b00};
    dc_req_wdata_o = h.data.val;
    ld_issue_o     = 1'b0;
    ld_issue_tag_o = h.tag;
    store_done_o   = 1'b0;
    pop            = 1'b0;

    if (state_q == S_IDLE && h.valid && !flush_i) begin
      if (!h.is_store) begin
        if (h.base.rdy && (!out_q.valid || grant_i) &&
            (!IN_ORDER || (ou_valid_i && (h.tag == ou_tag_i)))) begin
          dc_req_valid_o = 1'b1;
          ld_issue_o     = dc_req_ready_i;
        end
      end else if (ent_q[head_q].reported && commit_store_req_i &&
                   (rob_head_tag_i == h.tag)) begin
        dc_req_valid_o = 1'b1;
        dc_req_we_o    = 1'b1;
      end
    end

    if (state_q == S_LD_WAIT && dc_resp_valid_i) pop = 1'b1;
    if (state_q == S_ST_WAIT && dc_resp_valid_i) begin
      pop          = 1'b1;
      store_done_o = 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      for (int i = 0; i < DEPTH; i++) ent_q[i] <= '0;
      head_q     <= '0;
      tail_q     <= '0;
      count_q    <= '0;
      state_q    <= S_IDLE;
      pend_tag_q <= '0;
      out_q      <= '0;
    end else if (flush_i) begin
      for (int i = 0; i < DEPTH; i++) ent_q[i] <= '0;
      head_q  <= '0;
      tail_q  <= '0;
      count_q <= '0;
      out_q   <= '0;
      // Drain an outstanding cache access so the cache handshake stays clean
      if (state_q != S_IDLE && !dc_resp_valid_i) state_q <= S_DISCARD;
      else                                       state_q <= S_IDLE;
    end else begin
      for (int i = 0; i < DEPTH; i++) begin
        if (ent_q[i].valid) ent_q[i] <= eff[i];
      end
      if (st_ready_o) ent_q[st_idx].reported <= 1'b1;

      if (out_q.valid && grant_i) out_q.valid <= 1'b0;

      unique case (state_q)
        S_IDLE: begin
          if (dc_req_valid_o && dc_req_ready_i) begin
            state_q    <= dc_req_we_o ? S_ST_WAIT : S_LD_WAIT;
            pend_tag_q <= h.tag;
          end
        end
        S_LD_WAIT: begin
          if (dc_resp_valid_i) begin
            out_q.valid       <= 1'b1;
            out_q.tag         <= pend_tag_q;
            out_q.value       <= dc_resp_rdata_i;
            out_q.mispredict  <= 1'b0;
            out_q.redirect_pc <= '0;
            state_q           <= S_IDLE;
          end
        end
        S_ST_WAIT: begin
          if (dc_resp_valid_i) state_q <= S_IDLE;
        end
        S_DISCARD: begin
          if (dc_resp_valid_i) state_q <= S_IDLE;
        end
        default: state_q <= S_IDLE;
      endcase

      if (pop) begin
        ent_q[head_q].valid <= 1'b0;
        head_q              <= head_q + 1'b1;
      end

      if (disp_i) begin
        ent_q[tail_q]       <= disp_entry_i;
        ent_q[tail_q].valid <= 1'b1;
        tail_q              <= tail_q + 1'b1;
      end

      count_q <= count_q + {{IDX_W{1'b0}}, disp_i} - {{IDX_W{1'b0}}, pop};
    end
  end

endmodule
