"""Writes the directed programs into a directory, one .hex file each.

Usage: python3 gen_directed.py OUTDIR

The expected register values are worked out by hand from the RISC-V manual.
They matter: if the core and the ISS had the same misunderstanding they would
agree with each other, and only these numbers would show the mistake.
"""
import sys

from encode import *

if len(sys.argv) != 2:
    sys.exit("usage: python3 gen_directed.py OUTDIR")

# name: (instructions, {register: expected value at the end})
programs = {}

programs["forwarding"] = ([
    imm_op("addi", 1, 0, 5),
    imm_op("addi", 2, 1, 1),        # x1 is one instruction old: from MEM
    reg_op("add", 3, 1, 2),         # x1 is two old: from WB, x2 from MEM
    reg_op("add", 4, 1, 0),         # x1 is three old: register file bypass
    imm_op("addi", 5, 0, 1),
    imm_op("addi", 5, 0, 2),
    reg_op("add", 6, 5, 5),         # two x5 values in flight: the newer must win
], {1: 5, 2: 6, 3: 11, 4: 5, 5: 2, 6: 4})

programs["load_use"] = ([
    lui(10, 0x10),                  # x10 = 0x10000, start of data memory
    imm_op("addi", 1, 0, 100),
    store("sw", 1, 10, 0),
    load("lw", 2, 10, 0),
    reg_op("add", 3, 2, 2),         # needs the load result at once
    load("lw", 4, 10, 0),
    store("sw", 4, 10, 4),          # store data comes from the load before it
    load("lw", 5, 10, 4),
    imm_op("addi", 0, 0, 0),
    imm_op("addi", 6, 5, 1),        # one instruction in between: no stall needed
], {2: 100, 3: 200, 4: 100, 5: 100, 6: 101})

programs["branches"] = ([
    imm_op("addi", 1, 0, -1),
    imm_op("addi", 2, 0, 1),
    branch("blt", 1, 2, 8),         # signed: -1 < 1, taken
    imm_op("addi", 3, 0, 99),       # must be flushed
    branch("bltu", 1, 2, 8),        # unsigned: 0xffffffff < 1 is false
    imm_op("addi", 4, 0, 7),        # must run
    branch("beq", 1, 1, 12),
    imm_op("addi", 3, 0, 99),       # both wrong-path instructions must go
    imm_op("addi", 3, 0, 99),
    imm_op("addi", 5, 0, 3),
    imm_op("addi", 6, 6, 10),       # loop body, runs 3 times
    imm_op("addi", 5, 5, -1),
    branch("bne", 5, 0, -8),
], {3: 0, 4: 7, 5: 0, 6: 30})

programs["jumps"] = ([
    jal(1, 12),                     # 0x00: to 0x0c, x1 = 0x04
    imm_op("addi", 2, 0, 11),       # 0x04: the "function" returns to here
    jal(0, 12),                     # 0x08: to 0x14
    jalr(3, 1, 1),                  # 0x0c: 0x04 + 1, bit 0 cleared; x3 = 0x10
    imm_op("addi", 2, 0, 99),       # 0x10: never runs
    auipc(4, 1),                    # 0x14: x4 = 0x1014
], {1: 4, 2: 11, 3: 0x10, 4: 0x1014})

programs["memory_bytes"] = ([
    lui(10, 0x10),
    lui(1, 0x80FF8),
    imm_op("addi", 1, 1, 0x17F),    # x1 = 0x80ff817f
    store("sw", 1, 10, 0),          # bytes in memory: 7f 81 ff 80
    load("lb", 2, 10, 0),
    load("lb", 3, 10, 1),
    load("lbu", 4, 10, 1),
    load("lh", 5, 10, 2),
    load("lhu", 6, 10, 2),
    store("sw", 0, 10, 4),
    store("sb", 1, 10, 5),          # only byte 1 of the word changes
    load("lw", 7, 10, 4),
    store("sh", 1, 10, 6),          # only the upper half changes
    load("lw", 8, 10, 4),
], {2: 0x7F, 3: 0xFFFFFF81, 4: 0x81, 5: 0xFFFF80FF, 6: 0x80FF,
    7: 0x00007F00, 8: 0x817F7F00})

programs["x0"] = ([
    imm_op("addi", 0, 0, 5),
    reg_op("add", 1, 0, 0),         # a write to x0 must not be forwarded
    lui(10, 0x10),
    imm_op("addi", 2, 0, 9),
    store("sw", 2, 10, 0),
    load("lw", 0, 10, 0),
    reg_op("add", 3, 0, 2),         # and neither must a load into x0
    jal(0, 4),
    reg_op("add", 4, 0, 0),
], {0: 0, 1: 0, 3: 9, 4: 0})

programs["alu"] = ([
    lui(1, 0x80000),                # x1 = 0x80000000, the most negative number
    imm_op("addi", 2, 0, 1),
    imm_op("srai", 3, 1, 31),
    imm_op("srli", 4, 1, 31),
    reg_op("slt", 5, 1, 2),
    reg_op("sltu", 6, 1, 2),
    reg_op("sub", 7, 0, 2),
    imm_op("sltiu", 8, 2, -1),      # the -1 is sign-extended, then unsigned
    imm_op("addi", 9, 0, 33),
    reg_op("sll", 11, 2, 9),        # shift by 33 means shift by 1
    imm_op("addi", 12, 0, -1024),   # bit 30 is set here, but this is not SUB
    imm_op("xori", 13, 2, -1),
    imm_op("ori", 14, 2, 6),
    imm_op("andi", 15, 13, 15),
], {3: 0xFFFFFFFF, 4: 1, 5: 1, 6: 0, 7: 0xFFFFFFFF, 8: 1, 11: 2,
    12: 0xFFFFFC00, 13: 0xFFFFFFFE, 14: 7, 15: 14})

# The other programs only jump a few bytes, so most offset bits are never 1.
# Here each jump sets exactly one offset bit (4, 8, 16, ...), so a bit wired to
# the wrong place lands somewhere else. Bit 1 is skipped: it would be misaligned.
def far_jump(jump, offset):
    trap = imm_op("addi", 3, 3, 1)  # fills the gap and must never run
    return [jump] + [trap] * (offset // 4 - 1)


words = []
for bit in range(2, 12):            # a branch reaches just under 4 KiB forwards
    words += far_jump(branch("beq", 0, 0, 1 << bit), 1 << bit)
for bit in range(2, 20):            # a JAL reaches just under 1 MiB forwards
    words += far_jump(jal(1, 1 << bit), 1 << bit)
# Branches cover 4 + 8 + ... + 0x800 = 0xffc bytes and JALs 0xffffc, so the
# end is at 0x100ff8. The last JAL jumped 0x80000 and saved its own pc + 4.
programs["far_jumps"] = (words, {1: 0x80FFC, 3: 0})

for name, (words, expected) in programs.items():
    with open(f"{sys.argv[1]}/{name}.hex", "w") as f:
        for word in words + [EBREAK]:
            f.write(f"{word:08x}\n")
        for reg, value in expected.items():
            f.write(f"expect {reg} {value:08x}\n")
