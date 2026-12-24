# RV32I five-stage pipeline

Study project. The first version was written with Claude (AI); I am working through it line by line and rewriting it.

A RISC-V RV32I core with IF, ID, EX, MEM and WB stages, forwarding, a load-use
stall and a branch flush. A C++ instruction set simulator (ISS) runs the same
program, and the testbench compares every instruction the core finishes.

## Files (a good reading order)
- `rtl/rv32i_pkg.sv` opcode and ALU constants
- `rtl/alu.sv`, `rtl/regfile.sv`, `rtl/decoder.sv` the building blocks
- `rtl/core.sv` the pipeline and hazard logic
- `iss/iss.h`, `iss/iss.cpp` the reference model
- `tb/tb.cpp` memory model, comparison, coverage counts
- `encode.py` instruction to hex, `gen_directed.py` 8 directed programs with
  hand-worked results, `gen_random.py` one random program per seed

## How to run
Needs Verilator, a C++17 compiler, make and python3.

    make test                                # directed + 300 random programs
    make test SEEDS=1000
    make run HEX=programs/random/7.hex       # one program
    make wave HEX=programs/load_use.hex      # also writes wave.vcd for gtkwave

`sim` returns non-zero on a mismatch, so `make` fails too. `make test` also
fails if an instruction, branch direction or hazard was never exercised.

## What is compared
For each instruction: pc, rd, value written, and for stores the address, data
and byte mask. At the end of a program: all of data memory.

## Tested result
Verilator 5.055, `make test` with seeds 1 to 300:

    308 programs, 0 failed, 106338 instructions compared, 158188 cycles

Every coverage counter was above zero. Seeds 1 to 1000 also passed
(1008 programs, 352346 instructions compared).

To check that the testbench can fail, 8 bugs were put into a copy of the RTL,
one at a time: no load-use stall for rs2, WB forwarding chosen over MEM, no
flush of ID, signed BGEU, JALR bit 0 kept, SB always on byte 0, and wrong high
offset bits in branches and in JAL. `make test` failed for all 8. The last two
passed unnoticed at first, because every jump was short. `far_jumps` was added
to catch them, and it is still the only program that does. The signed BGEU was
caught only by the random programs.

## Known limits
- ECALL, EBREAK and CSR instructions all just stop the core. FENCE is a nop.
- No interrupts, exceptions, privilege modes or illegal instruction trap.
- Misaligned loads, stores and jumps are not supported and not tested.
- Program and data memory are separate and answer in the same cycle. There is
  no wait signal, so real block RAM would not work without changes.
- The ISS, encoder and core were written together. A shared misreading of the
  spec could go unnoticed, apart from what the hand-worked programs check. The
  official RISC-V tests were not run.
- Long branches and jumps are tested only forwards, and only by `far_jumps`.
- Simulation only: not synthesized, no timing or area numbers.
