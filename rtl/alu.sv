module alu
  import rv32i_pkg::*;
(
  input  logic [3:0]  op,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic [31:0] y
);

  always_comb begin
    case (op)
      ALU_ADD:    y = a + b;
      ALU_SUB:    y = a - b;
      // RV32 shifts use only the low 5 bits of the shift amount.
      ALU_SLL:    y = a << b[4:0];
      ALU_SRL:    y = a >> b[4:0];
      // >>> copies the sign bit only when the left side is signed.
      ALU_SRA:    y = $signed(a) >>> b[4:0];
      ALU_SLT:    y = {31'b0, $signed(a) < $signed(b)};
      ALU_SLTU:   y = {31'b0, a < b};
      ALU_XOR:    y = a ^ b;
      ALU_OR:     y = a | b;
      ALU_AND:    y = a & b;
      ALU_PASS_B: y = b;
      default:    y = 32'b0;
    endcase
  end

endmodule
