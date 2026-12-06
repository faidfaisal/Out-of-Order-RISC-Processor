// =============================================================================
// iss_main.cpp - Standalone golden-model runner.
// Runs a program on the ISS and prints the instruction mix and final a0.
//   iss --imem prog.imem.hex [--dmem prog.dmem.hex] [--json out.json] [--trace]
// =============================================================================
#include <cstdio>
#include <fstream>
#include <string>

#include "iss.h"

int main(int argc, char** argv) {
  std::string imem, dmem, json;
  uint64_t max_instr = 50000000;
  bool trace = false;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    if (a == "--imem" && i + 1 < argc) imem = argv[++i];
    else if (a == "--dmem" && i + 1 < argc) dmem = argv[++i];
    else if (a == "--json" && i + 1 < argc) json = argv[++i];
    else if (a == "--max" && i + 1 < argc) max_instr = std::stoull(argv[++i]);
    else if (a == "--trace") trace = true;
  }
  ISS iss;
  if (imem.empty() || !iss.load(imem, dmem)) {
    std::fprintf(stderr, "usage: iss --imem F [--dmem F] [--json F]\n");
    return 2;
  }
  uint64_t n = 0, loads = 0, stores = 0, ctrl = 0, mul = 0, taken = 0;
  bool halted = false;
  while (n < max_instr) {
    uint32_t pc = iss.pc;
    Retire r = iss.step();
    n++;
    if (trace) {
      std::printf("%08x", r.pc);
      if (r.we) std::printf(" x%u=%08x", r.rd, r.value);
      if (r.is_store) std::printf(" [%08x]=%08x", r.st_addr, r.st_data);
      std::printf("\n");
    }
    loads += r.is_load;
    stores += r.is_store;
    ctrl += r.is_ctrl;
    mul += r.is_mul;
    if (r.is_ctrl && iss.pc != pc + 4) taken++;
    if (r.halt) { halted = true; break; }
  }
  uint64_t alu = n - loads - stores - ctrl - mul - (halted ? 1 : 0);
  if (!trace) std::printf("instructions=%llu alu=%llu mul=%llu loads=%llu stores=%llu ctrl=%llu taken=%llu a0=%u halted=%d\n",
              (unsigned long long)n, (unsigned long long)alu, (unsigned long long)mul,
              (unsigned long long)loads, (unsigned long long)stores, (unsigned long long)ctrl,
              (unsigned long long)taken, iss.x[10], halted);
  if (!json.empty()) {
    std::ofstream o(json);
    o << "{\"instructions\": " << n << ", \"alu\": " << alu << ", \"mul\": " << mul
      << ", \"loads\": " << loads << ", \"stores\": " << stores << ", \"ctrl\": " << ctrl
      << ", \"taken\": " << taken << ", \"a0\": " << iss.x[10] << ", \"halted\": "
      << (halted ? "true" : "false") << "}\n";
  }
  return halted ? 0 : 1;
}
