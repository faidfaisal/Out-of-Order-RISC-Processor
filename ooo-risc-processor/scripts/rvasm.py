#!/usr/bin/env python3
"""
rvasm.py - minimal two-pass RV32IM-subset assembler for this project.

Produces two $readmemh images (one 32-bit word per line):
    <out>.imem.hex   instruction memory (address 0 = first .text instruction)
    <out>.dmem.hex   data memory        (address 0 = first .data word)

Supported
  sections : .text  .data
  data     : .word v[, v...]   .space <bytes>   .align <log2>
  instrs   : lui auipc jal jalr beq bne blt bge bltu bgeu lw sw
             addi slti sltiu xori ori andi slli srli srai
             add sub sll slt sltu xor srl sra or and
             mul mulh mulhsu mulhu  ecall ebreak
  pseudo   : nop li la mv not neg j jr ret call beqz bnez bgtz blez bltz bgez
             bgt ble bgtu bleu halt(=ecall)
  operands : x0..x31 or ABI names, decimal/hex immediates, labels,
             %hi(sym) / %lo(sym), char literals not supported

usage: rvasm.py input.s -o build/prog
"""
import argparse
import re
import sys

ABI = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4, "t0": 5, "t1": 6, "t2": 7,
    "s0": 8, "fp": 8, "s1": 9, "a0": 10, "a1": 11, "a2": 12, "a3": 13, "a4": 14,
    "a5": 15, "a6": 16, "a7": 17, "s2": 18, "s3": 19, "s4": 20, "s5": 21,
    "s6": 22, "s7": 23, "s8": 24, "s9": 25, "s10": 26, "s11": 27, "t3": 28,
    "t4": 29, "t5": 30, "t6": 31,
}

R_TYPE = {  # name: (funct7, funct3)
    "add": (0x00, 0), "sub": (0x20, 0), "sll": (0x00, 1), "slt": (0x00, 2),
    "sltu": (0x00, 3), "xor": (0x00, 4), "srl": (0x00, 5), "sra": (0x20, 5),
    "or": (0x00, 6), "and": (0x00, 7),
    "mul": (0x01, 0), "mulh": (0x01, 1), "mulhsu": (0x01, 2), "mulhu": (0x01, 3),
}
I_ALU = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
SHIFT_I = {"slli": (0x00, 1), "srli": (0x00, 5), "srai": (0x20, 5)}
BRANCH = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}


class AsmError(Exception):
    pass


def reg(tok):
    t = tok.strip().lower()
    if t in ABI:
        return ABI[t]
    m = re.fullmatch(r"x(\d+)", t)
    if m and int(m.group(1)) < 32:
        return int(m.group(1))
    raise AsmError(f"bad register '{tok}'")


def split_operands(s):
    return [p.strip() for p in s.split(",")] if s.strip() else []


def fits_signed(v, bits):
    return -(1 << (bits - 1)) <= v < (1 << (bits - 1))


def hi_lo(v):
    v &= 0xFFFFFFFF
    hi = ((v + 0x800) >> 12) & 0xFFFFF
    lo = v - (hi << 12)
    lo = ((lo + 0x800) & 0xFFF) - 0x800
    return hi, lo


