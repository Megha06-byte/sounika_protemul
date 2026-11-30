`timescale 1ns/1ps

`include "defines.vh"

module tb_branch_unit;

reg [1:0] branch_op;
    reg branch_uses_reg;
    reg [15:0] branch_data;
    reg [7:0] branch_address;

wire branch_taken;
    wire [7:0] branch_target;

integer tests;
    integer errors;

branch_unit dut (
        .branch_op(branch_op),
        .branch_uses_reg(branch_uses_reg),
        .branch_data(branch_data),
        .branch_address(branch_address),
        .branch_taken(branch_taken),
        .branch_target(branch_target)
    );

task check;
        input expected_taken;
        input [7:0] expected_target;
        input [200*8-1:0] msg;

begin
            #1;
            tests = tests + 1;

if ((branch_taken !== expected_taken) ||
                (branch_target !== expected_target)) begin

$display("FAIL: %0s", msg);
                $display("  Expected taken=%b target=%h",
                         expected_taken, expected_target);
                $display("  Actual   taken=%b target=%h",
                         branch_taken, branch_target);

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

branch_op = `BR_NOP;
        branch_uses_reg = 0;
        branch_data = 16'h0000;
        branch_address = 8'h00;

// -----------------------------------------
        // NOP
        // -----------------------------------------

branch_op = `BR_NOP;
        check(0, 8'h00, "NOP");

branch_address = 8'hFF;
        check(0, 8'hFF, "NOP with maximum target");

// -----------------------------------------
        // JMP
        // -----------------------------------------

branch_op = `BR_JMP;
        branch_address = 8'h00;
        check(1, 8'h00, "JMP to address zero");

branch_address = 8'hFF;
        check(1, 8'hFF, "JMP to maximum address");

branch_address = 8'h80;
        check(1, 8'h80, "JMP to middle address");

// -----------------------------------------
        // JNZ
        // -----------------------------------------

branch_op = `BR_JNZ;
        branch_uses_reg = 1;
        branch_address = 8'h42;

branch_data = 16'h0001;
        check(1, 8'h42, "JNZ with value 1");

branch_data = 16'hFFFF;
        check(1, 8'h42, "JNZ with maximum value");

branch_data = 16'h8000;
        check(1, 8'h42, "JNZ with MSB set");

branch_data = 16'h0000;
        check(0, 8'h42, "JNZ with zero");

// -----------------------------------------
        // JZ
        // -----------------------------------------

branch_op = `BR_JZ;
        branch_data = 16'h0000;

        check(1, 8'h42, "JZ with zero");

branch_data = 16'h0001;
        check(0, 8'h42, "JZ with value 1");

branch_data = 16'hFFFF;
        check(0, 8'h42, "JZ with maximum value");

// -----------------------------------------
        // Register usage disabled
        // -----------------------------------------

        branch_uses_reg = 0;

branch_op = `BR_JNZ;
        branch_data = 16'h1234;
        check(0, 8'h42, "JNZ with unused register");

branch_op = `BR_JZ;
        branch_data = 16'h0000;
        check(0, 8'h42, "JZ with unused register");

// JMP does not require a register
        branch_op = `BR_JMP;
        check(1, 8'h42, "JMP without register");

// -----------------------------------------
        // Invalid branch opcode
        // -----------------------------------------

// No register operand available for JZ
branch_op = `BR_JZ;
branch_uses_reg = 0;
branch_data = 16'h0000;
check(0, 8'h42, "JZ without valid register operand");

// -----------------------------------------
        // Asynchronous target update
        // -----------------------------------------

branch_op = `BR_JMP;
        branch_address = 8'h11;
        check(1, 8'h11, "Target changes to 0x11");

branch_address = 8'hE7;
        check(1, 8'hE7, "Target changes to 0xE7");

// -----------------------------------------
        // Summary
        // -----------------------------------------

$display("--------------------------------");
        $display("BRANCH UNIT TEST SUMMARY");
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