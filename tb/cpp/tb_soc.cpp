// =============================================================================
// tb_soc.cpp - Verilator co-simulation harness
//
//   * Loads the same program into the RTL and the golden ISS
//   * Lock-step compares every retired instruction (PC, rd, value, stores)
//   * On halt, flushes the D-cache and compares all of data memory
//   * Detects deadlock (no retirement for N cycles) and timeouts
//   * Emits a JSON record of performance counters
//
// Usage: Vsoc_top --imem prog.imem.hex [--dmem prog.dmem.hex] [--name NAME]
//                 [--config CFG] [--json out.json] [--max-cycles N]
//                 [--trace-commits] [--vcd wave.vcd] [--quiet]
// =============================================================================
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#include "Vsoc_top.h"
#include "iss.h"
#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif

static void usage() {
  std::fprintf(stderr,
               "usage: Vsoc_top --imem F [--dmem F] [--name N] [--config C] [--json F]\n"
               "                [--max-cycles N] [--trace-commits] [--vcd F] [--quiet]\n");
}

int main(int argc, char** argv) {
  std::string imem, dmem, json, name = "program", config = "ooo", vcd;
  uint64_t max_cycles = 5000000;
  uint64_t deadlock_window = 20000;
  bool trace_commits = false, quiet = false;

  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    auto next = [&]() -> std::string {
      if (i + 1 >= argc) { usage(); std::exit(2); }
      return argv[++i];
    };
    if (a == "--imem") imem = next();
    else if (a == "--dmem") dmem = next();
    else if (a == "--json") json = next();
    else if (a == "--name") name = next();
    else if (a == "--config") config = next();
    else if (a == "--max-cycles") max_cycles = std::stoull(next());
    else if (a == "--vcd") vcd = next();
    else if (a == "--trace-commits") trace_commits = true;
    else if (a == "--quiet") quiet = true;
    else if (a[0] == '+') { /* pass-through plusarg */ }
    else { usage(); return 2; }
  }
  if (imem.empty()) { usage(); return 2; }

  // Golden model
  ISS iss;
  if (!iss.load(imem, dmem)) {
    std::fprintf(stderr, "error: cannot read program images\n");
    return 2;
  }

  // RTL: pass memory images as plusargs
  std::string dump = (json.empty() ? std::string("build/") + name : json) + ".memdump.hex";
  std::vector<std::string> vargs = {argv[0], "+IMEM=" + imem, "+DUMP=" + dump};
  if (!dmem.empty()) vargs.push_back("+DMEM=" + dmem);
  std::vector<const char*> vargv;
  for (auto& s : vargs) vargv.push_back(s.c_str());

  auto ctx = std::make_unique<VerilatedContext>();
  ctx->commandArgs((int)vargv.size(), vargv.data());
  auto top = std::make_unique<Vsoc_top>(ctx.get(), "TOP");

#if VM_TRACE
  std::unique_ptr<VerilatedVcdC> tfp;
  if (!vcd.empty()) {
    ctx->traceEverOn(true);
    tfp = std::make_unique<VerilatedVcdC>();
    top->trace(tfp.get(), 99);
    tfp->open(vcd.c_str());
  }
#endif

  uint64_t cycle = 0;
  auto half = [&](int clk) {
    top->clk = clk;
    top->eval();
#if VM_TRACE
    if (tfp) tfp->dump(ctx->time());
#endif
    ctx->timeInc(1);
  };

  // Reset
  top->rst = 1;
  top->cache_flush_i = 0;
  for (int i = 0; i < 5; i++) { half(0); half(1); }
  top->rst = 0;

  bool pass = true, halted = false;
  std::string fail_reason;
  uint64_t retired = 0, last_commit_cycle = 0;

  while (!halted) {
    top->clk = 0;
    top->eval();

    if (top->commit_valid_o) {
      Retire g = iss.step();
      retired++;
      last_commit_cycle = cycle;
      bool rtl_we = top->commit_we_o;
      char buf[256];
      if (trace_commits) {
        std::printf("[%8llu] pc=%08x", (unsigned long long)cycle, top->commit_pc_o);
        if (rtl_we) std::printf("  x%-2u <= %08x", top->commit_rd_o, top->commit_value_o);
        if (top->commit_is_store_o)
          std::printf("  mem[%08x] <= %08x", top->commit_st_addr_o, top->commit_st_data_o);
        std::printf("\n");
      }
      if (top->commit_pc_o != g.pc) {
        std::snprintf(buf, sizeof buf, "PC mismatch: rtl=%08x iss=%08x", top->commit_pc_o, g.pc);
        fail_reason = buf;
      } else if (rtl_we != g.we || (g.we && (top->commit_rd_o != g.rd || top->commit_value_o != g.value))) {
        std::snprintf(buf, sizeof buf,
                      "RF write mismatch @pc=%08x: rtl we=%d x%u=%08x  iss we=%d x%u=%08x", g.pc,
                      rtl_we, top->commit_rd_o, top->commit_value_o, g.we, g.rd, g.value);
        fail_reason = buf;
      } else if ((bool)top->commit_is_store_o != g.is_store ||
                 (g.is_store && (top->commit_st_addr_o != g.st_addr || top->commit_st_data_o != g.st_data))) {
        std::snprintf(buf, sizeof buf,
                      "store mismatch @pc=%08x: rtl [%08x]=%08x  iss [%08x]=%08x", g.pc,
                      top->commit_st_addr_o, top->commit_st_data_o, g.st_addr, g.st_data);
        fail_reason = buf;
      } else if ((bool)top->commit_is_halt_o != g.halt) {
        fail_reason = "halt mismatch";
      }
      if (!fail_reason.empty()) { pass = false; break; }
      if (g.halt) halted = true;
    }

    top->clk = 1;
    top->eval();
#if VM_TRACE
    if (tfp) tfp->dump(ctx->time());
#endif
    ctx->timeInc(1);
    cycle++;

    if (cycle >= max_cycles) { pass = false; fail_reason = "timeout"; break; }
    if (cycle - last_commit_cycle > deadlock_window) {
      pass = false;
      fail_reason = "deadlock: no instruction retired for " + std::to_string(deadlock_window) + " cycles";
      break;
    }
  }

  // Let the halt commit settle, then write back all dirty lines
  half(0); half(1);
  uint64_t flush_cycles = 0;
  if (pass) {
    top->cache_flush_i = 1;
    while (!top->cache_flush_done_o && flush_cycles < 1000000) { half(0); half(1); flush_cycles++; }
    top->cache_flush_i = 0;
    half(0); half(1);
  }

  // Capture counters before final()
  uint32_t cycles = top->perf_cycles_o, instret = top->perf_instret_o;
  uint32_t branches = top->perf_branches_o, mispred = top->perf_mispredicts_o;
  uint32_t loads = top->perf_loads_o, stores = top->perf_stores_o;
  uint32_t st_rob = top->perf_stall_rob_o, st_rs = top->perf_stall_rs_o, st_lsq = top->perf_stall_lsq_o;
  uint32_t cdbc = top->perf_cdb_conflicts_o;
  uint32_t hits = top->perf_dc_hits_o, misses = top->perf_dc_misses_o, wbs = top->perf_dc_writebacks_o;

  top->final();  // runs SystemVerilog final blocks -> memory dump
