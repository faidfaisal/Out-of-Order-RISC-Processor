<div align="center">

# FPGA Digital Beamforming Engine

**A real-time, fully pipelined delay-and-sum / phase-shift beamformer in SystemVerilog**

*Steer a sensor array electronically: no moving parts, one beam sample per clock.*

[![CI](https://github.com/faidfaisal/fpga-digital-beamformer/actions/workflows/ci.yml/badge.svg)](https://github.com/faidfaisal/fpga-digital-beamformer/actions/workflows/ci.yml)
![SystemVerilog](https://img.shields.io/badge/RTL-SystemVerilog-8B5CF6?style=flat-square)
![Vivado](https://img.shields.io/badge/Xilinx-Vivado-E01F27?style=flat-square&logo=xilinx&logoColor=white)
![Verilator](https://img.shields.io/badge/Sim-Verilator%20%7C%20XSim-06B6D4?style=flat-square)
![Python](https://img.shields.io/badge/Golden%20model-Python%20%2B%20NumPy-3776AB?style=flat-square&logo=python&logoColor=white)
![AXI](https://img.shields.io/badge/Interfaces-AXI4--Stream%20%7C%20AXI4--Lite-F59E0B?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-22C55E?style=flat-square)

<img src="docs/img/polar_steering.png" width="620" alt="Beam steering polar plot"/>

[Overview](#overview) •
[Architecture](#architecture) •
[Results](#results) •
[Verification](#verification) •
[Quick start](#quick-start) •
[Register map](#register-map) •
[Implementation](#fpga-implementation)

</div>

---

## Overview

Phased-array radar, 5G massive-MIMO, ultrasound imaging, sonar and radio astronomy all rely on the same idea: **combine many sensor channels coherently so the array "listens" in one direction and rejects others.** This repository contains a complete, parameterized hardware implementation of that idea, ready to sit between an ADC/JESD204 front end and a DMA back end on a Xilinx FPGA.

```
                     N_CH-1
    y[n]  =  sat (  round (  2^-(15+s)  ·   Σ    w_k · x_k[n − d_k]  ) )
                      k = 0
```

| Term | Hardware | Purpose |
|---|---|---|
| `d_k` | Programmable SRL delay line per channel | **True-time-delay** steering, so wideband pulses line up |
| `w_k` | Complex Q1.15 multiplier (4 × DSP48) | **Phase-shift** steering + **amplitude taper** (sidelobe control) |
| `Σ` | Pipelined binary adder tree, lossless bit growth | Coherent **accumulation** across the array |
| `s` | Runtime shifter + round-half-up + saturation | Output **normalization** with overflow protection |

### Highlights

- **Highly parallel MAC datapath:** `N_CH` complex multiply-accumulates per clock, with every multiplier registered for clean DSP48 inference (A/B → M → P).
- **Configurable phase shifting, delay and accumulation:** weights, delays and output scale are all runtime-programmable over AXI4-Lite.
- **Glitch-free beam switching:** shadow registers are copied to the active set in one cycle on `COMMIT`, so the beam never runs on a half-updated steering vector.
- **Full throughput with back-pressure:** a free-running pipeline plus credit-based flow control into an output FIFO means there is no high-fanout clock enable and no combinational `tready` path.
- **Bit-accurate golden model:** a Python model reproduces the RTL arithmetic exactly; the testbench checks **every output bit** of every sample.
- **Parameterized:** `N_CH`, `DATA_W` and `MAX_DELAY` are top-level parameters. The adder tree zero-pads to the next power of two automatically.
- **Software included:** C driver (`sw/`) for Zynq or MicroBlaze that computes ULA steering weights and programs the core.

---

## Architecture

<p align="center"><img src="docs/img/architecture.png" width="900" alt="Datapath block diagram"/></p>

### Pipeline

| Stage | Module | Latency | Notes |
|---|---|:---:|---|
| Channel delay | [`bf_delay_line`](rtl/bf_delay_line.sv) | 1 | Non-resettable shift register + variable tap → `SRLC32E` |
| Complex weight | [`bf_cmult`](rtl/bf_cmult.sv) | 3 | `(a+jb)(c+jd)`, 4 real multipliers, full-precision 33-bit result |
| Coherent sum | [`bf_adder_tree`](rtl/bf_adder_tree.sv) | log₂N | One register per level, +1 bit per level, never overflows |
| Scale & clip | [`bf_round_sat`](rtl/bf_round_sat.sv) | 2 | Round-half-up, `>>> (15+s)`, saturate to 16 bits, flag saturation |
| Output buffer | [`bf_out_fifo`](rtl/bf_out_fifo.sv) | 1 | 32-deep FWFT LUT-RAM FIFO, absorbs sink back-pressure |
| **Total (N = 8)** | [`beamformer_top`](rtl/beamformer_top.sv) | **10** | Readable at run time from the `LATENCY` register |

### Fixed-point budget (default parameters)

| Signal | Format | Width |
|---|---|:---:|
| Input I / Q | signed integer | 16 |
| Weight Re / Im | signed Q1.15 | 16 |
| Complex product | full precision | 33 |
| Adder-tree output (N = 8) | full precision | 36 |
| Beam output I / Q | rounded, saturated | 16 |

No bits are dropped until the single, explicit rounding point at the end. Quantization error is bounded to **±0.5 LSB** of the output (checked by `tests/test_model.py`).

### Flow control

```
 s_axis_tready (registered) = credits_in_use < FIFO_DEPTH
 credits_in_use  +1 on every accepted input beat, −1 on every output beat
```

Every sample admitted into the pipeline is guaranteed a FIFO slot when it comes out, so the DSP pipeline never has to stall. This keeps the clock-enable fanout off the critical path. `tlast` travels down a matched-latency sideband so frame boundaries are preserved.

More detail is in **[docs/architecture.md](docs/architecture.md)**.

---

## Results

All "fixed-point" results below come from the **bit-accurate model**, which the RTL is verified to match sample-for-sample.

<table>
<tr>
<td width="50%"><img src="docs/img/beam_pattern.png" alt="Beam pattern"/></td>
<td width="50%"><img src="docs/img/fixed_vs_float.png" alt="Fixed vs float"/></td>
</tr>
<tr>
<td><b>Apodization.</b> An 8-element ULA steered to +30°. A Hamming taper trades main-lobe width for much lower sidelobes than uniform weighting (about −13 dB for uniform vs. about −34 dB here).</td>
<td><b>Arithmetic fidelity.</b> The arrival angle is swept and the output power is measured from the hardware-exact model. It tracks floating-point theory through the main lobe, the sidelobes and the nulls.</td>
</tr>
<tr>
<td><img src="docs/img/true_time_delay.png" alt="True time delay"/></td>
<td><img src="docs/img/array_gain_spectrum.png" alt="Array gain"/></td>
</tr>
<tr>
<td><b>True-time delay.</b> A wideband chirp hits each element at a different time. Phase-only weights smear it out; the programmable delay lines realign it into a single coherent pulse.</td>
<td><b>Array gain.</b> Coherent combining of 8 channels lowers the noise floor by ≈ 10·log₁₀(8) ≈ 9 dB relative to a single element.</td>
</tr>
</table>

---

## Verification

```
 model/gen_vectors.py ──► tests/vectors/<case>/{config.txt, stim.hex, expected.hex}
                                       │
                                       ▼
 tb/tb_beamformer.sv : AXI4-Lite BFM ──► program beam ──► COMMIT
                       AXI4-S driver ──► DUT ──► scoreboard (bit-exact compare)
```

The self-checking testbench verifies:

- **every output sample, bit-exact,** against the golden model
- `tlast` alignment through the pipeline
- AXI4-Stream protocol: `tdata`/`tlast` stay stable while stalled
- measured latency == `LATENCY` register == model
- hardware `SAT_COUNT` == number of saturations predicted by the model
- `INFO` / `LATENCY` / shadow-register readback over AXI4-Lite

Each case runs **twice**: once at full rate, and once with random input bubbles and random output back-pressure (`+BP`).

| Test case | What it exercises |
|---|---|
| `broadside_uniform` | Baseline: 0° look direction, uniform weights |
| `steer_p30_hamming_interferer` | Signal at +30°, strong interferer at −20°, Hamming taper |
| `steer_m45_offaxis` | Beam steered away from the source, so the output must be suppressed |
| `true_time_delay_chirp` | Wideband chirp realigned by per-channel delay lines |
| `saturation_fullscale` | Full-scale coherent input with no normalization; saturation logic and counter |
| `random_stress` | Random data, weights, delays and shift; bit-accuracy corner cases |

The Python model has its own unit tests (`pytest`): rounding, saturation, delay semantics, look-direction accuracy, ±0.5 LSB agreement with floating point, coherent gain, and vector-file round-tripping.

---

## Quick start

**Requirements:** Python ≥ 3.9 (`numpy`, `matplotlib`, `pytest`), plus **Verilator ≥ 5.0** or **Vivado XSim**. Vivado is only needed for implementation.

```bash
git clone https://github.com/faidfaisal/fpga-digital-beamformer.git
cd fpga-digital-beamformer
pip install -r requirements.txt

make test                      # golden-model unit tests
make vectors                   # generate regression vectors
make sim                       # one case (Verilator)
make sim VEC=true_time_delay_chirp BP=1     # specific case with back-pressure
make regress                   # all cases × both flow-control modes
make regress SIM=xsim          # same, with Vivado XSim
make plots                     # regenerate the README figures
make impl PART=xc7a100tcsg324-1  # Vivado OOC synth + P&R + reports
```

<details>
<summary><b>Example simulation output</b></summary>

```
==============================================================
 FPGA Digital Beamformer - regression
   vectors      : tests/vectors/steer_p30_hamming_interferer
   back-pressure: off
==============================================================
  core INFO ok : N_CH=8 MAX_DELAY=32 LATENCY=10 cycles
  CH0 weight   : W_RE=2747 W_IM=0
--------------------------------------------------------------
  samples checked : 1024
  saturations     : 0 (expected 0)
  first-out lat.  : 10 cycles
  throughput      : 1.000 samples/clk
--------------------------------------------------------------
  *** PASS ***
==============================================================
```
</details>

### Programming a beam from software

```c
#include "beamformer.h"

bf_dev_t bf = { .base = (volatile uint32_t *)XPAR_BEAMFORMER_0_BASEADDR };

bf_init(&bf);                                   // probes INFO: N_CH, MAX_DELAY, LATENCY
bf_steer_ula(&bf, 30.0, 0.5, BF_TAPER_HAMMING); // +30°, λ/2 spacing, Hamming taper
bf_set_delay(&bf, 3, 7);                        // optional true-time delay on ch3
bf_commit(&bf);                                 // atomic, glitch-free switch
```

The C driver's weight quantization matches the Python model bit for bit.

---

## Register map

AXI4-Lite, 32-bit, byte addresses. Full definitions are in [`rtl/bf_pkg.sv`](rtl/bf_pkg.sv).

| Offset | Name | Access | Description |
|---|---|:---:|---|
| `0x000` | `CTRL` | W1P | `[0]` COMMIT: copy shadow → active · `[1]` CLR_SAT: clear the saturation counter |
| `0x004` | `INFO` | RO | `[31:24]` magic `0xBF` · `[23:16]` `N_CH` · `[15:0]` `MAX_DELAY` |
| `0x008` | `OUT_SHIFT` | RW* | `[5:0]` extra right shift after Q1.15 scaling (use log₂N for unity gain) |
| `0x00C` | `SAT_COUNT` | RO | Saturated output samples since the last clear |
| `0x010` | `LATENCY` | RO | Input-to-output latency in clocks |
| `0x040 + 8k` | `CH_WEIGHT[k]` | RW* | `[31:16]` W_IM · `[15:0]` W_RE (signed Q1.15) |
| `0x044 + 8k` | `CH_DELAY[k]` | RW* | `[15:0]` integer sample delay, clamped to `MAX_DELAY-1` |

<sub>* Shadow register: takes effect on the next `CTRL.COMMIT`.</sub>

### Stream interfaces

| Port | Width (N = 8) | Packing |
|---|:---:|---|
| `s_axis_tdata` | 256 | channel `k` at `[32k +: 32]` as `{Q[15:0], I[15:0]}` |
| `m_axis_tdata` | 32 | `{Q[15:0], I[15:0]}` of the beam output |
| `*_tlast` | 1 | forwarded with matched latency |

---

## FPGA implementation

`scripts/vivado_build.tcl` runs a non-project, **out-of-context** flow (the core is an IP block, so its 256-bit input bus is not bonded to pins). It runs synthesis, `opt`, `place`, `phys_opt` and `route`, then writes utilization, timing, power and DRC reports to `build/vivado/reports/`.

The timing constraint targets **250 MHz** (`constraints/beamformer_ooc.xdc`). At one beam sample per clock, that is **2 GS/s of aggregate complex input** (8 ch × 250 MS/s) and **8 G real multiplies/s**.

| Resource (N = 8, `MAX_DELAY` = 32) | By construction | Post-route (`make impl`) |
|---|:---:|:---:|
| DSP48 | 32 (4 per channel) | *see `summary.txt`* |
| SRL (delay lines) | 256 `SRLC32E` (8 ch × 32 bits) | *see `summary.txt`* |
| LUT / FF | n/a | *see `summary.txt`* |
| WNS @ 4.0 ns | n/a | *see `timing.rpt`* |

`make impl` also prints a one-line summary (WNS, estimated Fmax, LUT/FF/SRL/DSP counts) that you can paste here.

---

## Repository structure

```
fpga-digital-beamformer/
├── rtl/
│   ├── bf_pkg.sv              # register map & constants
│   ├── bf_delay_line.sv       # programmable SRL delay (true-time delay)
│   ├── bf_cmult.sv            # pipelined complex multiplier (phase + taper)
│   ├── bf_adder_tree.sv       # parameterized pipelined adder tree
│   ├── bf_round_sat.sv        # rounding / shift / saturation
│   ├── bf_axil_regs.sv        # AXI4-Lite shadow/active register file
│   ├── bf_out_fifo.sv         # output FIFO for back-pressure
│   ├── bf_core.sv             # N-channel datapath
│   └── beamformer_top.sv      # AXI wrappers + credit flow control
├── tb/
│   └── tb_beamformer.sv       # self-checking, vector-driven testbench
├── model/
│   ├── beamformer_model.py    # float reference + bit-accurate golden model
│   ├── gen_vectors.py         # regression vector generator
│   ├── plot_results.py        # README figures
│   └── draw_architecture.py   # block diagram
├── sw/
│   ├── beamformer.h           # C driver API
│   └── beamformer.c
├── tests/test_model.py        # pytest unit tests for the model
├── scripts/vivado_build.tcl   # OOC synth + P&R + reports
├── constraints/beamformer_ooc.xdc
├── docs/architecture.md       # detailed design notes
├── .github/workflows/ci.yml   # model tests + Verilator lint + RTL regression
└── Makefile
```

---

## Roadmap

- [ ] Fractional-delay (Farrow) filters for sub-sample true-time delay
- [ ] Multiple simultaneous beams sharing the delayed channel data
- [ ] Adaptive weights (MVDR / LMS) computed on the Zynq PS
- [ ] Hardware demo on a Zynq board with a synthetic array source in the PL
- [ ] AXI-Stream input CDC for ADC clock ≠ processing clock

---

## License

Released under the [MIT License](LICENSE).

<div align="center">

**Faid Faisal** · Computer Engineering @ Stony Brook University
[GitHub](https://github.com/faidfaisal)

</div>
