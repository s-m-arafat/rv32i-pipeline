"""Turns RV32I instructions into 32-bit words. Used by both program generators.

Branch and jump offsets are in bytes, counted from the instruction itself.
"""

R_OPS = {  # name: (funct7, funct3)
    "add": (0x00, 0), "sub": (0x20, 0), "sll": (0x00, 1), "slt": (0x00, 2),
    "sltu": (0x00, 3), "xor": (0x00, 4), "srl": (0x00, 5), "sra": (0x20, 5),
    "or": (0x00, 6), "and": (0x00, 7),
}
I_OPS = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
SHIFT_OPS = {"slli": (0x00, 1), "srli": (0x00, 5), "srai": (0x20, 5)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}

FENCE = 0x0FF0000F
EBREAK = 0x00100073


def reg_op(name, rd, rs1, rs2):
    funct7, funct3 = R_OPS[name]
    return funct7 << 25 | rs2 << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x33


def imm_op(name, rd, rs1, imm):
    if name in SHIFT_OPS:
        funct7, funct3 = SHIFT_OPS[name]
        assert 0 <= imm < 32
        imm = funct7 << 5 | imm
    else:
        funct3 = I_OPS[name]
        assert -2048 <= imm < 2048
    # & 0xFFF turns a negative Python number into its 12-bit two's complement.
    return (imm & 0xFFF) << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x13


def load(name, rd, rs1, imm):
    assert -2048 <= imm < 2048
    return (imm & 0xFFF) << 20 | rs1 << 15 | LOADS[name] << 12 | rd << 7 | 0x03


def store(name, rs2, rs1, imm):
    assert -2048 <= imm < 2048
    imm &= 0xFFF
    return ((imm >> 5) << 25 | rs2 << 20 | rs1 << 15 | STORES[name] << 12
            | (imm & 0x1F) << 7 | 0x23)


def branch(name, rs1, rs2, offset):
    assert -4096 <= offset < 4096 and offset % 2 == 0
    return ((offset >> 12 & 1) << 31 | (offset >> 5 & 0x3F) << 25 | rs2 << 20
            | rs1 << 15 | BRANCHES[name] << 12 | (offset >> 1 & 0xF) << 8
            | (offset >> 11 & 1) << 7 | 0x63)


def lui(rd, imm20):
    return imm20 << 12 | rd << 7 | 0x37


def auipc(rd, imm20):
    return imm20 << 12 | rd << 7 | 0x17


def jal(rd, offset):
    assert -(1 << 20) <= offset < (1 << 20) and offset % 2 == 0
    return ((offset >> 20 & 1) << 31 | (offset >> 1 & 0x3FF) << 21
            | (offset >> 11 & 1) << 20 | (offset >> 12 & 0xFF) << 12
            | rd << 7 | 0x6F)


def jalr(rd, rs1, imm):
    assert -2048 <= imm < 2048
    return (imm & 0xFFF) << 20 | rs1 << 15 | rd << 7 | 0x67
