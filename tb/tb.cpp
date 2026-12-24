// Runs programs on the core and on the ISS side by side and compares every
// instruction the core finishes.
//
// Usage: sim [--cover] [--wave file.vcd] program.hex ...
//   --cover  also fail if some instruction or hazard was never exercised
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "Vcore.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include "../iss/iss.h"

const int MAX_INSTRUCTIONS = 100000;
const int MAX_IDLE_CYCLES = 20;   // far more than any stall or flush needs

struct Program {
    std::vector<uint32_t> words;
    std::map<int, uint32_t> expected;   // register number -> final value
};

std::map<std::string, long> coverage;
VerilatedVcdC* wave = nullptr;
uint64_t wave_time = 0;

// A hex file has one instruction per line, or "expect REG VALUE".
bool read_program(const std::string& path, Program& program) {
    std::ifstream file(path);
    std::string token;
    while (file >> token) {
        if (token == "expect") {
            int reg;
            std::string value;
            if (!(file >> reg >> value) || reg < 0 || reg > 31) return false;
            program.expected[reg] = std::stoul(value, nullptr, 16);
        } else {
            program.words.push_back(std::stoul(token, nullptr, 16));
        }
    }
    return !program.words.empty();
}

// The core has no memory of its own, so the testbench plays that part.
struct Bench {
    Vcore& core;
    const std::vector<uint32_t>& imem;
    std::vector<uint8_t> dmem;
    std::string error;

    // First half of a cycle: the core's registers are stable, answer its reads.
    // After this, all outputs can be looked at.
    void settle() {
        core.clk = 0;
        core.eval();
        uint32_t index = core.imem_addr / 4;
        // The core fetches past the end before it knows about the EBREAK.
        core.imem_rdata = index < imem.size() ? imem[index] : 0;
        if (core.dmem_read) {
            uint32_t word = word_offset();
            core.dmem_rdata = 0;
            for (int i = 0; i < 4 && error.empty(); i++)
                core.dmem_rdata |= (uint32_t)dmem[word + i] << (8 * i);
        }
        core.eval();
        if (wave) wave->dump(wave_time++);
    }

    // Second half: the clock edge, where a store takes effect.
    void clock_edge() {
        if (core.dmem_wmask) {
            uint32_t word = word_offset();
            for (int i = 0; i < 4 && error.empty(); i++)
                if (core.dmem_wmask >> i & 1) dmem[word + i] = core.dmem_wdata >> (8 * i);
        }
        core.clk = 1;
        core.eval();
        if (wave) wave->dump(wave_time++);
    }

    uint32_t word_offset() {
        uint32_t offset = (core.dmem_addr - DMEM_BASE) & ~3u;
        if (offset >= DMEM_SIZE) error = "core used an address outside data memory";
        return offset;
    }
};

// Empty string if the core's result is the same as the ISS result.
std::string compare(const Vcore& core, const Retired& ref) {
    if (core.retire_pc != ref.pc) return "pc differs";
    if (core.retire_halt != ref.halt) return "halt differs";
    if (core.retire_reg_write != ref.reg_write) return "register write enable differs";
    if (ref.reg_write && core.retire_rd != ref.rd) return "rd differs";
    if (ref.reg_write && core.retire_rd_data != ref.rd_data) return "value written to rd differs";
    if (core.retire_wmask != ref.wmask) return "store byte mask differs";
    if (ref.wmask) {
        if (core.retire_addr != ref.addr) return "store address differs";
        // Bytes that are not written may hold anything, so ignore them.
        for (int i = 0; i < 4; i++) {
            uint32_t byte_mask = (ref.wmask >> i & 1) ? 0xffu << (8 * i) : 0;
            if ((core.retire_wdata ^ ref.wdata) & byte_mask) return "store data differs";
        }
    }
    return "";
}

void print_mismatch(const Vcore& core, const Retired& ref) {
    printf("  ISS : pc=%08x instr=%08x (%s) write=%d x%u=%08x store mask=%x addr=%08x data=%08x\n",
           ref.pc, ref.instr, ref.name.c_str(), ref.reg_write, ref.rd, ref.rd_data,
           ref.wmask, ref.addr, ref.wdata);
    printf("  core: pc=%08x write=%d x%u=%08x store mask=%x addr=%08x data=%08x\n",
           core.retire_pc, core.retire_reg_write, core.retire_rd, core.retire_rd_data,
           core.retire_wmask, core.retire_addr, core.retire_wdata);
}

void count_coverage(const Retired& ref) {
    std::string name = ref.name;
    if ((ref.instr & 0x7f) == 0x63) name += ref.taken ? " taken" : " not taken";
    coverage[name]++;
    bool has_rd = (ref.instr & 0x7f) != 0x63 && (ref.instr & 0x7f) != 0x23 &&
                  ref.name != "fence" && !ref.halt;
    if (has_rd && (ref.instr >> 7 & 31) == 0) coverage["write to x0"]++;
}

