
`timescale 1ns/1ps

module tb_spi_programmer;

    reg clk = 0;
    reg reset = 1;

    reg spi_cs_n = 1;
    reg spi_sck = 0;
    reg spi_mosi = 0;

    wire spi_miso;

    wire prog_we;
    wire [7:0] prog_addr;
    wire [15:0] prog_data;
    wire prog_clear;
    wire cpu_reset;

    reg [7:0] read_addr;
    wire [15:0] instruction;
    wire instruction_valid;

    integer errors = 0;

    always #5 clk = ~clk;

    // ------------------------------------------------------------
    // DUT: SPI programmer
    // ------------------------------------------------------------

    spi_programmer dut (
        .clk(clk),
        .reset(reset),

        .spi_cs_n(spi_cs_n),
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso),

        .prog_we(prog_we),
        .prog_addr(prog_addr),
        .prog_data(prog_data),
        .prog_clear(prog_clear),

        .cpu_reset(cpu_reset)
    );

    // ------------------------------------------------------------
    // Instruction memory
    // ------------------------------------------------------------

    instruction_memory imem (
        .clk(clk),
        .reset(cpu_reset),

        .read_addr(read_addr),
        .instruction(instruction),
        .instruction_valid(instruction_valid),

        .prog_we(prog_we),
        .prog_addr(prog_addr),
        .prog_data(prog_data),
        .prog_clear(prog_clear)
    );

    // ------------------------------------------------------------
    // Wait for system clock cycles
    // ------------------------------------------------------------

    task wait_clocks;
        input integer n;
        integer i;
        begin
            for (i = 0; i < n; i = i + 1)
                @(posedge clk);
        end
    endtask

    // ------------------------------------------------------------
    // Send one SPI bit: Mode 0, MSB first
    // ------------------------------------------------------------

    task send_bit;
        input bit_value;
        begin
            spi_sck = 0;
            spi_mosi = bit_value;
            wait_clocks(6);

            spi_sck = 1;
            wait_clocks(6);

            spi_sck = 0;
            wait_clocks(6);
        end
    endtask

    // ------------------------------------------------------------
    // Send one byte, MSB first
    // ------------------------------------------------------------

    task send_byte;
        input [7:0] data;
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1)
                send_bit(data[i]);
        end
    endtask

    // ------------------------------------------------------------
    // Check instruction memory
    // ------------------------------------------------------------

    task check_instruction;
        input [7:0] addr;
        input [15:0] expected;
        begin
            read_addr = addr;
            #1;

            if (!instruction_valid) begin
                $display("FAIL: address %0d is invalid", addr);
                errors = errors + 1;
            end
            else if (instruction !== expected) begin
                $display(
                    "FAIL: address %0d expected %h got %h",
                    addr, expected, instruction
                );
                errors = errors + 1;
            end
            else begin
                $display(
                    "PASS: mem[%0d] = %h",
                    addr, instruction
                );
            end
        end
    endtask

    // ------------------------------------------------------------
    // Main test
    // ------------------------------------------------------------

    initial begin
        read_addr = 0;

        // System reset
        wait_clocks(5);
        reset = 0;

        // Wait for startup invalidation
        wait_clocks(5);

        if (!cpu_reset) begin
            $display("FAIL: CPU should remain in reset");
            errors = errors + 1;
        end

        // Start SPI transaction
        spi_cs_n = 0;
        wait_clocks(5);

        // Clear program
        send_byte(8'hC0);

        // Write instruction 0 = 16'h1234
        send_byte(8'hA5);
        send_byte(8'h12);
        send_byte(8'h34);

        // Write instruction 1 = 16'hABCD
        send_byte(8'hA5);
        send_byte(8'hAB);
        send_byte(8'hCD);

        // Allow pending memory writes to complete
        wait_clocks(5);

        // CPU must still be held in reset
        if (!cpu_reset) begin
            $display("FAIL: CPU released before FINISH");
            errors = errors + 1;
        end

        // Verify both instructions before FINISH
        check_instruction(8'd0, 16'h1234);
        check_instruction(8'd1, 16'hABCD);

        // Finish programming
        send_byte(8'hF0);
        wait_clocks(5);

        if (cpu_reset) begin
            $display("FAIL: CPU did not leave reset");
            errors = errors + 1;
        end
        else begin
            $display("PASS: CPU released after FINISH");
        end

        // Verify program survives CPU reset release
        check_instruction(8'd0, 16'h1234);
        check_instruction(8'd1, 16'hABCD);

        spi_cs_n = 1;
        wait_clocks(5);

        if (errors == 0)
            $display("\nALL SPI PROGRAMMER TESTS PASSED");
        else
            $display("\nSPI PROGRAMMER TEST FAILED: %0d errors", errors);

        $finish;
    end

endmodule
