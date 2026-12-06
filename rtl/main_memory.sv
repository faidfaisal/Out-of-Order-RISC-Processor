// =============================================================================
// main_memory.sv
// Behavioural backing memory with a fixed access latency and whole-line
// transfers. One request at a time. Initialised from +DMEM=<file.hex> and
// dumped to +DUMP=<file.hex> when simulation ends.
// =============================================================================
module main_memory #(
  parameter int WORDS      = 16384,   // 64 KiB
  parameter int LINE_WORDS = 4,
  parameter int LATENCY    = 10
)(
  input  logic                     clk,
  input  logic                     rst,
  input  logic                     req_valid_i,
  output logic                     req_ready_o,
  input  logic                     req_we_i,
  input  logic [31:0]              req_addr_i,
  input  logic [LINE_WORDS*32-1:0] req_wdata_i,
  output logic                     resp_valid_o,
  output logic [LINE_WORDS*32-1:0] resp_rdata_o
);

  localparam int AW     = $clog2(WORDS);
  localparam int WOFF_W = (LINE_WORDS > 1) ? $clog2(LINE_WORDS) : 1;
  localparam int CNT_W  = (LATENCY > 1) ? $clog2(LATENCY) + 1 : 1;

  logic [31:0] mem [WORDS];

  initial begin
    string dmem_file;
    for (int i = 0; i < WORDS; i++) mem[i] = '0;
    if ($value$plusargs("DMEM=%s", dmem_file)) $readmemh(dmem_file, mem);
  end

  final begin
    string dump_file;
    if ($value$plusargs("DUMP=%s", dump_file)) $writememh(dump_file, mem);
  end

  logic                     busy_q, we_q;
  logic [CNT_W-1:0]         cnt_q;
  logic [AW-1:0]            base_q;
  logic [LINE_WORDS*32-1:0] wdata_q;

  assign req_ready_o = !busy_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      busy_q       <= 1'b0;
      we_q         <= 1'b0;
      cnt_q        <= '0;
      base_q       <= '0;
      wdata_q      <= '0;
      resp_valid_o <= 1'b0;
      resp_rdata_o <= '0;
    end else begin
      resp_valid_o <= 1'b0;
      if (!busy_q) begin
        if (req_valid_i) begin
          busy_q  <= 1'b1;
          we_q    <= req_we_i;
          cnt_q   <= CNT_W'(LATENCY - 1);
          base_q  <= {req_addr_i[AW+1:WOFF_W+2], {WOFF_W{1'b0}}};
          wdata_q <= req_wdata_i;
        end
      end else if (cnt_q == '0) begin
        busy_q       <= 1'b0;
        resp_valid_o <= 1'b1;
        for (int w = 0; w < LINE_WORDS; w++) begin
          if (we_q) mem[base_q + AW'(w)] <= wdata_q[w*32 +: 32];
          else      resp_rdata_o[w*32 +: 32] <= mem[base_q + AW'(w)];
        end
      end else begin
        cnt_q <= cnt_q - 1'b1;
      end
    end
  end

endmodule
