#!/usr/bin/env python3
"""
iss_diff.py - differential test of the C++ golden model against pyiss.py
and of every benchmark against expected.py.

usage: iss_diff.py --iss build/iss [--seeds 25]
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import expected  # noqa: E402
import pyiss     # noqa: E402


def sh(cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def assemble(src, out):
    sh([sys.executable, os.path.join(HERE, "rvasm.py"), src, "-o", out])


def diff(iss, prefix):
    imem, dmem = prefix + ".imem.hex", prefix + ".dmem.hex"
    cpp = sh([iss, "--imem", imem, "--dmem", dmem, "--trace"]).split("\n")
    cpp = [l for l in cpp if l]
    py, _, _ = pyiss.run(pyiss.load(imem, 4096, 0x13), pyiss.load(dmem, 16384, 0))
    for i, (c, p) in enumerate(zip(cpp, py)):
        if c != p:
            return f"retirement {i}: c++ '{c}' vs python '{p}'"
    if len(cpp) != len(py):
        return f"length differs: c++ {len(cpp)} vs python {len(py)}"
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--iss", default=os.path.join(ROOT, "build", "iss"))
    ap.add_argument("--seeds", type=int, default=25)
    a = ap.parse_args()
    bdir = os.path.join(ROOT, "build", "isscheck")
    os.makedirs(bdir, exist_ok=True)
    fails = 0

    for name, fn in expected.EXPECTED.items():
        pre = os.path.join(bdir, name)
        assemble(os.path.join(ROOT, "sw", "bench", name + ".s"), pre)
        out = sh([a.iss, "--imem", pre + ".imem.hex", "--dmem", pre + ".dmem.hex"])
        a0 = int(out.split("a0=")[1].split()[0])
        err = diff(a.iss, pre)
        ok = a0 == fn() and err is None
        fails += not ok
        print(f"  {'PASS' if ok else 'FAIL'}  {name:16s} a0={a0:<12d} expected={fn():<12d} {err or ''}")

    for seed in range(1, a.seeds + 1):
        src = os.path.join(bdir, f"rand{seed}.s")
        sh([sys.executable, os.path.join(HERE, "gen_random.py"), "--seed", str(seed), "-o", src])
        pre = os.path.join(bdir, f"rand{seed}")
        assemble(src, pre)
        err = diff(a.iss, pre)
        fails += err is not None
        if err:
            print(f"  FAIL  rand seed {seed}: {err}")
    print(f"  {a.seeds} random programs: C++ ISS and Python ISS traces compared")
    print("ISS self-check:", "PASS" if fails == 0 else f"FAIL ({fails})")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