#if VM_TRACE
  if (tfp) tfp->close();
#endif

  // Compare final data memory against the golden model
  if (pass) {
    std::vector<uint32_t> rtl_mem(ISS::DMEM_WORDS, 0);
    if (!ISS::load_hex(dump, rtl_mem)) {
      pass = false;
      fail_reason = "could not read RTL memory dump " + dump;
    } else {
      for (uint32_t i = 0; i < ISS::DMEM_WORDS; i++) {
        if (rtl_mem[i] != iss.dmem[i]) {
          char buf[128];
          std::snprintf(buf, sizeof buf, "final memory mismatch @%08x: rtl=%08x iss=%08x", i * 4,
                        rtl_mem[i], iss.dmem[i]);
          pass = false;
          fail_reason = buf;
          break;
        }
      }
    }
  }
  std::remove(dump.c_str());

  double ipc = cycles ? (double)instret / cycles : 0.0;
  double hit_rate = (hits + misses) ? 100.0 * hits / (hits + misses) : 0.0;
  double mp_rate = branches ? 100.0 * mispred / branches : 0.0;

  if (!quiet || !pass) {
    std::printf("==================================================\n");
    std::printf(" %-12s [%s]  %s\n", name.c_str(), config.c_str(), pass ? "PASS" : "FAIL");
    if (!pass) std::printf(" reason       : %s\n", fail_reason.c_str());
    std::printf(" cycles       : %u\n", cycles);
    std::printf(" instructions : %u (golden %llu)\n", instret, (unsigned long long)retired);
    std::printf(" IPC          : %.3f\n", ipc);
    std::printf(" branches     : %u  mispredicted %u (%.1f%%)\n", branches, mispred, mp_rate);
    std::printf(" D-cache      : %u hits, %u misses (%.1f%% hit), %u write-backs\n", hits, misses,
                hit_rate, wbs);
    std::printf(" stalls       : rob_full=%u rs_full=%u lsq_full=%u cdb_conflicts=%u\n", st_rob,
                st_rs, st_lsq, cdbc);
    std::printf("==================================================\n");
  }

  if (!json.empty()) {
    std::ofstream o(json);
    o << "{\n"
      << "  \"name\": \"" << name << "\",\n"
      << "  \"config\": \"" << config << "\",\n"
      << "  \"pass\": " << (pass ? "true" : "false") << ",\n"
      << "  \"reason\": \"" << fail_reason << "\",\n"
      << "  \"cycles\": " << cycles << ",\n"
      << "  \"instret\": " << instret << ",\n"
      << "  \"ipc\": " << ipc << ",\n"
      << "  \"branches\": " << branches << ",\n"
      << "  \"mispredicts\": " << mispred << ",\n"
      << "  \"loads\": " << loads << ",\n"
      << "  \"stores\": " << stores << ",\n"
      << "  \"dc_hits\": " << hits << ",\n"
      << "  \"dc_misses\": " << misses << ",\n"
      << "  \"dc_writebacks\": " << wbs << ",\n"
      << "  \"stall_rob\": " << st_rob << ",\n"
      << "  \"stall_rs\": " << st_rs << ",\n"
      << "  \"stall_lsq\": " << st_lsq << ",\n"
      << "  \"cdb_conflicts\": " << cdbc << "\n"
      << "}\n";
  }

  return pass ? 0 : 1;
}
