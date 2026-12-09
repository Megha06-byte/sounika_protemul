`timescale 1ns/1ps
`include "defines.vh"

module tb_wcet;

    reg clk = 0;
    reg reset = 1;

    reg prog_we = 0;
    reg [7:0] prog_addr = 0;
    reg [15:0] prog_data = 0;
    reg prog_clear = 0;

    reg [7:0] pin_in = 0;
    reg [7:0] pin_open_drain = 0;

    wire [7:0] pin_out, pin_oe;
    wire [7:0] pin_drive, pin_drive_enable;
    wire halted, faulted;
    wire timing_busy, timing_timeout, timing_error;

    integer cycles = 0;
    integer raw_stalls = 0;
    integer branches = 0;
    integer ex_instructions = 0;

    processor dut (
        .clk(clk),
        .reset(reset),
        .prog_we(prog_we),
        .prog_addr(prog_addr),
        .prog_data(prog_data),
        .prog_clear(prog_clear),
        .pin_in(pin_in),
        .pin_open_drain(pin_open_drain),
        .pin_out(pin_out),
        .pin_oe(pin_oe),
        .pin_drive(pin_drive),
        .pin_drive_enable(pin_drive_enable),
        .halted(halted),
        .faulted(faulted),
        .timing_busy(timing_busy),
        .timing_timeout(timing_timeout),
        .timing_error(timing_error)
    );

    always #5 clk = ~clk;

    // Instruction encoders
    function [15:0] enc_ldi(input [2:0] rd, input [7:0] imm);
        enc_ldi = {`OP_LDI, rd, imm};
    endfunction

    function [15:0] enc_sub(
        input [2:0] rd,
        input [2:0] rs1,
        input [2:0] rs2
    );
        enc_sub = {`OP_SUB, rd, rs1, rs2, 2'b00};
    endfunction

    function [15:0] enc_jnz(input [2:0] rs, input [7:0] addr);
        enc_jnz = {`OP_JNZ, rs, addr};
    endfunction

    function [15:0] enc_halt;
        enc_halt = {`OP_HALT, 11'b0};
    endfunction

    task load_instruction(input [7:0] addr, input [15:0] instr);
        begin
            @(negedge clk);
            prog_we = 1;
            prog_addr = addr;
            prog_data = instr;
            @(negedge clk);
            prog_we = 0;
        end
    endtask

    // Count actual RTL events.
    always @(posedge clk) begin
        if (!reset && !halted) begin
            cycles = cycles + 1;

            if (dut.ex_valid)
                ex_instructions = ex_instructions + 1;

            if (dut.h_pc_stall && !dut.timing_active)
                raw_stalls = raw_stalls + 1;

            if (dut.branch_taken)
                branches = branches + 1;
        end
    end

    initial begin
        // Clear old program.
        prog_clear = 1;
        repeat (2) @(negedge clk);
        prog_clear = 0;

        // Load the program.
        load_instruction(0, enc_ldi(1, 10));
        load_instruction(1, enc_ldi(2, 1));
        load_instruction(2, enc_sub(1, 1, 2));
        load_instruction(3, enc_jnz(1, 2));
        load_instruction(4, enc_halt());

        // Start processor.
        reset = 0;

        wait(halted);
        @(negedge clk);

        $display("\n========== RTL WCET REPORT ==========");
        $display("Measured cycles      : %0d", cycles);
        $display("EX valid observations: %0d", ex_instructions);
        $display("RAW stall cycles     : %0d", raw_stalls);
        $display("Taken branches       : %0d", branches);
        $display("Expected branch cost : %0d", branches * 2);
        $display("=====================================");

        if (faulted)
            $display("FAIL: Processor faulted");
        else
            $display("PASS: Program halted without fault");

        $finish;
    end

    initial begin
        #100000;
        $display("TIMEOUT: Processor did not halt");
        $finish;
    end

endmodule