
`include "defines.vh"

module branch_unit (
    input wire [1:0]  branch_op,
    input wire        branch_uses_reg,
    input wire [15:0] branch_data,
    input wire [7:0]  branch_address,

    output reg        branch_taken,
    output wire [7:0] branch_target
);

    // Absolute target address from the instruction.
    assign branch_target = branch_address;

    // Evaluate branch condition.
    always @(*) begin

        branch_taken = 1'b0;

        case (branch_op)

            `BR_NOP: begin
                branch_taken = 1'b0;
            end

            `BR_JMP: begin
                branch_taken = 1'b1;
            end

            `BR_JNZ: begin
                if (branch_uses_reg &&
                    (branch_data != 16'h0000))
                    branch_taken = 1'b1;
            end

            `BR_JZ: begin
                if (branch_uses_reg &&
                    (branch_data == 16'h0000))
                    branch_taken = 1'b1;
            end

            default: begin
                branch_taken = 1'b0;
            end

        endcase

    end

endmodule
