`include "defines.vh"

module execute_stage (
    // Instruction control
    input wire [4:0]  opcode,
    input wire [3:0]  alu_op,
    input wire [1:0]  branch_op,
    input wire        branch_uses_reg,

    // Register operands and addresses
    input wire [2:0]  rs1,
    input wire [2:0]  rs2,
    input wire [15:0] reg_data1,
    input wire [15:0] reg_data2,

    // Immediate and PC
    input wire [7:0]  imm8,
    input wire [7:0]  pc,

    // EX/MEM forwarding
    input wire        exmem_reg_write,
    input wire [2:0]  exmem_rd,
    input wire [15:0] exmem_result,

    // MEM/WB forwarding
    input wire        memwb_reg_write,
    input wire [2:0]  memwb_rd,
    input wire [15:0] memwb_result,

    // Register source usage
    input wire        uses_rs1,
    input wire        uses_rs2,

    // Outputs to EX/MEM pipeline register
    output wire [15:0] ex_result,
    output wire        ex_zero,

    // Branch outputs to PC control
    output reg         branch_taken,
    output wire [7:0]  branch_target
);

    reg [15:0] forwarded_a;
    reg [15:0] forwarded_b;

    reg [15:0] alu_operand_a;
    reg [15:0] alu_operand_b;

    wire [15:0] alu_result;
    wire        alu_zero;

    // ------------------------------------------------
    // 1. Forwarding logic
    // EX/MEM has priority over MEM/WB.
    // ------------------------------------------------

    always @(*) begin

        forwarded_a = reg_data1;
        forwarded_b = reg_data2;

        // Forward operand A
        if (uses_rs1) begin

            if (exmem_reg_write && (exmem_rd == rs1))
                forwarded_a = exmem_result;

            else if (memwb_reg_write && (memwb_rd == rs1))
                forwarded_a = memwb_result;

        end

        // Forward operand B
        if (uses_rs2) begin

            if (exmem_reg_write && (exmem_rd == rs2))
                forwarded_b = exmem_result;

            else if (memwb_reg_write && (memwb_rd == rs2))
                forwarded_b = memwb_result;

        end

    end

    // ------------------------------------------------
    // 2. ALU operand selection
    // LDI uses the immediate as operand A.
    // Other instructions use register operands.
    // ------------------------------------------------

    always @(*) begin

        if (opcode == `OP_LDI)
            alu_operand_a = {8'b0, imm8};
        else
            alu_operand_a = forwarded_a;

        alu_operand_b = forwarded_b;

    end

    // ------------------------------------------------
    // 3. ALU
    // ------------------------------------------------

    alu alu_inst (
        .alu_op(alu_op),
        .operand_a(alu_operand_a),
        .operand_b(alu_operand_b),
        .result(alu_result),
        .zero(alu_zero)
    );

    assign ex_result = alu_result;
    assign ex_zero   = alu_zero;

    // ------------------------------------------------
    // 4. Branch target
    // Absolute 8-bit instruction address.
    // ------------------------------------------------

    assign branch_target = imm8;

    // ------------------------------------------------
    // 5. Branch evaluation
    // JNZ and JZ test the forwarded rs1 value.
    // ------------------------------------------------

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
                if (branch_uses_reg && (forwarded_a != 16'h0000))
                    branch_taken = 1'b1;
            end

            `BR_JZ: begin
                if (branch_uses_reg && (forwarded_a == 16'h0000))
                    branch_taken = 1'b1;
            end

            default: begin
                branch_taken = 1'b0;
            end

        endcase

    end

endmodule