// Returns an error message, or an empty string if the program passed.
std::string run(Vcore& core, const Program& program, long& instructions, long& cycles) {
    // Not zeros: with a pattern, a load from a wrong address gives a wrong value.
    std::vector<uint8_t> dmem(DMEM_SIZE);
    for (uint32_t i = 0; i < DMEM_SIZE; i++) dmem[i] = i * 37 + (i >> 8) + 11;

    Iss iss(program.words, dmem);
    Bench bench{core, program.words, dmem, ""};

    core.rst = 1;
    bench.settle();
    bench.clock_edge();
    // The first edge clears the valid bits, so only now are outputs meaningful.
    core.rst = 0;
    // If the previous program failed half way, one of its stores may still have
    // been in MEM at that edge. It must not count against this program.
    bench.dmem = dmem;
    bench.error.clear();

    bool done = false;
    int idle = 0;
    for (long count = 0; !done;) {
        bench.settle();
        if (!bench.error.empty()) return bench.error;
        cycles++;

        if (core.dbg_stall) coverage["load-use stall"]++;
        if (core.dbg_flush) coverage["flush"]++;
        if (core.dbg_fwd_mem) coverage["forward from MEM"]++;
        if (core.dbg_fwd_wb) coverage["forward from WB"]++;
        if (core.dbg_id_bypass) coverage["register file bypass"]++;

        if (core.retire_valid) {
            idle = 0;
            Retired ref = iss.step();
            if (!ref.error.empty()) return "bad program: " + ref.error;
            std::string problem = compare(core, ref);
            if (!problem.empty()) {
                print_mismatch(core, ref);
                return problem;
            }
            count_coverage(ref);
            instructions++;
            if (++count > MAX_INSTRUCTIONS) return "program does not stop";
            done = ref.halt;
        } else if (++idle > MAX_IDLE_CYCLES) {
            return "core is stuck";
        }
        bench.clock_edge();
        if (!bench.error.empty()) return bench.error;
    }

    // Let a few more cycles pass: instructions behind the halt must do nothing.
    for (int i = 0; i < 5; i++) {
        bench.settle();
        if (core.retire_valid && !core.retire_halt) return "core ran on after the halt";
        bench.clock_edge();
    }
    if (!bench.error.empty()) return bench.error;
    if (bench.dmem != iss.dmem) return "data memory differs at the end";

    for (auto [reg, value] : program.expected) {
        if (iss.regs[reg] != value) {
            printf("  x%d is %08x, expected %08x\n", reg, iss.regs[reg], value);
            return "wrong final register value";
        }
    }
    return "";
}

// Prints all counts. Returns false if something was never exercised.
bool report_coverage() {
    const std::vector<std::string> wanted = {
        "lui", "auipc", "jal", "jalr", "lb", "lh", "lw", "lbu", "lhu", "sb", "sh", "sw",
        "addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai",
        "add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and", "fence",
        "beq taken", "beq not taken", "bne taken", "bne not taken",
        "blt taken", "blt not taken", "bge taken", "bge not taken",
        "bltu taken", "bltu not taken", "bgeu taken", "bgeu not taken",
        "write to x0", "forward from MEM", "forward from WB", "register file bypass",
        "load-use stall", "flush"};
    bool complete = true;
    for (const std::string& name : wanted) {
        printf("  %-21s %ld%s\n", name.c_str(), coverage[name],
               coverage[name] ? "" : "  <-- never hit");
        if (coverage[name] == 0) complete = false;
    }
    return complete;
}

int main(int argc, char** argv) {
    bool need_coverage = false;
    std::string wave_path;
    std::vector<std::string> files;
    for (int i = 1; i < argc; i++) {
        std::string arg = argv[i];
        if (arg == "--cover") need_coverage = true;
        else if (arg == "--wave" && i + 1 < argc) wave_path = argv[++i];
        else files.push_back(arg);
    }
    if (files.empty()) {
        printf("usage: sim [--cover] [--wave file.vcd] program.hex ...\n");
        return 2;
    }

    auto core = std::make_unique<Vcore>();
    VerilatedVcdC vcd;
    if (!wave_path.empty()) {
        Verilated::traceEverOn(true);
        core->trace(&vcd, 99);
        vcd.open(wave_path.c_str());
        wave = &vcd;
    }

    long instructions = 0, cycles = 0;
    int failed = 0;
    for (const std::string& path : files) {
        Program program;
        std::string problem = read_program(path, program)
            ? run(*core, program, instructions, cycles)
            : "cannot read the file";
        if (!problem.empty()) {
            printf("FAIL %s: %s\n", path.c_str(), problem.c_str());
            failed++;
        }
    }
    if (wave) vcd.close();

    bool covered = true;
    if (need_coverage) covered = report_coverage();
    printf("%zu programs, %d failed, %ld instructions compared, %ld cycles\n",
           files.size(), failed, instructions, cycles);
    if (!covered) printf("FAIL: coverage is not complete\n");
    return failed == 0 && covered ? 0 : 1;
}
