// Five-stage RV32I core: IF ID EX MEM WB.
// A signal's prefix is the stage it belongs to: ex_pc is the pc of the
// instruction that is in EX right now.
// Both memories live outside and answer a read in the same cycle.
module core (
  input  logic        clk,
  input  logic        rst,

  output logic [31:0] imem_addr,
  input  logic [31:0] imem_rdata,

  output logic [31:0] dmem_addr,
  output logic        dmem_read,
  output logic [3:0]  dmem_wmask,   // one bit per byte, 0 = no write
  output logic [31:0] dmem_wdata,
  input  logic [31:0] dmem_rdata,

  // One finished instruction per cycle, for the testbench to compare.
  output logic        retire_valid,
  output logic        retire_halt,
  output logic [31:0] retire_pc,
  output logic        retire_reg_write,
  output logic [4:0]  retire_rd,
  output logic [31:0] retire_rd_data,
  output logic [3:0]  retire_wmask,
  output logic [31:0] retire_addr,
  output logic [31:0] retire_wdata,

  // What the hazard logic is doing. Only used to count coverage.
  output logic        dbg_stall,
  output logic        dbg_flush,
  output logic        dbg_fwd_mem,
  output logic        dbg_fwd_wb,
  output logic        dbg_id_bypass
);

  localparam logic [31:0] NOP = 32'h0000_0013;   // addi x0, x0, 0

  logic        stall;       // load-use hazard: hold IF and ID for one cycle
  logic        redirect;    // EX says the next pc is not pc + 4
  logic [31:0] redirect_pc;

  // ---- IF ----
  logic [31:0] if_pc;
  assign imem_addr = if_pc;

  always_ff @(posedge clk) begin
    if (rst)           if_pc <= 32'b0;
    else if (redirect) if_pc <= redirect_pc;
    else if (!stall)   if_pc <= if_pc + 32'd4;
  end

  // ---- ID ----
  logic        id_valid;
  logic [31:0] id_pc, id_instr;

  always_ff @(posedge clk) begin
    if (rst || redirect) begin
      // The instruction just fetched is on the wrong path.
      id_valid <= 1'b0;
      id_pc    <= 32'b0;
      id_instr <= NOP;
    end else if (!stall) begin
      id_valid <= 1'b1;
      id_pc    <= if_pc;
      id_instr <= imem_rdata;
    end
  end

  logic [4:0]  id_rs1, id_rs2;
  logic [31:0] id_rs1_data, id_rs2_data, id_imm;
  logic [3:0]  id_alu_op;
  logic        id_alu_a_is_pc, id_alu_b_is_imm, id_uses_rs1, id_uses_rs2, id_reg_write;
  logic        id_is_load, id_is_store, id_is_branch, id_is_jal, id_is_jalr, id_is_halt;

  assign id_rs1 = id_instr[19:15];
  assign id_rs2 = id_instr[24:20];

  decoder u_decoder (
    .instr        (id_instr),
    .imm          (id_imm),
    .alu_op       (id_alu_op),
    .alu_a_is_pc  (id_alu_a_is_pc),
    .alu_b_is_imm (id_alu_b_is_imm),
    .uses_rs1     (id_uses_rs1),
    .uses_rs2     (id_uses_rs2),
    .reg_write    (id_reg_write),
    .is_load      (id_is_load),
    .is_store     (id_is_store),
    .is_branch    (id_is_branch),
    .is_jal       (id_is_jal),
    .is_jalr      (id_is_jalr),
    .is_halt      (id_is_halt)
  );

  logic        wb_reg_write;
  logic [4:0]  wb_rd;
  logic [31:0] wb_rd_data;

  regfile u_regfile (
    .clk      (clk),
    .rst      (rst),
    .rs1      (id_rs1),
    .rs2      (id_rs2),
    .rs1_data (id_rs1_data),
    .rs2_data (id_rs2_data),
    .we       (wb_reg_write),
    .rd       (wb_rd),
    .rd_data  (wb_rd_data)
  );

  // ---- EX ----
  logic        ex_valid;
  logic [31:0] ex_pc, ex_rs1_data, ex_rs2_data, ex_imm;
  logic [4:0]  ex_rs1, ex_rs2, ex_rd;
  logic [2:0]  ex_funct3;
  logic [3:0]  ex_alu_op;
  logic        ex_alu_a_is_pc, ex_alu_b_is_imm, ex_uses_rs1, ex_uses_rs2, ex_reg_write;
  logic        ex_is_load, ex_is_store, ex_is_branch, ex_is_jal, ex_is_jalr, ex_is_halt;

  always_ff @(posedge clk) begin
    ex_pc           <= id_pc;
    ex_rs1          <= id_rs1;
    ex_rs2          <= id_rs2;
    ex_rd           <= id_instr[11:7];
    ex_rs1_data     <= id_rs1_data;
    ex_rs2_data     <= id_rs2_data;
    ex_imm          <= id_imm;
    ex_funct3       <= id_instr[14:12];
    ex_alu_op       <= id_alu_op;
    ex_alu_a_is_pc  <= id_alu_a_is_pc;
    ex_alu_b_is_imm <= id_alu_b_is_imm;

    // A bubble only has to clear the signals that can change something.
    // The data signals above may hold junk, because nobody acts on them.
    if (rst || redirect || stall) begin
      ex_valid     <= 1'b0;
      ex_uses_rs1  <= 1'b0;
      ex_uses_rs2  <= 1'b0;
      ex_reg_write <= 1'b0;
      ex_is_load   <= 1'b0;
      ex_is_store  <= 1'b0;
      ex_is_branch <= 1'b0;
      ex_is_jal    <= 1'b0;
      ex_is_jalr   <= 1'b0;
      ex_is_halt   <= 1'b0;
    end else begin
      ex_valid     <= id_valid;
      ex_uses_rs1  <= id_uses_rs1;
      ex_uses_rs2  <= id_uses_rs2;
      ex_reg_write <= id_reg_write;
      ex_is_load   <= id_is_load;
      ex_is_store  <= id_is_store;
      ex_is_branch <= id_is_branch;
      ex_is_jal    <= id_is_jal;
      ex_is_jalr   <= id_is_jalr;
      ex_is_halt   <= id_is_halt;
    end
  end

  // A load has its data only at the end of MEM, too late to forward to an
  // instruction right behind it. One bubble moves the load to WB first.
  // stall and redirect never happen together: a load in EX cannot redirect.
  assign stall = ex_is_load && ex_reg_write &&
                 ((id_uses_rs1 && id_rs1 == ex_rd) ||
                  (id_uses_rs2 && id_rs2 == ex_rd));

  // Forwarding. MEM is checked first because it holds the younger instruction,
  // so if MEM and WB both write the register, MEM has the newest value.
  logic        mem_reg_write;
  logic [4:0]  mem_rd;
  logic [31:0] mem_result;
  logic        rs1_from_mem, rs1_from_wb, rs2_from_mem, rs2_from_wb;
  logic [31:0] ex_rs1_value, ex_rs2_value;

  assign rs1_from_mem = ex_uses_rs1 && mem_reg_write && mem_rd == ex_rs1;
  assign rs2_from_mem = ex_uses_rs2 && mem_reg_write && mem_rd == ex_rs2;
  assign rs1_from_wb  = ex_uses_rs1 && wb_reg_write && wb_rd == ex_rs1 && !rs1_from_mem;
  assign rs2_from_wb  = ex_uses_rs2 && wb_reg_write && wb_rd == ex_rs2 && !rs2_from_mem;

  assign ex_rs1_value = rs1_from_mem ? mem_result : rs1_from_wb ? wb_rd_data : ex_rs1_data;
  assign ex_rs2_value = rs2_from_mem ? mem_result : rs2_from_wb ? wb_rd_data : ex_rs2_data;

  logic [31:0] ex_alu_y;

  alu u_alu (
    .op (ex_alu_op),
    .a  (ex_alu_a_is_pc  ? ex_pc  : ex_rs1_value),
    .b  (ex_alu_b_is_imm ? ex_imm : ex_rs2_value),
    .y  (ex_alu_y)
  );

  logic ex_branch_true;

  always_comb begin
    case (ex_funct3)
      3'b000:  ex_branch_true = ex_rs1_value == ex_rs2_value;                    // BEQ
      3'b001:  ex_branch_true = ex_rs1_value != ex_rs2_value;                    // BNE
      3'b100:  ex_branch_true = $signed(ex_rs1_value) <  $signed(ex_rs2_value);  // BLT
      3'b101:  ex_branch_true = $signed(ex_rs1_value) >= $signed(ex_rs2_value);  // BGE
      3'b110:  ex_branch_true = ex_rs1_value <  ex_rs2_value;                    // BLTU
      3'b111:  ex_branch_true = ex_rs1_value >= ex_rs2_value;                    // BGEU
      default: ex_branch_true = 1'b0;
    endcase
  end

  assign redirect = (ex_is_branch && ex_branch_true) || ex_is_jal || ex_is_jalr || ex_is_halt;

  // A halt jumps to itself. That flushes everything behind it, so no store
  // after the end of the program can reach memory.
  // JALR must clear bit 0 of its target. The other targets are already even.
  assign redirect_pc = ex_is_halt ? ex_pc : {ex_alu_y[31:1], 1'b0};

  // ---- MEM ----
  logic        mem_valid, mem_is_load, mem_is_store, mem_is_halt;
  logic [31:0] mem_pc, mem_store_data;
  logic [2:0]  mem_funct3;

  always_ff @(posedge clk) begin
    mem_pc         <= ex_pc;
    mem_rd         <= ex_rd;
    mem_funct3     <= ex_funct3;
    mem_store_data <= ex_rs2_value;
    // Jumps save the return address; their ALU result was the target.
    mem_result     <= (ex_is_jal || ex_is_jalr) ? ex_pc + 32'd4 : ex_alu_y;

    mem_valid      <= ex_valid     && !rst;
    mem_reg_write  <= ex_reg_write && !rst;
    mem_is_load    <= ex_is_load   && !rst;
    mem_is_store   <= ex_is_store  && !rst;
    mem_is_halt    <= ex_is_halt   && !rst;
  end

  // Memory is 32 bits wide, so a byte or halfword is moved to and from its
  // place in the word. byte_shift is 0, 8, 16 or 24.
  logic [4:0]  byte_shift;
  logic [31:0] load_shifted, load_data;

  assign byte_shift = {mem_result[1:0], 3'b000};
  assign dmem_addr  = mem_result;
  assign dmem_read  = mem_is_load;
  assign dmem_wdata = mem_store_data << byte_shift;

  always_comb begin
    dmem_wmask = 4'b0000;
    if (mem_is_store) begin
      case (mem_funct3)
        3'b000:  dmem_wmask = 4'b0001 << mem_result[1:0];  // SB
        3'b001:  dmem_wmask = 4'b0011 << mem_result[1:0];  // SH
        default: dmem_wmask = 4'b1111;                     // SW
      endcase
    end
  end

  assign load_shifted = dmem_rdata >> byte_shift;

  always_comb begin
    case (mem_funct3)
      3'b000:  load_data = {{24{load_shifted[7]}},  load_shifted[7:0]};   // LB
      3'b001:  load_data = {{16{load_shifted[15]}}, load_shifted[15:0]};  // LH
      3'b100:  load_data = {24'b0, load_shifted[7:0]};                    // LBU
      3'b101:  load_data = {16'b0, load_shifted[15:0]};                   // LHU
      default: load_data = load_shifted;                                  // LW
    endcase
  end

  // ---- WB ----
  // The pc and store signals are carried here only so that the testbench sees
  // everything about one instruction in the same cycle.
  logic        wb_valid, wb_is_halt;
  logic [31:0] wb_pc, wb_addr, wb_wdata;
  logic [3:0]  wb_wmask;

  always_ff @(posedge clk) begin
    wb_pc        <= mem_pc;
    wb_rd        <= mem_rd;
    wb_rd_data   <= mem_is_load ? load_data : mem_result;
    wb_addr      <= dmem_addr;
    wb_wdata     <= dmem_wdata;

    wb_valid     <= mem_valid     && !rst;
    wb_reg_write <= mem_reg_write && !rst;
    wb_is_halt   <= mem_is_halt   && !rst;
    wb_wmask     <= rst ? 4'b0 : dmem_wmask;
  end

  assign retire_valid     = wb_valid;
  assign retire_halt      = wb_is_halt;
  assign retire_pc        = wb_pc;
  assign retire_reg_write = wb_reg_write;
  assign retire_rd        = wb_rd;
  assign retire_rd_data   = wb_rd_data;
  assign retire_wmask     = wb_wmask;
  assign retire_addr      = wb_addr;
  assign retire_wdata     = wb_wdata;

  assign dbg_stall     = stall;
  assign dbg_flush     = redirect;
  assign dbg_fwd_mem   = rs1_from_mem || rs2_from_mem;
  assign dbg_fwd_wb    = rs1_from_wb || rs2_from_wb;
  assign dbg_id_bypass = wb_reg_write && !redirect && !stall &&
                         ((id_uses_rs1 && id_rs1 == wb_rd) ||
                          (id_uses_rs2 && id_rs2 == wb_rd));

endmodule
