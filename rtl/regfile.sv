// 32 x 32-bit registers, two read ports, one write port.
module regfile (
  input  logic        clk,
  input  logic        rst,
  input  logic [4:0]  rs1,
  input  logic [4:0]  rs2,
  output logic [31:0] rs1_data,
  output logic [31:0] rs2_data,
  // The decoder never asks for a write to x0, so x0 keeps its reset value 0.
  input  logic        we,
  input  logic [4:0]  rd,
  input  logic [31:0] rd_data
);

  logic [31:0] regs [32];

  always_ff @(posedge clk) begin
    if (rst) begin
      for (int i = 0; i < 32; i++) regs[i] <= 32'b0;
    end else if (we) begin
      regs[rd] <= rd_data;
    end
  end

  // WB writes at the end of the cycle, but ID reads during the same cycle.
  // Without this bypass ID would pick up the old value.
  assign rs1_data = (we && rd == rs1) ? rd_data : regs[rs1];
  assign rs2_data = (we && rd == rs2) ? rd_data : regs[rs2];

endmodule
