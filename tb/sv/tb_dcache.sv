// =============================================================================
// tb_dcache.sv
// Self-checking unit testbench for the 2-way set-associative D-cache.
//
//   Directed tests
//     T1  cold miss then spatial-locality hits within the line
//     T2  two conflicting lines coexist in the two ways
//     T3  LRU replacement: A,B,A,C evicts B (not A)
//     T4  dirty victim is written back and re-read correctly
//   Random test
//     T5  20k random reads/writes over a window 8x larger than the cache,
//         checked against a shadow memory
//   Flush test
//     T6  flush writes back every dirty line; main memory == shadow memory
//
// Run:  make test-cache   (Verilator --binary --timing)
// =============================================================================
module tb_dcache;

  localparam int SETS       = 4;
  localparam int LINE_WORDS = 4;
  localparam int MEM_WORDS  = 4096;
  localparam int WINDOW     = 512;        // words touched by the random test
  localparam int SET_STRIDE = SETS * LINE_WORDS * 4;

  logic clk = 1'b0;
  logic rst = 1'b1;
  always #5 clk = ~clk;

  // DUT signals
  logic        req_valid = 0, req_we = 0;
  logic [31:0] req_addr = 0, req_wdata = 0;
  logic        req_ready, resp_valid;
  logic [31:0] resp_rdata;
  logic        flush_req = 0, flush_done;
  logic        mem_req_valid, mem_req_ready, mem_req_we, mem_resp_valid;
  logic [31:0] mem_req_addr;
  logic [LINE_WORDS*32-1:0] mem_req_wdata, mem_resp_rdata;
  logic [31:0] hits, misses, wbs;

  dcache #(.SETS(SETS), .LINE_WORDS(LINE_WORDS)) dut (
    .clk, .rst,
    .req_valid_i (req_valid), .req_ready_o (req_ready), .req_we_i (req_we),
    .req_addr_i  (req_addr),  .req_wdata_i (req_wdata),
    .resp_valid_o(resp_valid), .resp_rdata_o(resp_rdata),
    .flush_req_i (flush_req), .flush_done_o(flush_done),
    .mem_req_valid_o (mem_req_valid), .mem_req_ready_i (mem_req_ready),
    .mem_req_we_o    (mem_req_we),    .mem_req_addr_o  (mem_req_addr),
    .mem_req_wdata_o (mem_req_wdata), .mem_resp_valid_i(mem_resp_valid),
    .mem_resp_rdata_i(mem_resp_rdata),
    .stat_hits_o (hits), .stat_misses_o (misses), .stat_writebacks_o (wbs)
  );

  main_memory #(.WORDS(MEM_WORDS), .LINE_WORDS(LINE_WORDS), .LATENCY(8)) u_mem (
    .clk, .rst,
    .req_valid_i (mem_req_valid), .req_ready_o (mem_req_ready), .req_we_i (mem_req_we),
    .req_addr_i  (mem_req_addr),  .req_wdata_i (mem_req_wdata),
    .resp_valid_o(mem_resp_valid), .resp_rdata_o(mem_resp_rdata)
  );

  logic [31:0] shadow [MEM_WORDS];
  int errors = 0;
  int checks = 0;
  int mem_errors = 0;

  task automatic access(input logic we, input logic [31:0] addr,
                        input logic [31:0] wdata, output logic [31:0] rdata);
    @(negedge clk);
    req_valid = 1'b1;
    req_we    = we;
    req_addr  = addr;
    req_wdata = wdata;
    while (!req_ready) @(negedge clk);
    @(posedge clk);                 // request accepted on this edge
    #1 req_valid = 1'b0;
    do @(negedge clk); while (!resp_valid);
    rdata = resp_rdata;
    if (we) shadow[addr[31:2]] = wdata;
    @(posedge clk);                 // let the cache retire the access (counters update here)
    #1;
  endtask

  task automatic rd_check(input logic [31:0] addr, input string tag);
    logic [31:0] d;
    access(1'b0, addr, '0, d);
    checks++;
    if (d !== shadow[addr[31:2]]) begin
      errors++;
      $display("  [%s] READ MISMATCH addr=%08h got=%08h exp=%08h", tag, addr, d, shadow[addr[31:2]]);
    end
  endtask

  task automatic wr(input logic [31:0] addr, input logic [31:0] data);
    logic [31:0] d;
    access(1'b1, addr, data, d);
  endtask

  task automatic expect_delta(input string tag, input int h0, input int m0, input int w0,
                              input int dh, input int dm, input int dw);
    checks++;
    if ((int'(hits) - h0 != dh) || (int'(misses) - m0 != dm) || (int'(wbs) - w0 != dw)) begin
      errors++;
      $display("  [%s] COUNTER MISMATCH hits+%0d misses+%0d wb+%0d (expected +%0d/+%0d/+%0d)",
               tag, int'(hits) - h0, int'(misses) - m0, int'(wbs) - w0, dh, dm, dw);
    end else begin
      $display("  [%s] ok  (hits+%0d misses+%0d writebacks+%0d)", tag, dh, dm, dw);
    end
  endtask

  int h0, m0, w0;
  logic [31:0] A, B, C, addr, data;

  initial begin
    for (int i = 0; i < MEM_WORDS; i++) shadow[i] = '0;
    repeat (4) @(posedge clk);
    #1 rst = 1'b0;

    $display("tb_dcache: %0d sets x 2 ways x %0d-word lines (%0d B)", SETS, LINE_WORDS,
             SETS * 2 * LINE_WORDS * 4);

    // T1: miss, then hits in the same line
    A = 32'h0000_1000;
    h0 = hits; m0 = misses; w0 = wbs;
    rd_check(A, "T1"); rd_check(A + 4, "T1"); rd_check(A + 8, "T1"); rd_check(A + 12, "T1");
    expect_delta("T1 cold miss + line hits", h0, m0, w0, 3, 1, 0);

    // T2: two lines in the same set coexist
    A = 32'h0000_2000; B = A + SET_STRIDE;
    rd_check(A, "T2"); rd_check(B, "T2");
    h0 = hits; m0 = misses; w0 = wbs;
    for (int i = 0; i < 8; i++) begin rd_check(A, "T2"); rd_check(B, "T2"); end
    expect_delta("T2 2-way conflict-free", h0, m0, w0, 16, 0, 0);

    // T3: LRU - access A, B, A, then C must evict B
    A = 32'h0000_3000; B = A + SET_STRIDE; C = A + 2 * SET_STRIDE;
    rd_check(A, "T3"); rd_check(B, "T3"); rd_check(A, "T3");
    rd_check(C, "T3");                       // evicts B (LRU)
    h0 = hits; m0 = misses; w0 = wbs;
    rd_check(A, "T3");                       // still resident -> hit
    rd_check(B, "T3");                       // was evicted   -> miss
    expect_delta("T3 LRU victim selection", h0, m0, w0, 1, 1, 0);

    // T4: dirty eviction writes back, data survives the round trip
    A = 32'h0000_4000; B = A + SET_STRIDE; C = A + 2 * SET_STRIDE;
    wr(A, 32'hDEAD_BEEF); wr(B, 32'hCAFE_F00D);
    h0 = hits; m0 = misses; w0 = wbs;
    rd_check(C, "T4");                       // evicts dirty A
    rd_check(A, "T4");                       // evicts dirty B, refetches A
    expect_delta("T4 dirty write-back", h0, m0, w0, 0, 2, 2);

    // T5: constrained-random traffic vs shadow memory
    h0 = hits; m0 = misses; w0 = wbs;
    for (int i = 0; i < 20000; i++) begin
      addr = 32'($urandom_range(0, WINDOW - 1)) << 2;
      if ($urandom_range(0, 99) < 40) begin
        data = $urandom;
        wr(addr, data);
      end else begin
        rd_check(addr, "T5");
      end
    end
    $display("  [T5] random: %0d hits, %0d misses, %0d write-backs, hit rate %0.1f%%",
             int'(hits) - h0, int'(misses) - m0, int'(wbs) - w0,
             100.0 * real'(int'(hits) - h0) / real'(int'(hits) - h0 + int'(misses) - m0));

    // T6: flush and compare backing memory
    mem_errors = 0;
    @(negedge clk) flush_req = 1'b1;
    while (!flush_done) @(negedge clk);
    flush_req = 1'b0;
    repeat (2) @(negedge clk);
    for (int i = 0; i < MEM_WORDS; i++) begin
      checks++;
      if (u_mem.mem[i] !== shadow[i]) begin
        errors++;
        mem_errors++;
        if (mem_errors < 10)
          $display("  [T6] MEMORY MISMATCH word %0d: mem=%08h exp=%08h", i, u_mem.mem[i], shadow[i]);
      end
    end
    $display("  [T6] flush: backing memory %s shadow model (%0d words)", mem_errors == 0 ? "matches" : "DIFFERS from", MEM_WORDS);

    $display("tb_dcache: %0d checks, %0d errors -> %s", checks, errors, errors == 0 ? "PASS" : "FAIL");
    if (errors != 0) $fatal(1, "dcache unit test failed");
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "tb_dcache: timeout");
  end

endmodule
