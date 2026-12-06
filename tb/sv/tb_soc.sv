// =============================================================================
// tb_soc.sv
// Pure-SystemVerilog system testbench (for Vivado xsim or any event-driven
// simulator). Runs a program until ECALL retires, flushes the D-cache and
// prints the performance counters. Golden-model checking lives in the
// Verilator C++ harness (tb/cpp/tb_soc.cpp); this bench is for waveform
// debugging in a GUI.
//
//   xsim:  -testplusarg IMEM=build/sw/matmul.imem.hex
//          -testplusarg DMEM=build/sw/matmul.dmem.hex
// =============================================================================
`timescale 1ns/1ps
module tb_soc;

  logic clk = 1'b0;
  logic rst = 1'b1;
  logic flush = 1'b0;
  always #5 clk = ~clk;   // 100 MHz

  logic        flush_done, halted;
  logic        commit_valid, commit_we, commit_is_store, commit_is_halt;
  logic [31:0] commit_pc, commit_value, st_addr, st_data;
  logic [4:0]  commit_rd;
  logic [31:0] cycles, instret, branches, mispred, loads, stores;
  logic [31:0] st_rob, st_rs, st_lsq, cdbc, hits, misses, wbs;

  soc_top dut (
    .clk, .rst,
    .cache_flush_i        (flush),
    .cache_flush_done_o   (flush_done),
    .halted_o             (halted),
    .commit_valid_o       (commit_valid),
    .commit_pc_o          (commit_pc),
    .commit_we_o          (commit_we),
    .commit_rd_o          (commit_rd),
    .commit_value_o       (commit_value),
    .commit_is_store_o    (commit_is_store),
    .commit_st_addr_o     (st_addr),
    .commit_st_data_o     (st_data),
    .commit_is_halt_o     (commit_is_halt),
    .perf_cycles_o        (cycles),
    .perf_instret_o       (instret),
    .perf_branches_o      (branches),
    .perf_mispredicts_o   (mispred),
    .perf_loads_o         (loads),
    .perf_stores_o        (stores),
    .perf_stall_rob_o     (st_rob),
    .perf_stall_rs_o      (st_rs),
    .perf_stall_lsq_o     (st_lsq),
    .perf_cdb_conflicts_o (cdbc),
    .perf_dc_hits_o       (hits),
    .perf_dc_misses_o     (misses),
    .perf_dc_writebacks_o (wbs)
  );

  // Optional retirement log: +TRACE
  always @(posedge clk) begin
    if (!rst && commit_valid && $test$plusargs("TRACE")) begin
      if (commit_we)
        $display("[%0t] retire pc=%08h  x%0d <= %08h", $time, commit_pc, commit_rd, commit_value);
      else if (commit_is_store)
        $display("[%0t] retire pc=%08h  mem[%08h] <= %08h", $time, commit_pc, st_addr, st_data);
      else
        $display("[%0t] retire pc=%08h", $time, commit_pc);
    end
  end

  initial begin
    repeat (5) @(posedge clk);
    rst = 1'b0;
    wait (halted);
    @(posedge clk);
    flush = 1'b1;
    wait (flush_done);
    @(posedge clk);
    flush = 1'b0;
    $display("------------------------------------------------");
    $display(" cycles        %0d", cycles);
    $display(" instructions  %0d", instret);
    $display(" IPC           %0.3f", real'(instret) / real'(cycles));
    $display(" branches      %0d (%0d mispredicted)", branches, mispred);
    $display(" D-cache       %0d hits / %0d misses / %0d write-backs", hits, misses, wbs);
    $display(" a0 (x10)      %0d", dut.u_core.u_arf.regs[10]);
    $display("------------------------------------------------");
    $finish;
  end

  initial begin
    #100_000_000;
    $fatal(1, "tb_soc: timeout");
  end

endmodule
