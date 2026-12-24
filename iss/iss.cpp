#include "iss.h"

// Take bits hi..lo of a word, moved down to bit 0.
static uint32_t bits(uint32_t word, int hi, int lo) {
    return (word >> lo) & ((1u << (hi - lo + 1)) - 1);
}

// Copy the top bit of a value that is `width` bits wide into the upper bits.
static uint32_t sign_extend(uint32_t value, int width) {
    uint32_t sign = 1u << (width - 1);
    return (value ^ sign) - sign;
}

Retired Iss::step() {
    Retired r;
    r.pc = pc;
    if (pc % 4 != 0 || pc / 4 >= imem.size()) {
        r.error = "pc is outside the program";
        return r;
    }
    uint32_t in = imem[pc / 4];
    r.instr = in;

    uint32_t opcode = bits(in, 6, 0);
    uint32_t rd     = bits(in, 11, 7);
    uint32_t f3     = bits(in, 14, 12);
    uint32_t f7     = bits(in, 31, 25);
    uint32_t a      = regs[bits(in, 19, 15)];
    uint32_t b      = regs[bits(in, 24, 20)];

    uint32_t imm_i = sign_extend(bits(in, 31, 20), 12);
    uint32_t imm_s = sign_extend(bits(in, 31, 25) << 5 | bits(in, 11, 7), 12);
    uint32_t imm_b = sign_extend(bits(in, 31, 31) << 12 | bits(in, 7, 7) << 11 |
                                 bits(in, 30, 25) << 5 | bits(in, 11, 8) << 1, 13);
    uint32_t imm_u = in & 0xfffff000;
    uint32_t imm_j = sign_extend(bits(in, 31, 31) << 20 | bits(in, 19, 12) << 12 |
                                 bits(in, 20, 20) << 11 | bits(in, 30, 21) << 1, 21);

    uint32_t next_pc = pc + 4;
    bool writes_rd = false;
    uint32_t result = 0;

    switch (opcode) {
    case 0x37:
        r.name = "lui";
        result = imm_u;
        writes_rd = true;
        break;

    case 0x17:
        r.name = "auipc";
        result = pc + imm_u;
        writes_rd = true;
        break;

    case 0x6f:
        r.name = "jal";
        result = pc + 4;
        next_pc = pc + imm_j;
        writes_rd = true;
        break;

    case 0x67:
        if (f3 != 0) break;
        r.name = "jalr";
        result = pc + 4;
        next_pc = (a + imm_i) & ~1u;
        writes_rd = true;
        break;

    case 0x63:
        switch (f3) {
        case 0: r.name = "beq";  r.taken = a == b; break;
        case 1: r.name = "bne";  r.taken = a != b; break;
        case 4: r.name = "blt";  r.taken = (int32_t)a <  (int32_t)b; break;
        case 5: r.name = "bge";  r.taken = (int32_t)a >= (int32_t)b; break;
        case 6: r.name = "bltu"; r.taken = a <  b; break;
        case 7: r.name = "bgeu"; r.taken = a >= b; break;
        }
        if (r.taken) next_pc = pc + imm_b;
        break;

    case 0x03: {
        int size = 0;
        switch (f3) {
        case 0: r.name = "lb";  size = 1; break;
        case 1: r.name = "lh";  size = 2; break;
        case 2: r.name = "lw";  size = 4; break;
        case 4: r.name = "lbu"; size = 1; break;
        case 5: r.name = "lhu"; size = 2; break;
        }
        if (size == 0) break;
        uint32_t addr = a + imm_i;
        uint32_t offset = addr - DMEM_BASE;   // wraps to a huge number if addr is too low
        if (offset >= DMEM_SIZE || addr % size != 0) {
            r.error = "load address is misaligned or outside data memory";
            return r;
        }
        for (int i = 0; i < size; i++)        // little endian: lowest byte first
            result |= (uint32_t)dmem[offset + i] << (8 * i);
        if (f3 == 0) result = sign_extend(result, 8);
        if (f3 == 1) result = sign_extend(result, 16);
        writes_rd = true;
        break;
    }

    case 0x23: {
        int size = 0;
        switch (f3) {
        case 0: r.name = "sb"; size = 1; break;
        case 1: r.name = "sh"; size = 2; break;
        case 2: r.name = "sw"; size = 4; break;
        }
        if (size == 0) break;
        r.addr = a + imm_s;
        uint32_t offset = r.addr - DMEM_BASE;
        if (offset >= DMEM_SIZE || r.addr % size != 0) {
            r.error = "store address is misaligned or outside data memory";
            return r;
        }
        for (int i = 0; i < size; i++) {
            uint32_t byte = (b >> (8 * i)) & 0xff;
            uint32_t lane = r.addr % 4 + i;
            dmem[offset + i] = byte;
            r.wmask |= 1u << lane;
            r.wdata |= byte << (8 * lane);
        }
        break;
    }

    case 0x13:
        writes_rd = true;
        switch (f3) {
        case 0: r.name = "addi";  result = a + imm_i; break;
        case 2: r.name = "slti";  result = (int32_t)a < (int32_t)imm_i; break;
        case 3: r.name = "sltiu"; result = a < imm_i; break;
        case 4: r.name = "xori";  result = a ^ imm_i; break;
        case 6: r.name = "ori";   result = a | imm_i; break;
        case 7: r.name = "andi";  result = a & imm_i; break;
        case 1:
            if (f7 == 0x00) { r.name = "slli"; result = a << (imm_i & 31); }
            break;
        case 5:
            if (f7 == 0x00) { r.name = "srli"; result = a >> (imm_i & 31); }
            if (f7 == 0x20) { r.name = "srai"; result = (int32_t)a >> (imm_i & 31); }
            break;
        }
        break;

    case 0x33:
        writes_rd = true;
        switch (f7 << 4 | f3) {   // read the hex as "funct7, funct3"
        case 0x000: r.name = "add";  result = a + b; break;
        case 0x200: r.name = "sub";  result = a - b; break;
        case 0x001: r.name = "sll";  result = a << (b & 31); break;
        case 0x002: r.name = "slt";  result = (int32_t)a < (int32_t)b; break;
        case 0x003: r.name = "sltu"; result = a < b; break;
        case 0x004: r.name = "xor";  result = a ^ b; break;
        case 0x005: r.name = "srl";  result = a >> (b & 31); break;
        case 0x205: r.name = "sra";  result = (int32_t)a >> (b & 31); break;
        case 0x006: r.name = "or";   result = a | b; break;
        case 0x007: r.name = "and";  result = a & b; break;
        }
        break;

    case 0x0f:
        r.name = "fence";   // one hart and no cache: nothing to order
        break;

    case 0x73:
        r.name = "halt";    // ECALL, EBREAK and CSR instructions all stop the run
        r.halt = true;
        next_pc = pc;
        break;
    }

    if (r.name.empty()) {
        r.error = "not an RV32I instruction";
        return r;
    }
    if (writes_rd && rd != 0) {
        regs[rd] = result;
        r.reg_write = true;
        r.rd = rd;
        r.rd_data = result;
    }
    pc = next_pc;
    return r;
}
