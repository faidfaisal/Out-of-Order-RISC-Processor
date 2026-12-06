// =============================================================================
// iss.h - Golden instruction-set simulator (reference model)
//
// Executes the same RV32IM subset as the RTL, one instruction per step(), and
// reports what each instruction retires. The Verilator harness steps this
// model on every RTL commit and compares PC, destination register, value and
// store address/data. Harvard memories: separate instruction and data spaces.
// =============================================================================
#pragma once
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

struct Retire {
  uint32_t pc = 0;
  uint32_t instr = 0;
  bool we = false;
  uint32_t rd = 0;
  uint32_t value = 0;
  bool is_store = false;
  uint32_t st_addr = 0;
  uint32_t st_data = 0;
  bool is_load = false;
  bool is_ctrl = false;
  bool is_mul = false;
  bool halt = false;
};

class ISS {
 public:
  static constexpr uint32_t IMEM_WORDS = 4096;
  static constexpr uint32_t DMEM_WORDS = 16384;  // 64 KiB

  uint32_t x[32] = {0};
  uint32_t pc = 0;
  std::vector<uint32_t> imem, dmem;

  ISS() : imem(IMEM_WORDS, 0x00000013u), dmem(DMEM_WORDS, 0) {}

  static bool load_hex(const std::string& path, std::vector<uint32_t>& mem) {
    std::ifstream f(path);
    if (!f) return false;
    std::string line;
    size_t idx = 0;
    while (std::getline(f, line)) {
      auto p = line.find("//");
      if (p != std::string::npos) line = line.substr(0, p);
      std::istringstream ss(line);
      std::string tok;
      while (ss >> tok) {
        if (tok[0] == '@') { idx = std::stoul(tok.substr(1), nullptr, 16); continue; }
        if (idx < mem.size()) mem[idx] = (uint32_t)std::stoul(tok, nullptr, 16);
        idx++;
      }
    }
    return true;
  }

  bool load(const std::string& imem_hex, const std::string& dmem_hex) {
    bool ok = load_hex(imem_hex, imem);
    if (!dmem_hex.empty()) ok = ok && load_hex(dmem_hex, dmem);
    return ok;
  }

  uint32_t dread(uint32_t addr) const { return dmem[(addr >> 2) & (DMEM_WORDS - 1)]; }
  void dwrite(uint32_t addr, uint32_t v) { dmem[(addr >> 2) & (DMEM_WORDS - 1)] = v; }

  Retire step() {
    Retire r;
    uint32_t in = imem[(pc >> 2) & (IMEM_WORDS - 1)];
    r.pc = pc;
    r.instr = in;
    uint32_t op = in & 0x7f, rd = (in >> 7) & 0x1f, f3 = (in >> 12) & 7;
    uint32_t rs1 = (in >> 15) & 0x1f, rs2 = (in >> 20) & 0x1f, f7 = in >> 25;
    int32_t immI = (int32_t)in >> 20;
    int32_t immS = ((int32_t)(in & 0xfe000000) >> 20) | ((in >> 7) & 0x1f);
    int32_t immB = ((int32_t)(in & 0x80000000) >> 19) | ((in & 0x80) << 4) |
                   ((in >> 20) & 0x7e0) | ((in >> 7) & 0x1e);
    uint32_t immU = in & 0xfffff000;
    int32_t immJ = ((int32_t)(in & 0x80000000) >> 11) | (in & 0xff000) |
                   ((in >> 9) & 0x800) | ((in >> 20) & 0x7fe);
    uint32_t a = x[rs1], b = x[rs2];
    uint32_t next = pc + 4;
    bool wr = false;
    uint32_t val = 0;

    switch (op) {
      case 0x37: wr = true; val = immU; break;                     // LUI
      case 0x17: wr = true; val = pc + immU; break;                // AUIPC
      case 0x6f: wr = true; val = pc + 4; next = pc + immJ; r.is_ctrl = true; break;
      case 0x67: wr = true; val = pc + 4; next = (a + immI) & ~1u; r.is_ctrl = true; break;
      case 0x63: {
        bool t = false, legal = true;
        switch (f3) {
          case 0: t = a == b; break;
          case 1: t = a != b; break;
          case 4: t = (int32_t)a < (int32_t)b; break;
          case 5: t = (int32_t)a >= (int32_t)b; break;
          case 6: t = a < b; break;
          case 7: t = a >= b; break;
          default: legal = false;
        }
        if (legal) { r.is_ctrl = true; if (t) next = pc + immB; }
        break;
      }
      case 0x03:
        if (f3 == 2) { wr = true; val = dread(a + immI); r.is_load = true; }
        break;
      case 0x23:
        if (f3 == 2) {
          r.is_store = true;
          r.st_addr = (a + immS) & ~3u;
          r.st_data = b;
          dwrite(r.st_addr, b);
        }
        break;
      case 0x13: {
        wr = true;
        uint32_t sh = immI & 0x1f;
        switch (f3) {
          case 0: val = a + immI; break;
          case 2: val = (int32_t)a < immI; break;
          case 3: val = a < (uint32_t)immI; break;
          case 4: val = a ^ immI; break;
          case 6: val = a | immI; break;
          case 7: val = a & immI; break;
          case 1: val = a << sh; break;
          case 5: val = (f7 & 0x20) ? (uint32_t)((int32_t)a >> sh) : (a >> sh); break;
        }
        break;
      }
      case 0x33:
        if (f7 == 0x01) {
          r.is_mul = true;
          int64_t sa = (int32_t)a, sb = (int32_t)b;
          uint64_t ua = a, ub = b;
          switch (f3) {
            case 0: wr = true; val = (uint32_t)(sa * sb); break;
            case 1: wr = true; val = (uint32_t)((sa * sb) >> 32); break;
            case 2: wr = true; val = (uint32_t)((uint64_t)(sa * (int64_t)ub) >> 32); break;
            case 3: wr = true; val = (uint32_t)((ua * ub) >> 32); break;
            default: r.is_mul = false; break;  // DIV/REM not implemented -> NOP
          }
        } else {
          wr = true;
          switch (f3) {
            case 0: val = (f7 & 0x20) ? a - b : a + b; break;
            case 1: val = a << (b & 31); break;
            case 2: val = (int32_t)a < (int32_t)b; break;
            case 3: val = a < b; break;
            case 4: val = a ^ b; break;
            case 5: val = (f7 & 0x20) ? (uint32_t)((int32_t)a >> (b & 31)) : (a >> (b & 31)); break;
            case 6: val = a | b; break;
            case 7: val = a & b; break;
          }
        }
        break;
      case 0x73: r.halt = true; next = pc; break;                   // ECALL/EBREAK
      default: break;                                               // NOP
    }

    if (wr && rd != 0) {
      x[rd] = val;
      r.we = true;
      r.rd = rd;
      r.value = val;
    }
    pc = next;
    return r;
  }
};
