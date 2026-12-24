SEEDS ?= 300
JOBS  ?= 3

# The package must come first, because the other files import it.
RTL = rtl/rv32i_pkg.sv rtl/alu.sv rtl/regfile.sv rtl/decoder.sv rtl/core.sv
CPP = tb/tb.cpp iss/iss.cpp
SIM = obj_dir/sim

.PHONY: test build run wave clean

# sim returns non-zero on any mismatch, which makes make fail too.
test: $(SIM)
	rm -rf programs
	mkdir -p programs/random
	python3 gen_directed.py programs
	for s in $$(seq 1 $(SEEDS)); do \
		python3 gen_random.py $$s > programs/random/$$s.hex || exit 1; \
	done
	$(SIM) --cover programs/*.hex programs/random/*.hex

build: $(SIM)

$(SIM): $(RTL) $(CPP) iss/iss.h
	verilator --cc --exe --build -j $(JOBS) --trace -Wall --top-module core \
		-CFLAGS "-std=c++17 -Wall" $(RTL) $(CPP) -o sim

# One program, for example: make run HEX=programs/random/7.hex
run: $(SIM)
	$(SIM) $(HEX)

# The same, plus wave.vcd for gtkwave.
wave: $(SIM)
	$(SIM) --wave wave.vcd $(HEX)

clean:
	rm -rf obj_dir programs __pycache__ wave.vcd
