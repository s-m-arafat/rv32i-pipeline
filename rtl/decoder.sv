// Turns an instruction word into an immediate and control signals.
// Unknown opcodes, and FENCE, give all-zero controls and so act as a nop.
module decoder
  import rv32i_pkg::*;
(
  input  logic [31:0] instr,
  output logic [31:0] imm,
  output logic [3:0]  alu_op,
  output logic        alu_a_is_pc,
  output logic        alu_b_is_imm,
  output logic        uses_rs1,
  output logic        uses_rs2,
  output logic        reg_write,
  output logic        is_load,
  output logic        is_store,
  output logic        is_branch,
  output logic        is_jal,
  output logic        is_jalr,
  output logic        is_halt
);

  logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j;

  // The immediate bits are scattered so that rs1, rs2 and rd always sit in the
  // same place, and so that bit 31 is always the sign bit.
  assign imm_i = {{20{instr[31]}}, instr[31:20]};
  assign imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
  assign imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  assign imm_u = {instr[31:12], 12'b0};
  assign imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

  logic writes_rd;

  always_comb begin
    // Defaults first, so no path leaves a signal unassigned (that would be a latch).
    imm          = imm_i;
    alu_op       = ALU_ADD;
    alu_a_is_pc  = 1'b0;
    alu_b_is_imm = 1'b1;
    uses_rs1     = 1'b0;
    uses_rs2     = 1'b0;
    writes_rd    = 1'b0;
    is_load      = 1'b0;
    is_store     = 1'b0;
    is_branch    = 1'b0;
    is_jal       = 1'b0;
    is_jalr      = 1'b0;
    is_halt      = 1'b0;

    case (instr[6:0])
      OP_LUI: begin
        imm       = imm_u;
        alu_op    = ALU_PASS_B;
        writes_rd = 1'b1;
      end
      OP_AUIPC: begin
        imm         = imm_u;
        alu_a_is_pc = 1'b1;
        writes_rd   = 1'b1;
      end
      OP_JAL: begin
        imm         = imm_j;
        alu_a_is_pc = 1'b1;   // ALU computes the target, pc + imm
        is_jal      = 1'b1;
        writes_rd   = 1'b1;
      end
      OP_JALR: begin
        uses_rs1  = 1'b1;     // ALU computes the target, rs1 + imm
        is_jalr   = 1'b1;
        writes_rd = 1'b1;
      end
      OP_BRANCH: begin
        // The ALU is busy with pc + imm; the compare is done separately in EX.
        imm         = imm_b;
        alu_a_is_pc = 1'b1;
        uses_rs1    = 1'b1;
        uses_rs2    = 1'b1;
        is_branch   = 1'b1;
      end
      OP_LOAD: begin
        uses_rs1  = 1'b1;
        is_load   = 1'b1;
        writes_rd = 1'b1;
      end
      OP_STORE: begin
        imm      = imm_s;
        uses_rs1 = 1'b1;
        uses_rs2 = 1'b1;
        is_store = 1'b1;
      end
      OP_IMM: begin
        // Bit 30 means "arithmetic" only for the right shift. For ADDI and the
        // others it is just part of the immediate and must be ignored.
        alu_op    = {instr[30] && instr[14:12] == 3'b101, instr[14:12]};
        uses_rs1  = 1'b1;
        writes_rd = 1'b1;
      end
      OP_REG: begin
        alu_op       = {instr[30], instr[14:12]};
        alu_b_is_imm = 1'b0;
        uses_rs1     = 1'b1;
        uses_rs2     = 1'b1;
        writes_rd    = 1'b1;
      end
      OP_SYSTEM: is_halt = 1'b1;
      default: ;
    endcase
  end

  // Dropping x0 writes here covers the register file and forwarding at once:
  // nothing later in the pipeline ever sees x0 as a destination.
  assign reg_write = writes_rd && instr[11:7] != 5'd0;

endmodule
