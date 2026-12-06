// =============================================================================
// dcache.sv
// L1 data cache: 2-way set-associative, LRU replacement, write-back,
// write-allocate, blocking (one outstanding miss).
//
//   Address:  [ tag | index | word offset | byte offset ]
//              31..  OFF+IDX   OFF-1..2     1..0
//
//   * 1-cycle hit latency (request accepted -> response next cycle)
//   * Miss handling FSM: optional dirty-victim write-back, then line refill
//   * Victim choice: invalid way first, otherwise the LRU way (1 bit / set)
//   * flush_req writes back every dirty line (used at end of simulation so
//     main memory can be compared against the golden model)
// =============================================================================
module dcache #(
  parameter int SETS       = 16,
  parameter int LINE_WORDS = 4
)(
  input  logic                    clk,
  input  logic                    rst,
  // CPU side
  input  logic                    req_valid_i,
  output logic                    req_ready_o,
  input  logic                    req_we_i,
  input  logic [31:0]             req_addr_i,
  input  logic [31:0]             req_wdata_i,
  output logic                    resp_valid_o,
  output logic [31:0]             resp_rdata_o,
  // Maintenance
  input  logic                    flush_req_i,
  output logic                    flush_done_o,
  // Memory side (whole-line transfers)
  output logic                    mem_req_valid_o,
  input  logic                    mem_req_ready_i,
  output logic                    mem_req_we_o,
  output logic [31:0]             mem_req_addr_o,
  output logic [LINE_WORDS*32-1:0] mem_req_wdata_o,
  input  logic                    mem_resp_valid_i,
  input  logic [LINE_WORDS*32-1:0] mem_resp_rdata_i,
  // Statistics
  output logic [31:0]             stat_hits_o,
  output logic [31:0]             stat_misses_o,
  output logic [31:0]             stat_writebacks_o
);

  localparam int WAYS   = 2;
  localparam int OFF_W  = $clog2(LINE_WORDS * 4);
  localparam int WOFF_W = (LINE_WORDS > 1) ? $clog2(LINE_WORDS) : 1;
  localparam int IDX_W  = (SETS > 1) ? $clog2(SETS) : 1;
  localparam int TAG_W  = 32 - OFF_W - IDX_W;

  typedef enum logic [3:0] {
    S_IDLE, S_LOOKUP,
    S_WB_REQ, S_WB_WAIT,
    S_RF_REQ, S_RF_WAIT,
    S_FL_SCAN, S_FL_REQ, S_FL_WAIT, S_FL_DONE
  } state_e;

  // Storage
  logic [31:0]      data_q  [WAYS][SETS][LINE_WORDS];
  logic [TAG_W-1:0] tag_q   [WAYS][SETS];
  logic             valid_q [WAYS][SETS];
  logic             dirty_q [WAYS][SETS];
  logic             lru_q   [SETS];          // way to evict next

  state_e      state_q;
  logic        r_we_q;
  logic [31:0] r_addr_q, r_wdata_q;
  logic        r_refilled_q;
  logic        victim_q;
  logic [IDX_W-1:0] fl_set_q;
  logic        fl_way_q;
  logic [31:0] hits_q, misses_q, wbs_q;

  // Request address fields
  logic [IDX_W-1:0]  r_idx;
  logic [TAG_W-1:0]  r_tag;
  logic [WOFF_W-1:0] r_woff;
  logic              hit0, hit1, hit, hit_way, victim;

  assign r_idx  = r_addr_q[OFF_W +: IDX_W];
  assign r_tag  = r_addr_q[31 -: TAG_W];
  assign r_woff = (LINE_WORDS > 1) ? r_addr_q[2 +: WOFF_W] : '0;

  assign hit0    = valid_q[0][r_idx] && (tag_q[0][r_idx] == r_tag);
  assign hit1    = valid_q[1][r_idx] && (tag_q[1][r_idx] == r_tag);
  assign hit     = hit0 || hit1;
  assign hit_way = hit1;

  assign victim = !valid_q[0][r_idx] ? 1'b0 :
                  !valid_q[1][r_idx] ? 1'b1 : lru_q[r_idx];

  // CPU-side outputs
  assign req_ready_o  = (state_q == S_IDLE) && !flush_req_i;
  assign resp_valid_o = (state_q == S_LOOKUP) && hit;
  assign resp_rdata_o = data_q[hit_way][r_idx][r_woff];
  assign flush_done_o = (state_q == S_FL_DONE);

  assign stat_hits_o       = hits_q;
  assign stat_misses_o     = misses_q;
  assign stat_writebacks_o = wbs_q;

  // Memory-side outputs
  always_comb begin
    logic             mw;
    logic [IDX_W-1:0] ms;
    mem_req_valid_o = (state_q == S_WB_REQ) || (state_q == S_RF_REQ) || (state_q == S_FL_REQ);
    mem_req_we_o    = (state_q != S_RF_REQ);
    mw = (state_q == S_FL_REQ) ? fl_way_q : victim_q;
    ms = (state_q == S_FL_REQ) ? fl_set_q : r_idx;
    if (state_q == S_RF_REQ)
      mem_req_addr_o = {r_tag, r_idx, {OFF_W{1'b0}}};
    else
      mem_req_addr_o = {tag_q[mw][ms], ms, {OFF_W{1'b0}}};
    for (int w = 0; w < LINE_WORDS; w++)
      mem_req_wdata_o[w*32 +: 32] = data_q[mw][ms][w];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state_q      <= S_IDLE;
      r_we_q       <= 1'b0;
      r_addr_q     <= '0;
      r_wdata_q    <= '0;
      r_refilled_q <= 1'b0;
      victim_q     <= 1'b0;
      fl_set_q     <= '0;
      fl_way_q     <= 1'b0;
      hits_q       <= '0;
      misses_q     <= '0;
      wbs_q        <= '0;
      for (int s = 0; s < SETS; s++) begin
        lru_q[s] <= 1'b0;
        for (int w = 0; w < WAYS; w++) begin
          valid_q[w][s] <= 1'b0;
          dirty_q[w][s] <= 1'b0;
          tag_q[w][s]   <= '0;
        end
      end
    end else begin
      unique case (state_q)
        S_IDLE: begin
          if (flush_req_i) begin
            fl_set_q <= '0;
            fl_way_q <= 1'b0;
            state_q  <= S_FL_SCAN;
          end else if (req_valid_i) begin
            r_we_q       <= req_we_i;
            r_addr_q     <= req_addr_i;
            r_wdata_q    <= req_wdata_i;
            r_refilled_q <= 1'b0;
            state_q      <= S_LOOKUP;
          end
        end

        S_LOOKUP: begin
          if (hit) begin
            if (r_we_q) begin
              data_q[hit_way][r_idx][r_woff] <= r_wdata_q;
              dirty_q[hit_way][r_idx]        <= 1'b1;
            end
            lru_q[r_idx] <= ~hit_way;
            if (!r_refilled_q) hits_q <= hits_q + 1;
            state_q <= S_IDLE;
          end else begin
            misses_q <= misses_q + 1;
            victim_q <= victim;
            state_q  <= (valid_q[victim][r_idx] && dirty_q[victim][r_idx]) ? S_WB_REQ : S_RF_REQ;
          end
        end

        S_WB_REQ:  if (mem_req_ready_i)  state_q <= S_WB_WAIT;
        S_WB_WAIT: if (mem_resp_valid_i) begin
          wbs_q   <= wbs_q + 1;
          state_q <= S_RF_REQ;
        end

        S_RF_REQ:  if (mem_req_ready_i)  state_q <= S_RF_WAIT;
        S_RF_WAIT: if (mem_resp_valid_i) begin
          for (int w = 0; w < LINE_WORDS; w++)
            data_q[victim_q][r_idx][w] <= mem_resp_rdata_i[w*32 +: 32];
          tag_q[victim_q][r_idx]   <= r_tag;
          valid_q[victim_q][r_idx] <= 1'b1;
          dirty_q[victim_q][r_idx] <= 1'b0;
          r_refilled_q             <= 1'b1;
          state_q                  <= S_LOOKUP;   // replay -> guaranteed hit
        end

        S_FL_SCAN: begin
          if (valid_q[fl_way_q][fl_set_q] && dirty_q[fl_way_q][fl_set_q]) begin
            state_q <= S_FL_REQ;
          end else if (fl_way_q == 1'b0) begin
            fl_way_q <= 1'b1;
          end else begin
            fl_way_q <= 1'b0;
            if (fl_set_q == IDX_W'(SETS - 1)) state_q  <= S_FL_DONE;
            else                              fl_set_q <= fl_set_q + 1'b1;
          end
        end
        S_FL_REQ:  if (mem_req_ready_i) state_q <= S_FL_WAIT;
        S_FL_WAIT: if (mem_resp_valid_i) begin
          dirty_q[fl_way_q][fl_set_q] <= 1'b0;
          wbs_q   <= wbs_q + 1;
          state_q <= S_FL_SCAN;
        end
        S_FL_DONE: if (!flush_req_i) state_q <= S_IDLE;

        default: state_q <= S_IDLE;
      endcase
    end
  end

endmodule
