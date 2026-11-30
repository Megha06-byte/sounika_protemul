
`timescale 1ns/1ps

`include "defines.vh"

module tb_instr_decode;

    // --------------------------------------------------------
    // DUT INPUT
    // --------------------------------------------------------

    reg [15:0] instr;

    // --------------------------------------------------------
    // DUT OUTPUTS
    // --------------------------------------------------------

    wire [4:0] opcode;
    wire [2:0] rd;
    wire [2:0] rs1;
    wire [2:0] rs2;
    wire [7:0] imm8;

    wire valid;
    wire illegal;
    wire halt;

    wire uses_rs1;
    wire uses_rs2;
    wire reg_write;

    wire [2:0] unit_sel;
    wire [3:0] alu_op;

    wire [1:0] pin_op;
    wire [7:0] pin_mask;

    wire [1:0] timing_op;
    wire [2:0] pin_index;
    wire [1:0] wait_cond;

    wire [1:0] branch_op;
    wire branch_uses_reg;

    wire wb_from_pin;

    integer errors;
    integer tests;

    // --------------------------------------------------------
    // DUT INSTANTIATION
    // --------------------------------------------------------

    instr_decode dut (
        .instr(instr),

        .opcode(opcode),
        .rd(rd),
        .rs1(rs1),
        .rs2(rs2),
        .imm8(imm8),

        .valid(valid),
        .illegal(illegal),
        .halt(halt),

        .uses_rs1(uses_rs1),
        .uses_rs2(uses_rs2),
        .reg_write(reg_write),

        .unit_sel(unit_sel),
        .alu_op(alu_op),

        .pin_op(pin_op),
        .pin_mask(pin_mask),

        .timing_op(timing_op),
        .pin_index(pin_index),
        .wait_cond(wait_cond),

        .branch_op(branch_op),
        .branch_uses_reg(branch_uses_reg),

        .wb_from_pin(wb_from_pin)
    );

    // --------------------------------------------------------
    // GENERIC CHECK TASK
    // --------------------------------------------------------

    task check;
        input [255:0] test_name;
        input [31:0] actual;
        input [31:0] expected;

        begin
            tests = tests + 1;

            if (actual !== expected) begin
                errors = errors + 1;

                $display(
                    "FAIL: %0s | Expected = %h | Actual = %h",
                    test_name, expected, actual
                );
            end
            else begin
                $display("PASS: %0s", test_name);
            end
        end
    endtask

    // --------------------------------------------------------
    // INSTRUCTION DRIVER
    // --------------------------------------------------------

    task apply_instruction;
        input [15:0] instruction;

        begin
            instr = instruction;
            #5;
        end
    endtask

    // --------------------------------------------------------
    // TEST SEQUENCE
    // --------------------------------------------------------

    initial begin

        errors = 0;
        tests  = 0;
        instr  = 16'b0;

        #10;

        $display("\n======================================");
        $display(" INSTRUCTION DECODER TESTBENCH");
        $display("======================================\n");

        // ====================================================
        // 1. ADD
        // ADD R1, R2, R3
        // ====================================================

        $display("\n--- ADD ---");

        apply_instruction(
            {`OP_ADD, 3'd1, 3'd2, 3'd3, 2'b00}
        );

        check("ADD opcode", opcode, `OP_ADD);
        check("ADD destination", rd, 1);
        check("ADD source 1", rs1, 2);
        check("ADD source 2", rs2, 3);

        check("ADD uses rs1", uses_rs1, 1);
        check("ADD uses rs2", uses_rs2, 1);
        check("ADD register write", reg_write, 1);

        check("ADD execution unit", unit_sel, `UNIT_ALU);
        check("ADD ALU operation", alu_op, `ALU_ADD);

        check("ADD valid", valid, 1);
        check("ADD not illegal", illegal, 0);

        // ====================================================
        // 2. SUB
        // SUB R4, R5, R6
        // ====================================================

        $display("\n--- SUB ---");

        apply_instruction(
            {`OP_SUB, 3'd4, 3'd5, 3'd6, 2'b00}
        );

        check("SUB destination", rd, 4);
        check("SUB source 1", rs1, 5);
        check("SUB source 2", rs2, 6);
        check("SUB ALU operation", alu_op, `ALU_SUB);
        check("SUB execution unit", unit_sel, `UNIT_ALU);
        check("SUB register write", reg_write, 1);

        // ====================================================
        // 3. AND
        // ====================================================

        $display("\n--- AND ---");

        apply_instruction(
            {`OP_AND, 3'd1, 3'd2, 3'd3, 2'b00}
        );

        check("AND ALU operation", alu_op, `ALU_AND);
        check("AND execution unit", unit_sel, `UNIT_ALU);
        check("AND register write", reg_write, 1);

        // ====================================================
        // 4. OR
        // ====================================================

        $display("\n--- OR ---");

        apply_instruction(
            {`OP_OR, 3'd1, 3'd2, 3'd3, 2'b00}
        );

        check("OR ALU operation", alu_op, `ALU_OR);
        check("OR execution unit", unit_sel, `UNIT_ALU);

        // ====================================================
        // 5. SHL
        // ====================================================

        $display("\n--- SHL ---");

        apply_instruction(
            {`OP_SHL, 3'd1, 3'd2, 3'd3, 2'b00}
        );

        check("SHL ALU operation", alu_op, `ALU_SHL);
        check("SHL source 1", rs1, 2);
        check("SHL source 2", rs2, 3);
        check("SHL uses both operands",
              {uses_rs1, uses_rs2}, 2'b11);

        // ====================================================
        // 6. SHR
        // ====================================================

        $display("\n--- SHR ---");

        apply_instruction(
            {`OP_SHR, 3'd1, 3'd2, 3'd3, 2'b00}
        );

        check("SHR ALU operation", alu_op, `ALU_SHR);

        // ====================================================
        // 7. BITTST
        // ====================================================

        $display("\n--- BITTST ---");

        apply_instruction(
            {`OP_BITTST, 3'd1, 3'd2, 3'd3, 2'b00}
        );

        check("BITTST ALU operation", alu_op, `ALU_BITTST);
        check("BITTST destination", rd, 1);
        check("BITTST register write", reg_write, 1);

        // ====================================================
        // 8. MOV
        // MOV R1, R2
        // ====================================================

        $display("\n--- MOV ---");

        apply_instruction(
            {`OP_MOV, 3'd1, 3'd2, 5'b00000}
        );

        check("MOV destination", rd, 1);
        check("MOV source", rs1, 2);
        check("MOV ALU operation", alu_op, `ALU_MOV);
        check("MOV uses only rs1",
              {uses_rs1, uses_rs2}, 2'b10);

        // ====================================================
        // 9. LDI
        // LDI R4, 0xA5
        // ====================================================

        $display("\n--- LDI ---");

        apply_instruction(
            {`OP_LDI, 3'd4, 8'hA5}
        );

        check("LDI destination", rd, 4);
        check("LDI immediate", imm8, 8'hA5);
        check("LDI register write", reg_write, 1);
        check("LDI ALU operation", alu_op, `ALU_MOV);
        check("LDI does not use source registers",
              {uses_rs1, uses_rs2}, 2'b00);

        // ====================================================
        // 10. PIN_OUT
        // PIN_OUT R2, 0x0F
        // ====================================================

        $display("\n--- PIN_OUT ---");

        apply_instruction(
            {`OP_PIN_OUT, 3'd2, 8'h0F}
        );

        check("PIN_OUT source register", rs1, 2);
        check("PIN_OUT pin mask", pin_mask, 8'h0F);
        check("PIN_OUT operation", pin_op, `PIN_WRITE);
        check("PIN_OUT execution unit", unit_sel, `UNIT_PIN);
        check("PIN_OUT uses rs1", uses_rs1, 1);
        check("PIN_OUT does not write register", reg_write, 0);

        // ====================================================
        // 11. PIN_IN
        // PIN_IN R3, 0xF0
        // ====================================================

        $display("\n--- PIN_IN ---");

        apply_instruction(
            {`OP_PIN_IN, 3'd3, 8'hF0}
        );

        check("PIN_IN destination", rd, 3);
        check("PIN_IN pin mask", pin_mask, 8'hF0);
        check("PIN_IN operation", pin_op, `PIN_READ);
        check("PIN_IN execution unit", unit_sel, `UNIT_PIN);
        check("PIN_IN register write", reg_write, 1);
        check("PIN_IN writeback source", wb_from_pin, 1);

        // ====================================================
        // 12. SET_OE
        // ====================================================

        $display("\n--- SET_OE ---");

        apply_instruction(
            {`OP_SET_OE, 3'd5, 8'b0}
        );

        check("SET_OE source register", rs1, 5);
        check("SET_OE pin operation", pin_op, `PIN_SET_OE);
        check("SET_OE execution unit", unit_sel, `UNIT_PIN);
        check("SET_OE uses rs1", uses_rs1, 1);

        // ====================================================
        // 13. DELAY
        // DELAY R6
        // ====================================================

        $display("\n--- DELAY ---");

        apply_instruction(
            {`OP_DELAY, 3'd6, 8'b0}
        );

        check("DELAY source register", rs1, 6);
        check("DELAY timing operation",
              timing_op, `TIMING_DELAY);
        check("DELAY execution unit", unit_sel, `UNIT_TIMING);
        check("DELAY uses rs1", uses_rs1, 1);
        check("DELAY does not write register", reg_write, 0);

        // ====================================================
        // 14. WAIT_PIN
        // WAIT_PIN R5, pin 3, rising edge
        // ====================================================

        $display("\n--- WAIT_PIN ---");

        apply_instruction(
            {`OP_WAIT_PIN, 3'd5, 3'd3,
             `WAIT_RISING, 3'b000}
        );

        check("WAIT_PIN timeout register", rs1, 5);
        check("WAIT_PIN pin index", pin_index, 3);
        check("WAIT_PIN condition", wait_cond, `WAIT_RISING);
        check("WAIT_PIN timing operation",
              timing_op, `TIMING_WAIT_PIN);
        check("WAIT_PIN execution unit",
              unit_sel, `UNIT_TIMING);

        // ====================================================
        // 15. JMP
        // ====================================================

        $display("\n--- JMP ---");

        apply_instruction(
            {`OP_JMP, 3'b000, 8'h40}
        );

        check("JMP target", imm8, 8'h40);
        check("JMP branch operation", branch_op, `BR_JMP);
        check("JMP execution unit", unit_sel, `UNIT_BRANCH);
        check("JMP does not use registers",
              {uses_rs1, uses_rs2}, 2'b00);

        // ====================================================
        // 16. JNZ
        // ====================================================

        $display("\n--- JNZ ---");

        apply_instruction(
            {`OP_JNZ, 3'd2, 8'h30}
        );

        check("JNZ test register", rs1, 2);
        check("JNZ target", imm8, 8'h30);
        check("JNZ branch operation", branch_op, `BR_JNZ);
        check("JNZ uses register", branch_uses_reg, 1);
        check("JNZ uses rs1", uses_rs1, 1);

        // ====================================================
        // 17. JZ
        // ====================================================

        $display("\n--- JZ ---");

        apply_instruction(
            {`OP_JZ, 3'd3, 8'h20}
        );

        check("JZ test register", rs1, 3);
        check("JZ target", imm8, 8'h20);
        check("JZ branch operation", branch_op, `BR_JZ);
        check("JZ uses register", branch_uses_reg, 1);

        // ====================================================
        // 18. RET
        // ====================================================

        $display("\n--- RET ---");

        apply_instruction(
            {`OP_RET, 11'b0}
        );

        check("RET execution unit", unit_sel, `UNIT_BRANCH);
        check("RET branch operation", branch_op, `BR_JMP);

        // ====================================================
        // 19. NOP
        // ====================================================

        $display("\n--- NOP ---");

        apply_instruction(
            {`OP_NOP, 11'b0}
        );

        check("NOP valid", valid, 1);
        check("NOP not illegal", illegal, 0);
        check("NOP no execution unit", unit_sel, `UNIT_NONE);
        check("NOP no register write", reg_write, 0);
        check("NOP no halt", halt, 0);

        // ====================================================
        // 20. HALT
        // ====================================================

        $display("\n--- HALT ---");

        apply_instruction(
            {`OP_HALT, 11'b0}
        );

        check("HALT asserted", halt, 1);
        check("HALT valid", valid, 1);
        check("HALT not illegal", illegal, 0);

        // ====================================================
        // 21. ILLEGAL OPCODE
        // ====================================================

        $display("\n--- ILLEGAL OPCODE ---");

        apply_instruction(
            {5'b11111, 11'b0}
        );

        check("Illegal asserted", illegal, 1);
        check("Valid deasserted", valid, 0);
        check("Illegal does not halt", halt, 0);
        check("Illegal no execution unit", unit_sel, `UNIT_NONE);

        // ====================================================
        // 22. DEFAULT SIGNAL RESET CHECK
        // ====================================================

        $display("\n--- DEFAULT SIGNAL CHECK ---");

        check("Illegal no register write", reg_write, 0);
        check("Illegal no ALU operation", alu_op, `ALU_NOP);
        check("Illegal no pin operation", pin_op, `PIN_NOP);
        check("Illegal no timing operation",
              timing_op, `TIMING_NOP);
        check("Illegal no branch operation",
              branch_op, `BR_NOP);
        check("Illegal no pin writeback", wb_from_pin, 0);

        // ====================================================
        // FINAL SUMMARY
        // ====================================================

        $display("\n======================================");
        $display(" TEST SUMMARY");
        $display("======================================");

        $display("Total checks : %0d", tests);
        $display("Passed       : %0d", tests - errors);
        $display("Failed       : %0d", errors);

        if (errors == 0)
            $display("\n*** ALL INSTRUCTION DECODER TESTS PASSED ***");
        else
            $display("\n*** INSTRUCTION DECODER TESTS FAILED ***");

        $display("======================================\n");

        $finish;
    end

endmodule