class Assembler:
    def __init__(self):
        self.symbols = {}
        self.text = []   # (addr, mnemonic, operands, lineno, src)
        self.data = []   # word values (int or label refs resolved later)

    # ------------------------------------------------------------------ values
    def value(self, tok):
        tok = tok.strip()
        m = re.fullmatch(r"%(hi|lo)\((.+)\)", tok)
        if m:
            hi, lo = hi_lo(self.value(m.group(2)))
            return hi if m.group(1) == "hi" else lo
        m = re.fullmatch(r"([A-Za-z_.][\w.]*)\s*([+-])\s*(.+)", tok)
        if m and m.group(1) in self.symbols:
            off = self.value(m.group(3))
            return self.symbols[m.group(1)] + (off if m.group(2) == "+" else -off)
        if tok in self.symbols:
            return self.symbols[tok]
        try:
            return int(tok, 0)
        except ValueError:
            raise AsmError(f"undefined symbol or bad number '{tok}'")

    # ------------------------------------------------------------ expansion
    def expand(self, mn, ops):
        """Expand pseudo-instructions. Returns list of (mnemonic, operands)."""
        if mn == "nop":
            return [("addi", ["x0", "x0", "0"])]
        if mn == "halt":
            return [("ecall", [])]
        if mn == "mv":
            return [("addi", [ops[0], ops[1], "0"])]
        if mn == "not":
            return [("xori", [ops[0], ops[1], "-1"])]
        if mn == "neg":
            return [("sub", [ops[0], "x0", ops[1]])]
        if mn == "j":
            return [("jal", ["x0", ops[0]])]
        if mn == "jr":
            return [("jalr", ["x0", ops[0], "0"])]
        if mn == "ret":
            return [("jalr", ["x0", "ra", "0"])]
        if mn == "call":
            return [("jal", ["ra", ops[0]])]
        if mn == "beqz":
            return [("beq", [ops[0], "x0", ops[1]])]
        if mn == "bnez":
            return [("bne", [ops[0], "x0", ops[1]])]
        if mn == "blez":
            return [("bge", ["x0", ops[0], ops[1]])]
        if mn == "bgez":
            return [("bge", [ops[0], "x0", ops[1]])]
        if mn == "bltz":
            return [("blt", [ops[0], "x0", ops[1]])]
        if mn == "bgtz":
            return [("blt", ["x0", ops[0], ops[1]])]
        if mn == "bgt":
            return [("blt", [ops[1], ops[0], ops[2]])]
        if mn == "ble":
            return [("bge", [ops[1], ops[0], ops[2]])]
        if mn == "bgtu":
            return [("bltu", [ops[1], ops[0], ops[2]])]
        if mn == "bleu":
            return [("bgeu", [ops[1], ops[0], ops[2]])]
        if mn == "li":
            v = self.value(ops[1])
            if fits_signed(v, 12):
                return [("addi", [ops[0], "x0", str(v)])]
            hi, lo = hi_lo(v)
            out = [("lui", [ops[0], str(hi)])]
            if lo:
                out.append(("addi", [ops[0], ops[0], str(lo)]))
            return out
        if mn == "la":
            return [("lui", [ops[0], f"%hi({ops[1]})"]),
                    ("addi", [ops[0], ops[0], f"%lo({ops[1]})"])]
        return [(mn, ops)]

    # ---------------------------------------------------------------- pass 1
    def pass1(self, lines):
        section = "text"
        pc = 0
        daddr = 0
        for lineno, raw in enumerate(lines, 1):
            line = re.split(r"#|//", raw, maxsplit=1)[0].strip()
            while True:
                m = re.match(r"([A-Za-z_.][\w.]*)\s*:\s*(.*)", line)
                if not m:
                    break
                label = m.group(1)
                if label in self.symbols:
                    raise AsmError(f"line {lineno}: duplicate label '{label}'")
                self.symbols[label] = pc if section == "text" else daddr
                line = m.group(2).strip()
            if not line:
                continue
            parts = line.split(None, 1)
            mn = parts[0].lower()
            rest = parts[1] if len(parts) > 1 else ""
            if mn in (".text",):
                section = "text"
                continue
            if mn in (".data",):
                section = "data"
                continue
            if mn in (".globl", ".global", ".section", ".type", ".size", ".equ"):
                if mn == ".equ":
                    name, val = split_operands(rest)
                    self.symbols[name] = int(val, 0)
                continue
            if section == "data":
                if mn == ".word":
                    for v in split_operands(rest):
                        self.data.append((daddr, v, lineno))
                        daddr += 4
                elif mn == ".space":
                    n = int(rest, 0)
                    for _ in range((n + 3) // 4):
                        self.data.append((daddr, "0", lineno))
                        daddr += 4
                elif mn == ".align":
                    a = 1 << int(rest, 0)
                    while daddr % a:
                        self.data.append((daddr, "0", lineno))
                        daddr += 4
                else:
                    raise AsmError(f"line {lineno}: unknown data directive '{mn}'")
                continue
            for emn, eops in self.expand(mn, split_operands(rest)):
                self.text.append((pc, emn, eops, lineno, raw.rstrip()))
                pc += 4

    # ---------------------------------------------------------------- pass 2
    def encode(self, pc, mn, ops, lineno):
        def imm_check(v, bits, what):
            if not fits_signed(v, bits):
                raise AsmError(f"line {lineno}: {what} {v} out of range")
            return v & ((1 << bits) - 1)

        def mem_operand(s):
            m = re.fullmatch(r"(.*)\((\w+)\)", s.strip())
            if not m:
                raise AsmError(f"line {lineno}: bad memory operand '{s}'")
            off = self.value(m.group(1)) if m.group(1).strip() else 0
            return off, reg(m.group(2))

        if mn in R_TYPE:
            f7, f3 = R_TYPE[mn]
            rd, rs1, rs2 = (reg(o) for o in ops)
            return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | 0x33
        if mn in I_ALU:
            rd, rs1 = reg(ops[0]), reg(ops[1])
            imm = imm_check(self.value(ops[2]), 12, "immediate")
            return (imm << 20) | (rs1 << 15) | (I_ALU[mn] << 12) | (rd << 7) | 0x13
        if mn in SHIFT_I:
            f7, f3 = SHIFT_I[mn]
            rd, rs1 = reg(ops[0]), reg(ops[1])
            sh = self.value(ops[2])
            if not 0 <= sh < 32:
                raise AsmError(f"line {lineno}: shift amount {sh}")
            return (f7 << 25) | (sh << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | 0x13
        if mn in ("lui", "auipc"):
            rd = reg(ops[0])
            imm = self.value(ops[1]) & 0xFFFFF
            return (imm << 12) | (rd << 7) | (0x37 if mn == "lui" else 0x17)
        if mn == "lw":
            rd = reg(ops[0])
            off, rs1 = mem_operand(ops[1])
            imm = imm_check(off, 12, "offset")
            return (imm << 20) | (rs1 << 15) | (2 << 12) | (rd << 7) | 0x03
        if mn == "sw":
            rs2 = reg(ops[0])
            off, rs1 = mem_operand(ops[1])
            imm = imm_check(off, 12, "offset")
            return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (2 << 12) | \
                   ((imm & 0x1F) << 7) | 0x23
        if mn in BRANCH:
            rs1, rs2 = reg(ops[0]), reg(ops[1])
            off = self.value(ops[2]) - pc
            if off % 2:
                raise AsmError(f"line {lineno}: misaligned branch target")
            imm = imm_check(off, 13, "branch offset")
            return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | (rs2 << 20) | \
                   (rs1 << 15) | (BRANCH[mn] << 12) | (((imm >> 1) & 0xF) << 8) | \
                   (((imm >> 11) & 1) << 7) | 0x63
        if mn == "jal":
            if len(ops) == 1:
                ops = ["ra", ops[0]]
            rd = reg(ops[0])
            off = self.value(ops[1]) - pc
            imm = imm_check(off, 21, "jump offset")
            return (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) | \
                   (((imm >> 11) & 1) << 20) | (((imm >> 12) & 0xFF) << 12) | (rd << 7) | 0x6F
        if mn == "jalr":
            if len(ops) == 1:
                ops = ["ra", ops[0], "0"]
            if len(ops) == 2 and "(" in ops[1]:
                off, rs1 = mem_operand(ops[1])
            else:
                rs1, off = reg(ops[1]), self.value(ops[2]) if len(ops) > 2 else 0
            rd = reg(ops[0])
            imm = imm_check(off, 12, "offset")
            return (imm << 20) | (rs1 << 15) | (rd << 7) | 0x67
        if mn == "ecall":
            return 0x00000073
        if mn == "ebreak":
            return 0x00100073
        raise AsmError(f"line {lineno}: unknown instruction '{mn}'")

    def assemble(self, src):
        self.pass1(src.splitlines())
        words = []
        listing = []
        for pc, mn, ops, lineno, raw in self.text:
            try:
                w = self.encode(pc, mn, ops, lineno)
            except AsmError:
                raise
            except Exception as e:  # noqa: BLE001
                raise AsmError(f"line {lineno}: cannot assemble '{raw.strip()}' ({e})")
            words.append(w & 0xFFFFFFFF)
            listing.append(f"{pc:08x}: {w & 0xFFFFFFFF:08x}    {mn} {', '.join(ops)}")
        data = []
        for _, v, lineno in self.data:
            try:
                data.append(self.value(v) & 0xFFFFFFFF)
            except AsmError as e:
                raise AsmError(f"line {lineno}: {e}")
        return words, data, listing


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source")
    ap.add_argument("-o", "--out", required=True, help="output prefix")
    ap.add_argument("--listing", action="store_true", help="write <out>.lst")
    args = ap.parse_args()
    asm = Assembler()
    try:
        words, data, listing = asm.assemble(open(args.source).read())
    except AsmError as e:
        sys.exit(f"{args.source}: error: {e}")
    if len(words) > 4096:
        sys.exit("program exceeds 16 KiB instruction memory")
    with open(args.out + ".imem.hex", "w") as f:
        f.write("\n".join(f"{w:08x}" for w in words) + "\n")
    with open(args.out + ".dmem.hex", "w") as f:
        f.write("\n".join(f"{w:08x}" for w in (data or [0])) + "\n")
    if args.listing:
        with open(args.out + ".lst", "w") as f:
            f.write("\n".join(listing) + "\n")


if __name__ == "__main__":
    main()
