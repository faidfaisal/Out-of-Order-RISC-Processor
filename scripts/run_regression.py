#!/usr/bin/env python3
"""
run_regression.py - run every benchmark and N random programs on the RTL.

For each configuration (out-of-order and in-order-issue baseline) every
program is co-simulated against the golden ISS. Results are collected into
results/results.json; a short pass/fail summary is printed.

  --seeds N   number of constrained-random programs (default 100)
  --sweep     also run the D-cache size sweep (4..64 sets)
  --jobs J    parallel simulations (default: CPU count)
"""
import argparse
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
BUILD = os.path.join(ROOT, "build")
RAW = os.path.join(BUILD, "raw")

CONFIGS = {"ooo": "build/ooo/Vsoc_top", "inorder": "build/inorder/Vsoc_top"}
SWEEP = {4: "build/ooo_s4/Vsoc_top", 8: "build/ooo_s8/Vsoc_top",
         16: "build/ooo/Vsoc_top", 32: "build/ooo_s32/Vsoc_top",
         64: "build/ooo_s64/Vsoc_top"}
SWEEP_BENCHES = ["vector_sum", "memcpy", "matmul", "pointer_chase", "fib_recursive"]


def benches():
    return sorted(f[:-2] for f in os.listdir(os.path.join(ROOT, "sw", "bench")) if f.endswith(".s"))


def assemble(src, prefix):
    subprocess.run([sys.executable, os.path.join(HERE, "rvasm.py"), src, "-o", prefix],
                   check=True)


def iss_profile(prefix):
    out = os.path.join(RAW, os.path.basename(prefix) + ".iss.json")
    subprocess.run([os.path.join(BUILD, "iss"), "--imem", prefix + ".imem.hex",
                    "--dmem", prefix + ".dmem.hex", "--json", out],
                   check=True, capture_output=True)
    with open(out) as f:
        return json.load(f)


def simulate(binary, prefix, name, config):
    js = os.path.join(RAW, f"{name}.{config}.json")
    p = subprocess.run([os.path.join(ROOT, binary), "--imem", prefix + ".imem.hex",
                        "--dmem", prefix + ".dmem.hex", "--name", name,
                        "--config", config, "--json", js, "--quiet"],
                       capture_output=True, text=True)
    try:
        with open(js) as f:
            r = json.load(f)
    except (OSError, json.JSONDecodeError):
        r = {"name": name, "config": config, "pass": False,
             "reason": (p.stdout + p.stderr).strip()[-300:] or f"exit {p.returncode}"}
    if p.returncode != 0:
        r["pass"] = False
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=100)
    ap.add_argument("--sweep", action="store_true")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    a = ap.parse_args()

    os.makedirs(RAW, exist_ok=True)
    os.makedirs(os.path.join(BUILD, "rand"), exist_ok=True)
    os.makedirs(os.path.join(ROOT, "results"), exist_ok=True)

    # ---------------------------------------------------------------- programs
    progs = []
    for b in benches():
        pre = os.path.join(BUILD, "sw", b)
        assemble(os.path.join(ROOT, "sw", "bench", b + ".s"), pre)
        progs.append(("bench", b, pre))
    for s in range(1, a.seeds + 1):
        src = os.path.join(BUILD, "rand", f"rand{s}.s")
        subprocess.run([sys.executable, os.path.join(HERE, "gen_random.py"), "--seed", str(s),
                        "-o", src], check=True)
        pre = os.path.join(BUILD, "rand", f"rand{s}")
        assemble(src, pre)
        progs.append(("random", f"rand{s}", pre))

    jobs = []
    for kind, name, pre in progs:
        for cfg, binary in CONFIGS.items():
            jobs.append((kind, name, pre, cfg, binary))
    if a.sweep:
        for sets, binary in SWEEP.items():
            for b in SWEEP_BENCHES:
                jobs.append(("sweep", b, os.path.join(BUILD, "sw", b), f"sets{sets}", binary))

    print(f"running {len(jobs)} co-simulations on {a.jobs} workers ...")
    with ThreadPoolExecutor(a.jobs) as ex:
        results = list(ex.map(lambda j: (j[0], simulate(j[4], j[2], j[1], j[3])), jobs))

    # ---------------------------------------------------------------- collect
    out = {"benchmarks": {}, "random": {}, "sweep": {}, "profile": {}}
    for kind, r in results:
        if kind == "bench":
            out["benchmarks"].setdefault(r["name"], {})[r["config"]] = r
        elif kind == "random":
            out["random"].setdefault(r["config"], []).append(r)
        else:
            out["sweep"].setdefault(r["name"], {})[r["config"]] = r
    for b in benches():
        out["profile"][b] = iss_profile(os.path.join(BUILD, "sw", b))

    with open(os.path.join(ROOT, "results", "results.json"), "w") as f:
        json.dump(out, f, indent=2)

    # ---------------------------------------------------------------- report
    fails = [r for _, r in results if not r.get("pass")]
    print(f"\n{'benchmark':16s} {'config':8s} {'cycles':>9s} {'instr':>8s} {'IPC':>6s}  status")
    for b, cfgs in sorted(out["benchmarks"].items()):
        for c in CONFIGS:
            r = cfgs.get(c, {})
            print(f"{b:16s} {c:8s} {r.get('cycles', 0):9d} {r.get('instret', 0):8d} "
                  f"{r.get('ipc', 0):6.3f}  {'PASS' if r.get('pass') else 'FAIL'}")
    for c, rs in out["random"].items():
        n = sum(1 for r in rs if r.get("pass"))
        print(f"random programs [{c}]: {n}/{len(rs)} passed")
    for r in fails[:20]:
        print(f"  FAIL {r.get('name')} [{r.get('config')}]: {r.get('reason')}")
    print("REGRESSION:", "PASS" if not fails else f"FAIL ({len(fails)} failing runs)")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
