
`timescale 1ns/1ps

module tb_reg_file;

    reg clk;
    reg reset;

    reg [2:0] rs1, rs2;
    wire [15:0] read_data1, read_data2;

    reg [2:0] rd;
    reg [15:0] write_data;
    reg reg_write;

    integer errors;
    integer tests;
    integer i;

    reg_file dut (
        .clk(clk),
        .reset(reset),
        .rs1(rs1),
        .read_data1(read_data1),
        .rs2(rs2),
        .read_data2(read_data2),
        .rd(rd),
        .write_data(write_data),
        .reg_write(reg_write)
    );

    // 10 ns clock
    always #5 clk = ~clk;

    task check_read1;
        input [15:0] expected;
        input [200*8-1:0] msg;
        begin
            tests = tests + 1;
            if (read_data1 !== expected) begin
                $display("FAIL: %0s | Expected=%h Got=%h",
                         msg, expected, read_data1);
                errors = errors + 1;
            end
            else begin
                $display("PASS: %0s", msg);
            end
        end
    endtask

    task check_read2;
        input [15:0] expected;
        input [200*8-1:0] msg;
        begin
            tests = tests + 1;
            if (read_data2 !== expected) begin
                $display("FAIL: %0s | Expected=%h Got=%h",
                         msg, expected, read_data2);
                errors = errors + 1;
            end
            else begin
                $display("PASS: %0s", msg);
            end
        end
    endtask

    task write_register;
        input [2:0] address;
        input [15:0] data;
        begin
            @(negedge clk);
            rd = address;
            write_data = data;
            reg_write = 1'b1;

            @(posedge clk);
            #1;
            reg_write = 1'b0;
        end
    endtask

    initial begin
        clk = 0;
        reset = 0;
        rs1 = 0;
        rs2 = 0;
        rd = 0;
        write_data = 0;
        reg_write = 0;
        errors = 0;
        tests = 0;

        // Reset
        @(negedge clk);
        reset = 1;

        @(posedge clk);
        #1;
        reset = 0;

        // Check every register after reset
        for (i = 0; i < 8; i = i + 1) begin
            rs1 = i;
            rs2 = i;
            #1;
            check_read1(16'h0000, "Reset check: read port 1");
            check_read2(16'h0000, "Reset check: read port 2");
        end

        // Write distinct values into all registers
        for (i = 0; i < 8; i = i + 1)
            write_register(i, 16'h1000 + i);

        // Check independent read ports
        rs1 = 3'd2;
        rs2 = 3'd6;
        #1;
        check_read1(16'h1002, "Independent read port 1");
        check_read2(16'h1006, "Independent read port 2");

        // Change read addresses without a clock edge
        rs1 = 3'd7;
        rs2 = 3'd1;
        #1;
        check_read1(16'h1007, "Asynchronous read port 1");
        check_read2(16'h1001, "Asynchronous read port 2");

        // Write disabled: existing values must remain unchanged
        @(negedge clk);
        rd = 3'd2;
        write_data = 16'hFFFF;
        reg_write = 0;

        @(posedge clk);
        #1;

        rs1 = 3'd2;
        #1;
        check_read1(16'h1002, "Write disabled");

        // Same-cycle read/write: old value before edge,
        // new value after edge
        @(negedge clk);
        rd = 3'd3;
        write_data = 16'hABCD;
        reg_write = 1;
        rs1 = 3'd3;
        #1;
        check_read1(16'h1003, "Read before write edge");

        @(posedge clk);
        #1;
        reg_write = 0;
        check_read1(16'hABCD, "Read after write edge");

        // Reset must override a simultaneous write
        @(negedge clk);
        reset = 1;
        rd = 3'd3;
        write_data = 16'h5555;
        reg_write = 1;

        @(posedge clk);
        #1;
        reset = 0;
        reg_write = 0;

        rs1 = 3'd3;
        #1;
        check_read1(16'h0000, "Reset overrides write");

        // Final result
        $display("--------------------------------");
        $display("Register File Test Summary");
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
