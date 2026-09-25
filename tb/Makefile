# =============================================================================
# Makefile — FPGA-Stratix-V / Kernels NIPADA
# Simulateur : Questa FSE (inclus Quartus Prime Pro 26.1)
# cocotb     : 2.0.1 (pip install cocotb)
#
# Variables d'environnement requises (ou surcharger ici) :
#   NIPADA_SIM_DIR   — chemin vers les .mem et .json générés par Panini-Research
#                      ex: ~/GitHub/Panini-Research/nipada/fpga/sim
#
# Usage :
#   make sim    — Kernel 1 : v14_l2_distance (L2 V14)
#   make sim2   — Kernel 2 : v14_graph_dijkstra (Bellman-Ford)
#   make clean  — nettoyage
# =============================================================================

SIM              ?= questa
TOPLEVEL_LANG    ?= verilog
QUESTA_BIN       ?= $(HOME)/altera_pro/26.1/questa_fse/bin

# Répertoires
RTL_DIR          := $(abspath ../rtl)
NIPADA_SIM_DIR   ?= $(abspath ../../Panini-Research/nipada/fpga/sim)

# ── Variables exportées (cocotb : flow Questa QIS/Qrun) ──────────────────────
# IMPORTANT : cocotb ne connaît pas QUESTA_BIN. Il localise vsim/qrun/vis via
# MODELSIM_BIN_DIR, sinon via le PATH. Sans l'un des deux, la détection de
# version échoue (« test: allexportoff: integer expected ») puis :
#   Makefile.questa-qisqrun:21: *** Unable to locate command >qrun<. Stop.
export SIM
export TOPLEVEL_LANG
export QUESTA_BIN
export MODELSIM_BIN_DIR := $(QUESTA_BIN)
export PATH := $(QUESTA_BIN):$(PATH)

# ── Kernel 1 ──────────────────────────────────────────────────────────────────
export TOPLEVEL          = v14_l2_distance
export COCOTB_TEST_MODULES = tb_v14_l2_distance
export COCOTB_TOPLEVEL   = v14_l2_distance
export VERILOG_SOURCES   = $(RTL_DIR)/v14_l2_distance.sv

.PHONY: all sim sim2 clean wave

all: sim

sim:
	@echo "=== Kernel 1 — v14_l2_distance (Questa FSE + cocotb) ==="
	@[ -d "$(NIPADA_SIM_DIR)" ] || (echo "ERROR: NIPADA_SIM_DIR introuvable: $(NIPADA_SIM_DIR)" && exit 1)
	@[ -f "$(NIPADA_SIM_DIR)/vectors_v14_l2.json" ] || (echo "ERROR: vectors_v14_l2.json absent. Lancer gen_sim_vectors.py dans Panini-Research." && exit 1)
	NIPADA_SIM_DIR=$(NIPADA_SIM_DIR) \
	$(MAKE) -f $(shell cocotb-config --makefiles)/Makefile.sim SIM_BUILD=sim_build_k1

# ── Kernel 2 ──────────────────────────────────────────────────────────────────
sim2:
	@echo "=== Kernel 2 — v14_graph_dijkstra (Questa FSE + cocotb) ==="
	@[ -d "$(NIPADA_SIM_DIR)" ] || (echo "ERROR: NIPADA_SIM_DIR introuvable: $(NIPADA_SIM_DIR)" && exit 1)
	@[ -f "$(NIPADA_SIM_DIR)/graph_sub334_meta.json" ] || (echo "ERROR: graph_sub334_meta.json absent. Lancer gen_graph_mem.py dans Panini-Research." && exit 1)
	TOPLEVEL=v14_graph_dijkstra \
	COCOTB_TEST_MODULES=tb_v14_graph_dijkstra \
	COCOTB_TOPLEVEL=v14_graph_dijkstra \
	VERILOG_SOURCES=$(RTL_DIR)/v14_graph_dijkstra.sv \
	NIPADA_SIM_DIR=$(NIPADA_SIM_DIR) \
	$(MAKE) -f $(shell cocotb-config --makefiles)/Makefile.sim SIM_BUILD=sim_build_k2

clean:
	rm -rf sim_build_k1 sim_build_k2 __pycache__ results.xml *.wlf transcript vsim.wlf

wave:
	$(QUESTA_BIN)/vsim -view vsim.wlf &
