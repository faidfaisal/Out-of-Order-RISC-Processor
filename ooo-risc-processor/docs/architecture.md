# Architecture notes

Signal-level reference for the out-of-order core. See the [README](../README.md) for the overview.

## 1. Data structures

### Micro-op (`uop_t`, produced by `decoder`)

| Field | Meaning |
|---|---|
| `fu` | `FU_ALU`, `FU_MUL`, `FU_LSU` or `FU_NONE` (halt) |
| `op` | ALU / branch / multiply operation |
| `use_rs1`, `use_rs2` | operand comes from a register |
| `src1_pc`, `src2_imm` | operand A = PC (AUIPC), operand B = immediate |
| `writes_rd` | destination is written (forced to 0 when `rd == x0`) |
| `is_load`, `is_store`, `is_ctrl`, `is_halt` | instruction class |
| `pred_taken` | prediction made by the fetch pre-decoder |

### Operand (`opnd_t`)

`{rdy, tag, val}`: either a value (`rdy = 1`) or the ROB tag of the producer (`rdy = 0`).
The helper `wakeup()` in `core_pkg` fills a waiting operand from a matching CDB packet.

### ROB entry

| Field | Set at | Meaning |
|---|---|---|
| `valid` | dispatch | entry in use |
| `done` | CDB / store-ready / dispatch (halt) | result available |
| `issued` | issue / CDB | instruction has left its scheduler (in-order baseline only) |
| `pc`, `rd`, `wr` | dispatch | retirement trace and register write |
| `value` | CDB | speculative result |
| `store`, `halt`, `ctrl` | dispatch | retirement behaviour |
| `mispred`, `redirect` | CDB | branch outcome and correct next PC |

### CDB packet (`cdb_t`)

`{valid, tag, value, mispredict, redirect_pc}`. Only the ALU sets `mispredict`.

## 2. Rename and dispatch

For each source register the RAT returns `{busy, tag}`. The operand is resolved in this order:

1. `rs == x0` or not a register source: constant / PC / immediate, ready.
2. `busy == 0`: architectural register file, ready.
3. `ROB[tag].done`: value from the ROB, ready.
4. CDB is broadcasting `tag` this cycle: bypassed value, ready.
5. Otherwise: wait on `tag`.

Dispatch requires a free ROB entry and a free slot in the target station (ALU RS, MUL RS or LSQ).
It is blocked during a flush and after the halt has retired. The RAT entry of `rd` is updated in
the same cycle; a same-cycle retirement of the old producer does not clear the new mapping.

## 3. Scheduling

Each reservation station computes, every cycle, the woken-up view of its entries (`eff[]`,
registered operands plus this cycle's CDB). An entry is eligible when both operands are ready in
`eff`. The oldest eligible entry is selected using `age = tag - rob_head` (modulo the ROB size),
and it issues if its functional unit can accept (`fu_ready`). With `IN_ORDER=1` an entry is only
eligible if its tag equals the ROB's oldest un-issued entry, which yields an in-order-issue
machine with identical latencies for comparison.

Timing of a dependent pair of single-cycle ALU operations:

| Cycle | Producer P | Consumer C |
|---|---|---|
| t | issues to ALU | waiting on P's tag |
| t+1 | result in ALU output register, broadcast on CDB | woken by CDB bypass, issues |
| t+2 | ROB entry done | result broadcast |

## 4. Functional units and arbitration

| Unit | Latency | Accepts new op when |
|---|---|---|
| ALU | 1 | output register empty or being granted |
| Multiplier | 4 (non-pipelined) | idle and output register empty or being granted |
| LSU | 2 cycles on a hit (request, lookup), + miss time | LSQ head ready, cache ready |

The CDB arbiter grants LSU > MUL > ALU. The LSU always wins, so its output register never holds a
result for more than one cycle. A unit that loses keeps its result and retries; such cycles are
counted as `cdb_conflicts`.

## 5. Load/store queue

States: `IDLE`, `LD_WAIT`, `ST_WAIT`, `DISCARD`.

- `IDLE`, head is a load with a known base address: send a read; `ld_issue` notifies the ROB.
- `IDLE`, head is a store that has reported ready and is at the ROB head: send a write.
- `LD_WAIT`: on the cache response, latch the data into the output register and pop the head.
- `ST_WAIT`: on the write acknowledge, pop the head and assert `store_done`; the ROB retires the
  store in the same cycle.
- Flush during `LD_WAIT`: go to `DISCARD` and drop the response when it arrives.

A store cannot be in `ST_WAIT` during a flush, because a flush only happens when a branch is at the
ROB head, and a store in `ST_WAIT` is itself at the ROB head.

## 6. D-cache

| State | Action |
|---|---|
| `IDLE` | accept a request (or start a flush) |
| `LOOKUP` | compare tags in both ways; hit: respond, update data/dirty/LRU; miss: choose victim |
| `WB_REQ` / `WB_WAIT` | write the dirty victim line to memory |
| `RF_REQ` / `RF_WAIT` | read the requested line, install it clean, replay `LOOKUP` |
| `FL_SCAN` / `FL_REQ` / `FL_WAIT` | walk all sets and ways, write back dirty lines |
| `FL_DONE` | hold `flush_done` until `flush_req` drops |

Miss latency with the default 10-cycle memory: about 13 cycles for a clean victim and about 24
cycles for a dirty victim, measured from the request to the response.

## 7. Recovery

When the ROB head is done and has `mispred = 1`, it retires (writing `rd` for JAL/JALR) and
asserts `flush` with `redirect`. On that clock edge:

- the ROB, both reservation stations, the LSQ and all unit output registers are cleared;
- the RAT is cleared (every architectural register now lives in the register file);
- fetch loads the redirect PC and invalidates IF/ID.

## 8. Performance counters

| Counter | Increments when |
|---|---|
| `perf_cycles` | every cycle until the halt retires |
| `perf_instret` | an instruction retires |
| `perf_branches` | a branch, JAL or JALR retires |
| `perf_mispredicts` | a retiring control instruction was mispredicted |
| `perf_loads` / `perf_stores` | a load is sent to the cache / a store retires |
| `perf_stall_rob` / `_rs` / `_lsq` | a valid instruction cannot dispatch because that structure is full |
| `perf_cdb_conflicts` | the ALU or multiplier has a result but loses arbitration |
| `perf_dc_hits` / `_misses` / `_writebacks` | D-cache events (replayed lookups after a refill are not counted as hits) |
