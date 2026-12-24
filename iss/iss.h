// Instruction set simulator: runs one RV32I instruction per step() call,
// with no pipeline and no timing. It is the reference the core is checked against.
#pragma once
#include <cstdint>
#include <string>
#include <vector>

const uint32_t DMEM_BASE = 0x00010000;
const uint32_t DMEM_SIZE = 4096;

// Everything one instruction did. The core reports the same facts at WB.
struct Retired {
    uint32_t pc = 0;
    uint32_t instr = 0;
    std::string name;          // "add", "lw", ... for messages and coverage
    bool taken = false;        // branches only
    bool halt = false;
    bool reg_write = false;    // false when rd is x0
    uint32_t rd = 0;
    uint32_t rd_data = 0;
    uint32_t wmask = 0;        // stores: one bit per byte of the word
    uint32_t addr = 0;
    uint32_t wdata = 0;        // stores: data moved to its byte place in the word
    std::string error;         // set if the program itself is broken
};

class Iss {
public:
    Iss(const std::vector<uint32_t>& imem, const std::vector<uint8_t>& dmem)
        : imem(imem), dmem(dmem) {}

    Retired step();

    uint32_t pc = 0;
    uint32_t regs[32] = {};
    std::vector<uint32_t> imem;
    std::vector<uint8_t> dmem;
};
