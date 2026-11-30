
`timescale 1ns/1ps

`include "defines.vh"

module tb_alu;

    reg [3:0] alu_op;
    reg [15:0] operand_a;
    reg [15:0] operand_b;

    wire [15:0] result;
    wire zero;

    integer tests;
    integer errors;

    alu dut (
        .alu_op(alu_op),
        .operand_a(operand_a),
        .operand_b(operand_b),
        .result(result),
        .zero(zero)
    );

    task check;
        input [15:0] expected_result;
        input expected_zero;
        input [200*8-1:0] msg;

        begin
            #1;
            tests = tests + 1;

            if ((result !== expected_result) ||
                (zero !== expected_zero)) begin

                $display("FAIL: %0s", msg);
                $display("  Expected result=%h zero=%b",
                         expected_result, expected_zero);
                $display("  Actual   result=%h zero=%b",
                         result, zero);

                errors = errors + 1;
            end
            else begin
                $display("PASS: %0s", msg);
            end
        end
    endtask

    initial begin

        tests = 0;
        errors = 0;

        alu_op = `ALU_NOP;
        operand_a = 0;
        operand_b = 0;

        // MOV
        alu_op = `ALU_MOV;
        operand_a = 16'hABCD;
        operand_b = 16'h1234;
        check(16'hABCD, 0, "MOV");

        alu_op = `ALU_MOV;
        operand_a = 16'h0000;
        check(16'h0000, 1, "MOV zero");

        // ADD
        alu_op = `ALU_ADD;
        operand_a = 16'h1234;
        operand_b = 16'h1111;
        check(16'h2345, 0, "ADD");

        alu_op = `ALU_ADD;
        operand_a = 16'hFFFF;
        operand_b = 16'h0001;
        check(16'h0000, 1, "ADD overflow wraps around");

        // SUB
        alu_op = `ALU_SUB;
        operand_a = 16'h1234;
        operand_b = 16'h0034;
        check(16'h1200, 0, "SUB");

        alu_op = `ALU_SUB;
        operand_a = 16'h0000;
        operand_b = 16'h0001;
        check(16'hFFFF, 0, "SUB underflow wraps around");

        // AND
        alu_op = `ALU_AND;
        operand_a = 16'hF0F0;
        operand_b = 16'h0FF0;
        check(16'h00F0, 0, "AND");

        alu_op = `ALU_AND;
        operand_a = 16'hAAAA;
        operand_b = 16'h5555;
        check(16'h0000, 1, "AND zero");

        // OR
        alu_op = `ALU_OR;
        operand_a = 16'hF000;
        operand_b = 16'h000F;
        check(16'hF00F, 0, "OR");

        // SHL
        alu_op = `ALU_SHL;
        operand_a = 16'h0001;
        operand_b = 16'd4;
        check(16'h0010, 0, "SHL by 4");

        alu_op = `ALU_SHL;
        operand_a = 16'h8000;
        operand_b = 16'd1;
        check(16'h0000, 1, "SHL discards MSB");

        alu_op = `ALU_SHL;
        operand_a = 16'h1234;
        operand_b = 16'd0;
        check(16'h1234, 0, "SHL by zero");

        alu_op = `ALU_SHL;
        operand_a = 16'hFFFF;
        operand_b = 16'd15;
        check(16'h8000, 0, "SHL by maximum amount");

        // SHR
        alu_op = `ALU_SHR;
        operand_a = 16'h8000;
        operand_b = 16'd4;
        check(16'h0800, 0, "SHR by 4");

        alu_op = `ALU_SHR;
        operand_a = 16'hFFFF;
        operand_b = 16'd15;
        check(16'h0001, 0, "SHR by maximum amount");

        alu_op = `ALU_SHR;
        operand_a = 16'h1234;
        operand_b = 16'd0;
        check(16'h1234, 0, "SHR by zero");

        // BITTST
        alu_op = `ALU_BITTST;
        operand_a = 16'b1000000000000001;
        operand_b = 16'd15;
        check(16'h0001, 0, "BITTST MSB");

        alu_op = `ALU_BITTST;
        operand_a = 16'b1000000000000001;
        operand_b = 16'd0;
        check(16'h0001, 0, "BITTST LSB");

        alu_op = `ALU_BITTST;
        operand_a = 16'b1000000000000001;
        operand_b = 16'd5;
        check(16'h0000, 1, "BITTST unset bit");

        // NOP
        alu_op = `ALU_NOP;
        operand_a = 16'hFFFF;
        operand_b = 16'hFFFF;
        check(16'h0000, 1, "NOP");

        // Invalid operation
        alu_op = 4'b1111;
        operand_a = 16'hFFFF;
        operand_b = 16'hFFFF;
        check(16'h0000, 1, "Invalid opcode");

        $display("--------------------------------");
        $display("ALU Test Summary");
        $display("Total checks : %0d", tests);
        $display("Passed       : %0d", tests-errors);
        $display("Failed       : %0d", errors);
        $display("--------------------------------");

        if (errors == 0)
            $display("ALL TESTS PASSED");
        else
            $display("TESTBENCH FAILED");

        $finish;

    end

endmodule
