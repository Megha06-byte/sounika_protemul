
`timescale 1ns/1ps

module tb_pin_controller;

    reg clk;
    reg reset;

    reg [7:0] pin_in;

    reg [1:0] pin_op;
    reg [7:0] pin_mask;
    reg [7:0] write_data;
    reg [7:0] pin_open_drain;

    wire [7:0] pin_sampled;
    wire [7:0] read_data;

    wire [7:0] pin_out;
    wire [7:0] pin_oe;

    wire [7:0] pin_drive;
    wire [7:0] pin_drive_enable;

    integer tests;
    integer errors;

    localparam PIN_NOP    = 2'b00;
    localparam PIN_WRITE  = 2'b01;
    localparam PIN_READ   = 2'b10;
    localparam PIN_SET_OE = 2'b11;

    pin_controller dut (
        .clk(clk),
        .reset(reset),
        .pin_in(pin_in),
        .pin_op(pin_op),
        .pin_mask(pin_mask),
        .write_data(write_data),
        .pin_open_drain(pin_open_drain),
        .pin_sampled(pin_sampled),
        .read_data(read_data),
        .pin_out(pin_out),
        .pin_oe(pin_oe),
        .pin_drive(pin_drive),
        .pin_drive_enable(pin_drive_enable)
    );

    always #5 clk = ~clk;

    task check;
        input [7:0] expected_sampled;
        input [7:0] expected_read;
        input [7:0] expected_out;
        input [7:0] expected_oe;
        input [7:0] expected_drive;
        input [7:0] expected_drive_enable;
        input [200*8-1:0] msg;

        begin
            #1;
            tests = tests + 1;

            if ((pin_sampled !== expected_sampled) ||
                (read_data !== expected_read) ||
                (pin_out !== expected_out) ||
                (pin_oe !== expected_oe) ||
                (pin_drive !== expected_drive) ||
                (pin_drive_enable !== expected_drive_enable)) begin

                $display("FAIL: %0s", msg);
                $display("  sampled: expected=%h actual=%h",
                         expected_sampled, pin_sampled);
                $display("  read:    expected=%h actual=%h",
                         expected_read, read_data);
                $display("  out:     expected=%h actual=%h",
                         expected_out, pin_out);
                $display("  oe:      expected=%h actual=%h",
                         expected_oe, pin_oe);
                $display("  drive:   expected=%h actual=%h",
                         expected_drive, pin_drive);
                $display("  drive_en: expected=%h actual=%h",
                         expected_drive_enable, pin_drive_enable);

                errors = errors + 1;
            end
            else begin
                $display("PASS: %0s", msg);
            end
        end
    endtask

    task write_pins;
        input [7:0] mask;
        input [7:0] data;
        begin
            @(negedge clk);
            pin_op = PIN_WRITE;
            pin_mask = mask;
            write_data = data;

            @(posedge clk);
            #1;
            pin_op = PIN_NOP;
        end
    endtask

    task set_oe;
        input [7:0] data;
        begin
            @(negedge clk);
            pin_op = PIN_SET_OE;
            write_data = data;

            @(posedge clk);
            #1;
            pin_op = PIN_NOP;
        end
    endtask

    initial begin

        clk = 0;
        reset = 1;

        pin_in = 0;
        pin_op = PIN_NOP;
        pin_mask = 0;
        write_data = 0;
        pin_open_drain = 0;

        tests = 0;
        errors = 0;

        // -----------------------------------------
        // Reset
        // -----------------------------------------

        repeat (2) @(posedge clk);
        #1;
        reset = 0;

        check(8'h00, 8'h00, 8'h00, 8'h00,
              8'h00, 8'h00, "Reset");

        // -----------------------------------------
        // Two-flop input synchronization
        // -----------------------------------------

        pin_in = 8'hA5;

        @(posedge clk);
        #1;

        check(8'h00, 8'h00, 8'h00, 8'h00,
              8'h00, 8'h00, "Input after first synchronizer stage");

        @(posedge clk);
        #1;

        check(8'hA5, 8'h00, 8'h00, 8'h00,
              8'h00, 8'h00, "Input after second synchronizer stage");

        // -----------------------------------------
        // Masked read
        // -----------------------------------------

        pin_op = PIN_READ;
        pin_mask = 8'b00001111;

        check(8'hA5, 8'h05, 8'h00, 8'h00,
              8'h00, 8'h00, "Masked read");

        pin_mask = 8'b11110000;

        check(8'hA5, 8'hA0, 8'h00, 8'h00,
              8'h00, 8'h00, "Read upper four pins");

        pin_op = PIN_NOP;

        // -----------------------------------------
        // Masked output write
        // -----------------------------------------

        write_pins(8'h0F, 8'h05);

        check(8'hA5, 8'h05, 8'h05, 8'h00,
              8'h00, 8'h00, "Write lower four pins");

        write_pins(8'hF0, 8'hA0);

        check(8'hA5, 8'hA0, 8'hA5, 8'h00,
              8'h00, 8'h00, "Write upper four pins");

        // Update only bit 0
        write_pins(8'h01, 8'h00);

        check(8'hA5, 8'h01, 8'hA4, 8'h00,
              8'h00, 8'h00, "Masked write preserves other pins");

        // -----------------------------------------
        // Output enable configuration
        // -----------------------------------------

        set_oe(8'hFF);

        check(8'hA5, 8'h01, 8'hA4, 8'hFF,
              8'hA4, 8'hFF, "Enable all push-pull outputs");

        set_oe(8'h0F);

        check(8'hA5, 8'h01, 8'hA4, 8'h0F,
              8'h04, 8'h0F, "Enable only lower four outputs");

        // -----------------------------------------
        // Open-drain behavior
        // -----------------------------------------

        pin_open_drain = 8'hFF;

        // Stored output 0, OE 1 -> drive LOW.
        set_oe(8'hFF);
        write_pins(8'hFF, 8'h00);

        check(8'hA5, 8'hA5, 8'h00, 8'hFF,
              8'h00, 8'hFF, "Open-drain drives LOW");

        // Stored output 1, OE 1 -> release.
        write_pins(8'hFF, 8'hFF);

        check(8'hA5, 8'hA5, 8'hFF, 8'hFF,
              8'h00, 8'h00, "Open-drain releases HIGH");

        // OE 0 -> release regardless of output value.
        set_oe(8'h00);

        check(8'hA5, 8'hA5, 8'hFF, 8'h00,
              8'h00, 8'h00, "Open-drain releases when OE is disabled");

        // -----------------------------------------
        // Mixed push-pull and open-drain pins
        // -----------------------------------------

        pin_open_drain = 8'b00001111;

        set_oe(8'hFF);
        write_pins(8'hFF, 8'hFF);

        check(8'hA5, 8'hA5, 8'hFF, 8'hFF,
              8'hF0, 8'hF0, "Mixed push-pull and open-drain HIGH");

        write_pins(8'hFF, 8'h00);

        check(8'hA5, 8'hA5, 8'h00, 8'hFF,
              8'h00, 8'hFF, "Mixed push-pull and open-drain LOW");

        // -----------------------------------------
        // Reset during configured operation
        // -----------------------------------------

        @(negedge clk);
        reset = 1;

        @(posedge clk);
        #1;
        reset = 0;

        check(8'h00, 8'h00, 8'h00, 8'h00,
              8'h00, 8'h00, "Reset clears pin state and synchronizer");

        // -----------------------------------------
        // Summary
        // -----------------------------------------

        $display("--------------------------------");
        $display("PIN CONTROLLER TEST SUMMARY");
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
