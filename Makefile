# =============================================================================
# Out-of-Order RISC Processor - build, test and results flow
# =============================================================================
#   make            build the default (out-of-order) Verilator model
#   make lint       Verilator lint of all RTL
#   make test       full regression: cache unit test + ISS self-check +
#                   benchmarks + random programs, OoO and in-order configs
#   make results    regression + cache-size sweep + plots + README tables
#   make sim PROG=matmul [CONFIG=ooo|inorder] [TRACE_COMMITS=1]
#   make wave PROG=matmul          dump build/wave.vcd (open with GTKWave)
#   make clean
# =============================================================================

VERILATOR ?= verilator
PYTHON    ?= python3
CXX       ?= g++
SEEDS     ?= 100
PROG      ?= matmul
CONFIG    ?= ooo

RTL_SRCS := \
	rtl/core_pkg.sv \
	rtl/decoder.sv \
	rtl/fetch.sv \
	rtl/regfile.sv \
	rtl/rat.sv \
	rtl/rob.sv \
	rtl/reservation_station.sv \
	rtl/alu_unit.sv \
	rtl/mul_unit.sv \
	rtl/lsq.sv \
	rtl/cdb_arbiter.sv \
	rtl/dcache.sv \
	rtl/main_memory.sv \
	rtl/core_top.sv \
	rtl/soc_top.sv

BENCHES := $(basename $(notdir $(wildcard sw/bench/*.s)))
TB_CPP  := $(CURDIR)/tb/cpp/tb_soc.cpp
VFLAGS  := -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
           --x-assign fast --x-initial fast -O3
CFLAGS  := -O2 -std=c++17 -I$(CURDIR)/tb/cpp

.PHONY: all build lint sw iss iss-check test-cache test regress results sim wave clean help

all: build

help:
	@sed -n '1,14p' Makefile

# -----------------------------------------------------------------------------
# Verilator models: one binary per configuration
# -----------------------------------------------------------------------------
define VMODEL
build/$(1)/Vsoc_top: $(RTL_SRCS) tb/cpp/tb_soc.cpp tb/cpp/iss.h
	@mkdir -p build/$(1)
	$(VERILATOR) --cc --exe --build -j 0 $(VFLAGS) $(2) \
	  --top-module soc_top --Mdir build/$(1) -o Vsoc_top \
	  $(RTL_SRCS) $(TB_CPP) -CFLAGS "$(CFLAGS)"
endef

$(eval $(call VMODEL,ooo,-GIN_ORDER_ISSUE=0))
$(eval $(call VMODEL,inorder,-GIN_ORDER_ISSUE=1))
$(eval $(call VMODEL,ooo_trace,-GIN_ORDER_ISSUE=0 --trace))
$(foreach s,4 8 32 64,$(eval $(call VMODEL,ooo_s$(s),-GIN_ORDER_ISSUE=0 -GDC_SETS=$(s))))

MODELS       := build/ooo/Vsoc_top build/inorder/Vsoc_top
SWEEP_MODELS := $(foreach s,4 8 32 64,build/ooo_s$(s)/Vsoc_top)

build: build/ooo/Vsoc_top

lint:
	$(VERILATOR) --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
	  --top-module soc_top $(RTL_SRCS)

# -----------------------------------------------------------------------------
# Software: assembler + golden ISS
# -----------------------------------------------------------------------------
build/sw/%.imem.hex: sw/bench/%.s scripts/rvasm.py
	@mkdir -p build/sw
	$(PYTHON) scripts/rvasm.py $< -o build/sw/$* --listing

sw: $(foreach b,$(BENCHES),build/sw/$(b).imem.hex)

build/iss: tb/cpp/iss_main.cpp tb/cpp/iss.h
	@mkdir -p build
	$(CXX) -O2 -std=c++17 -Itb/cpp $< -o $@

iss: build/iss

iss-check: build/iss
	$(PYTHON) scripts/iss_diff.py --iss build/iss --seeds 50

# -----------------------------------------------------------------------------
# Tests
# -----------------------------------------------------------------------------
build/tb_dcache/Vtb_dcache: rtl/dcache.sv rtl/main_memory.sv tb/sv/tb_dcache.sv
	@mkdir -p build/tb_dcache
	$(VERILATOR) --binary --timing -j 0 -Wno-fatal -Wno-lint -Wno-style \
	  --top-module tb_dcache --Mdir build/tb_dcache -o Vtb_dcache \
	  rtl/dcache.sv rtl/main_memory.sv tb/sv/tb_dcache.sv

test-cache: build/tb_dcache/Vtb_dcache
	./build/tb_dcache/Vtb_dcache

regress: $(MODELS) build/iss sw
	$(PYTHON) scripts/run_regression.py --seeds $(SEEDS)

test: test-cache iss-check regress

results: $(MODELS) $(SWEEP_MODELS) build/iss sw
	$(PYTHON) scripts/run_regression.py --seeds $(SEEDS) --sweep
	$(PYTHON) scripts/make_plots.py
	$(PYTHON) scripts/update_readme.py

# -----------------------------------------------------------------------------
# Single runs
# -----------------------------------------------------------------------------
sim: build/$(CONFIG)/Vsoc_top build/sw/$(PROG).imem.hex
	./build/$(CONFIG)/Vsoc_top --imem build/sw/$(PROG).imem.hex \
	  --dmem build/sw/$(PROG).dmem.hex --name $(PROG) --config $(CONFIG) \
	  $(if $(TRACE_COMMITS),--trace-commits,)

wave: build/ooo_trace/Vsoc_top build/sw/$(PROG).imem.hex
	./build/ooo_trace/Vsoc_top --imem build/sw/$(PROG).imem.hex \
	  --dmem build/sw/$(PROG).dmem.hex --name $(PROG) --vcd build/wave.vcd
	@echo "waveform: build/wave.vcd"

clean:
	rm -rf build
