# Simulation du PE événementiel — iverilog, aucune licence requise.
IVERILOG ?= $(HOME)/iverilog/bin/iverilog
VVP      ?= $(HOME)/iverilog/bin/vvp
GGUF     ?= ../../../Qtrinet/models/Qwen2.5-0.5B-Q8_0.gguf
SOURCES  ?= 64

.PHONY: all data sim clean

all: sim

data:
	LD_PRELOAD=/usr/lib64/libopenblas.so.0 python3 ../tools/gen_events.py \
	    $(GGUF) blk.0.ffn_gate.weight --sources $(SOURCES) --out .

sim: data
	$(IVERILOG) -g2012 -o /tmp/sim_pe ../rtl/event_pe.sv ../tb/tb_event_pe.sv
	$(VVP) /tmp/sim_pe

clean:
	rm -f events.hex expect.hex counts.hex xvals.hex meta.txt

# --- chaîne complète : image DDR3 → lecteur → PE ---
FULL := $(HOME)/iverilog/bin/iverilog
VV   := $(HOME)/iverilog/bin/vvp

.PHONY: image full

image:
	LD_PRELOAD=/usr/lib64/libopenblas.so.0 python3 ../tools/pack_lists.py \
	    $(GGUF) blk.0.ffn_gate.weight --sources $(SOURCES) --out .

full: image
	$(FULL) -g2012 -o /tmp/sim_rd ../rtl/event_reader.sv ../rtl/event_pe.sv \
	    ../tb/ddr3_model.sv ../tb/tb_event_reader.sv
	$(VV) /tmp/sim_rd
