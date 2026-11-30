`timescale 1ns/1ps

`include "defines.vh"

module tb_execute_stage;

    reg [4:0] opcode;
    reg [3:0] alu_op;
    reg [1:0] branch_op;
    reg branch_uses_reg;

    reg [2:0] rs1, rs2;
    reg [15:0] reg_data1, reg_data2;

    reg [7:0] imm8;
    reg [7:0] pc;

    reg exmem_reg_write;
    reg [2:0] exmem_rd;
    reg [15:0] exmem_result;

    reg memwb_reg_write;
    reg [2:0] memwb_rd;
    reg [15:0] memwb_result;

    reg uses_rs1, uses_rs2;

    wire [15:0] ex_result;
    wire ex_zero;
    wire branch_taken;
    wire [7:0] branch_target;

    integer tests;
    integer errors;

    execute_stage dut (
        .opcode(opcode),
        .alu_op(alu_op),
        .branch_op(branch_op),
        .branch_uses_reg(branch_uses_reg),

        .rs1(rs1),
        .rs2(rs2),
        .reg_data1(reg_data1),
        .reg_data2(reg_data2),

        .imm8(imm8),
        .pc(pc),

        .exmem_reg_write(exmem_reg_write),
        .exmem_rd(exmem_rd),
        .exmem_result(exmem_result),

        .memwb_reg_write(memwb_reg_write),
        .memwb_rd(memwb_rd),
        .memwb_result(memwb_result),

        .uses_rs1(uses_rs1),
        .uses_rs2(uses_rs2),

        .ex_result(ex_result),
        .ex_zero(ex_zero),

        .branch_taken(branch_taken),
        .branch_target(branch_target)
    );

    task check;
        input [15:0] expected_result;
        input expected_zero;
        input expected_branch;
        input [7:0] expected_target;
        input [200*8-1:0] msg;

        begin
            #1;
            tests = tests + 1;

            if ((ex_result !== expected_result) ||
                (ex_zero !== expected_zero) ||
                (branch_taken !== expected_branch) ||
                (branch_target !== expected_target)) begin

                $display("FAIL: %0s", msg);
                $display("  Result: expected=%h actual=%h",
                         expected_result, ex_result);
                $display("  Zero:   expected=%b actual=%b",
                         expected_zero, ex_zero);
                $display("  Branch: expected=%b actual=%b",
                         expected_branch, branch_taken);
                $display("  Target: expected=%h actual=%h",
                         expected_target, branch_target);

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

        // Default initialization
        opcode = `OP_ADD;
        alu_op = `ALU_ADD;
        branch_op = `BR_NOP;
        branch_uses_reg = 0;

        rs1 = 0;
        rs2 = 1;
        reg_data1 = 16'h0010;
        reg_data2 = 16'h0020;

        imm8 = 8'h00;
        pc = 8'h10;

        exmem_reg_write = 0;
        exmem_rd = 0;
        exmem_result = 0;

        memwb_reg_write = 0;
        memwb_rd = 0;
        memwb_result = 0;

        uses_rs1 = 1;
        uses_rs2 = 1;

        // -----------------------------------------
        // Basic ALU execution
        // -----------------------------------------

        check(16'h0030, 0, 0, 8'h00, "ADD");

        alu_op = `ALU_SUB;
        check(16'hFFF0, 0, 0, 8'h00, "SUB");

        alu_op = `ALU_AND;
        check(16'h0000, 1, 0, 8'h00, "AND");

        alu_op = `ALU_OR;
        check(16'h0030, 0, 0, 8'h00, "OR");

        // -----------------------------------------
        // LDI immediate selection
        // -----------------------------------------

        opcode = `OP_LDI;
        alu_op = `ALU_MOV;
        imm8 = 8'hA5;
        reg_data1 = 16'h1234;

        check(16'h00A5, 0, 0, 8'hA5, "LDI uses immediate");

        // -----------------------------------------
        // EX/MEM forwarding
        // -----------------------------------------

        opcode = `OP_ADD;
        alu_op = `ALU_ADD;

        rs1 = 3'd2;
        rs2 = 3'd3;

        reg_data1 = 16'h0010;
        reg_data2 = 16'h0020;

        exmem_reg_write = 1;
        exmem_rd = 3'd2;
        exmem_result = 16'h0100;

        check(16'h0120, 0, 0, 8'hA5, "EX/MEM forwards operand A");

        exmem_rd = 3'd3;
        exmem_result = 16'h0200;

        check(16'h0210, 0, 0, 8'hA5, "EX/MEM forwards operand B");

        // -----------------------------------------
        // MEM/WB forwarding
        // -----------------------------------------

        exmem_reg_write = 0;

        memwb_reg_write = 1;
        memwb_rd = 3'd2;
        memwb_result = 16'h0300;

        check(16'h0320, 0, 0, 8'hA5, "MEM/WB forwards operand A");

        memwb_rd = 3'd3;
        memwb_result = 16'h0400;

        check(16'h0410, 0, 0, 8'hA5, "MEM/WB forwards operand B");

        // -----------------------------------------
        // EX/MEM priority over MEM/WB
        // -----------------------------------------

        exmem_reg_write = 1;
        exmem_rd = 3'd2;
        exmem_result = 16'h0050;

        memwb_reg_write = 1;
        memwb_rd = 3'd2;
        memwb_result = 16'h0090;

        check(16'h0070, 0, 0, 8'hA5, "EX/MEM priority");

        // -----------------------------------------
        // No forwarding for unused source
        // -----------------------------------------

        uses_rs1 = 0;
        uses_rs2 = 1;

        exmem_rd = 3'd2;
        exmem_result = 16'hFFFF;

        memwb_reg_write = 0;
        exmem_reg_write = 0;

        reg_data1 = 16'h0011;
        reg_data2 = 16'h0022;

        check(16'h0033, 0, 0, 8'hA5, "Unused source not forwarded");

                // -----------------------------------------
        // Branch tests
        // -----------------------------------------

        alu_op = `ALU_MOV;
        uses_rs1 = 1;
        uses_rs2 = 0;

        branch_op = `BR_JMP;
        branch_uses_reg = 0;
        imm8 = 8'h7A;
        reg_data1 = 16'h0011;

        check(16'h0011, 0, 1, 8'h7A, "JMP");

        branch_op = `BR_JNZ;
        branch_uses_reg = 1;
        reg_data1 = 16'h0001;

        check(16'h0001, 0, 1, 8'h7A, "JNZ taken");

        reg_data1 = 16'h0000;

        check(16'h0000, 1, 0, 8'h7A, "JNZ not taken");

        branch_op = `BR_JZ;
        reg_data1 = 16'h0000;

        check(16'h0000, 1, 1, 8'h7A, "JZ taken");

        reg_data1 = 16'h0001;

        check(16'h0001, 0, 0, 8'h7A, "JZ not taken");

        // Branch must use forwarded value
        branch_op = `BR_JNZ;
        reg_data1 = 16'h0000;

        exmem_reg_write = 1;
        exmem_rd = rs1;
        exmem_result = 16'h0005;

        check(16'h0005, 0, 1, 8'h7A, "Branch uses forwarded value");

        // Branch disabled
        branch_op = `BR_NOP;
        check(16'h0005, 0, 0, 8'h7A, "No branch");
        // -----------------------------------------
        // Final summary
        // -----------------------------------------

        $display("--------------------------------");
        $display("EXECUTE STAGE TEST SUMMARY");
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