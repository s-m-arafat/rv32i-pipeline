"""Prints a random RV32I program as hex, one word per line.

Usage: python3 gen_random.py SEED > prog.hex

Every program must stop and must only use aligned addresses inside data memory.
Two registers are reserved for that and are never a random destination:
  x31  address of the middle of data memory
  x30  loop counter
Everything else is free, so results stay unpredictable.
"""
import random
import sys

from encode import *

BASE = 31
COUNTER = 30
DMEM_MIDDLE = 0x00010800   # data memory is 0x10000 to 0x10FFF

if len(sys.argv) != 2:
    sys.exit("usage: python3 gen_random.py SEED")
rng = random.Random(int(sys.argv[1]))


def dest():
    # Mostly x0..x7: with few registers in play, an instruction often needs the
    # result of the one just before it, which is what tests forwarding.
    return rng.randrange(8) if rng.random() < 0.8 else rng.randrange(30)


def source():
    return rng.randrange(8) if rng.random() < 0.8 else rng.randrange(32)


def pointer():
    return rng.randrange(1, 8)   # not x0, because it has to hold an address


def imm12():
    return rng.choice([0, 1, -1, 2047, -2048, rng.randrange(-2048, 2048)])


def load_constant(rd, value):
    # ADDI sign-extends its immediate. When bit 11 is set it subtracts 4096,
    # so LUI has to be one higher. Adding 0x800 first does exactly that.
    upper = (value + 0x800) >> 12 & 0xFFFFF
    lower = (value & 0xFFF) - (0x1000 if value & 0x800 else 0)
    return [lui(rd, upper), imm_op("addi", rd, rd, lower)]


# Each function below returns one "item": a list of words that stays together.
# Branches only jump to the start of an item, so they can never land after the
# instruction that prepared an address or a loop counter.

def alu_item():
    kind = rng.randrange(8)
    if kind < 4:
        return [reg_op(rng.choice(list(R_OPS)), dest(), source(), source())]
    if kind == 4:
        return [imm_op(rng.choice(list(SHIFT_OPS)), dest(), source(), rng.randrange(32))]
    if kind == 5:
        return [rng.choice([lui, auipc])(dest(), rng.randrange(1 << 20))]
    return [imm_op(rng.choice(list(I_OPS)), dest(), source(), imm12())]


def memory_access(address_reg, low, high):
    """A random load or store at address_reg + [low, high), correctly aligned."""
    name = rng.choice(list(LOADS) + list(STORES))
    size = {"b": 1, "h": 2, "w": 4}[name[1]]
    offset = rng.randrange(low // size, high // size) * size
    if name in LOADS:
        return load(name, dest(), address_reg, offset)
    return store(name, source(), address_reg, offset)


def memory_item():
    kind = rng.randrange(4)
    if kind == 0:
        # Address computed by the instruction right before: forwarded into EX.
        reg = pointer()
        return [imm_op("addi", reg, BASE, rng.randrange(-256, 256) * 4),
                memory_access(reg, -512, 512)]
    if kind == 1:
        # Address loaded from memory and used at once: a load-use stall.
        reg = pointer()
        offset = rng.randrange(-512, 512) * 4
        return [store("sw", BASE, BASE, offset), load("lw", reg, BASE, offset),
                memory_access(reg, -2048, 2048)]
    if kind == 2:
        # Loads from a few words that are written often, then an instant use.
        reg = dest()
        return [load("lw", reg, BASE, rng.randrange(4) * 4),
                reg_op(rng.choice(list(R_OPS)), dest(), source(), reg)]
    return [memory_access(BASE, *rng.choice([(0, 16), (-2048, 2048)]))]


def call_item():
    if rng.random() < 0.3:
        # Order of execution: first, third, second. Tests a negative JAL offset.
        return [jal(dest(), 8), jal(dest(), 8), jal(dest(), -4)]
    # Jump over the body, come back into it with JALR, then leave.
    link = pointer()
    return [jal(link, 12),
            alu_item()[0],
            jal(0, 8),
            jalr(dest(), link, 0)]


def loop_item():
    body = make_block(rng.randint(2, 6), allow_loop=False)
    back = -4 * (len(body) + 1)
    return ([imm_op("addi", COUNTER, 0, rng.randint(2, 5))] + body
            + [imm_op("addi", COUNTER, COUNTER, -1), branch("bne", COUNTER, 0, back)])


def make_block(count, allow_loop):
    """Random items in a row. Jumps inside go forward and stay in the block."""
    kinds = ["alu"] * 8 + ["memory"] * 5 + ["branch"] * 4 + ["jal", "jalr", "call", "fence"]
    if allow_loop:
        kinds.append("loop")

    # Built from the last item to the first, so that when a jump is created the
    # sizes of all the items it may skip are already known.
    items = []
    for _ in range(count):
        kind = rng.choice(kinds)
        skipped = items[:rng.randrange(4)]
        skip_bytes = 4 * sum(len(item) for item in skipped)
        if kind == "alu":
            item = alu_item()
        elif kind == "memory":
            item = memory_item()
        elif kind == "branch":
            item = [branch(rng.choice(list(BRANCHES)), source(), source(), 4 + skip_bytes)]
        elif kind == "jal":
            item = [jal(dest(), 4 + skip_bytes)]
        elif kind == "jalr":
            # AUIPC gives its own pc. The random +1 must be cleared by JALR.
            reg = pointer()
            item = [auipc(reg, 0), jalr(dest(), reg, 8 + skip_bytes + rng.randrange(2))]
        elif kind == "call":
            item = call_item()
        elif kind == "fence":
            item = [FENCE]
        else:
            item = loop_item()
        items.insert(0, item)
    return [word for item in items for word in item]


program = load_constant(BASE, DMEM_MIDDLE)
for reg in range(1, 30):
    corner_cases = [0, 1, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000]
    program += load_constant(reg, rng.choice(corner_cases + [rng.getrandbits(32)] * 5))
program += make_block(150, allow_loop=True)
program.append(EBREAK)
# This store must never happen. The testbench would see the memory change.
program.append(store("sw", BASE, BASE, 0))

for word in program:
    print(f"{word:08x}")
