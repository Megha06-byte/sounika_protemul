
`include "defines.vh"

module alu (
    input wire [3:0] alu_op,

    input wire [15:0] operand_a,
    input wire [15:0] operand_b,

    output reg [15:0] result,
    output reg zero
);

    always @(*) begin

        // Default values
        result = 16'h0000;

        case (alu_op)

            `ALU_NOP: begin
                result = 16'h0000;
            end

            `ALU_MOV: begin
                result = operand_a;
            end

            `ALU_ADD: begin
                result = operand_a + operand_b;
            end

            `ALU_SUB: begin
                result = operand_a - operand_b;
            end

            `ALU_AND: begin
                result = operand_a & operand_b;
            end

            `ALU_OR: begin
                result = operand_a | operand_b;
            end

            `ALU_SHL: begin
                result = operand_a << operand_b[3:0];
            end

            `ALU_SHR: begin
                result = operand_a >> operand_b[3:0];
            end

            `ALU_BITTST: begin
                result = {15'b0, operand_a[operand_b[3:0]]};
            end

            // Replace bits [15:8] with operand_b[15:8], preserving [7:0].
            `ALU_LDIH: begin
                result = {operand_b[15:8], operand_a[7:0]};
            end

            default: begin
                result = 16'h0000;
            end

        endcase

        zero = (result == 16'h0000);

    end

endmodule
