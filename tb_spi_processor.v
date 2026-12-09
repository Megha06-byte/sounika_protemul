
`timescale 1ns/1ps

module tb_spi_processor;

    reg clk = 0;
    reg reset = 1;

    // SPI host signals
    reg spi_cs_n = 1;
    reg spi_sck = 0;
    reg spi_mosi = 0;
    wire spi_miso;

    // Programmer-to-processor signals
    wire prog_we;
    wire [7:0] prog_addr;
    wire [15:0] prog_data;
    wire prog_clear;
    wire cpu_reset;

    // Processor GPIO and status
    reg [7:0] pin_in = 0;
    reg [7:0] pin_open_drain = 0;

    reg [15:0] instr_temp;

    wire [7:0] pin_out;
    wire [7:0] pin_oe;
    wire [7:0] pin_drive;
    wire [7:0] pin_drive_enable;

    wire halted;
    wire faulted;
    wire timing_busy;
    wire timing_timeout;
    wire timing_error;

    integer cycles;
    integer errors = 0;

    always #5 clk = ~clk;

    // ============================================================
    // SPI PROGRAMMER
    // ============================================================

    spi_programmer programmer (
        .clk        (clk),
        .reset      (reset),

        .spi_cs_n   (spi_cs_n),
        .spi_sck    (spi_sck),
        .spi_mosi   (spi_mosi),
        .spi_miso   (spi_miso),

        .prog_we    (prog_we),
        .prog_addr  (prog_addr),
        .prog_data  (prog_data),
        .prog_clear (prog_clear),

        .cpu_reset  (cpu_reset)
    );

    // ============================================================
    // PROCESSOR
    // ============================================================

    processor dut (
        .clk                (clk),
        .reset              (cpu_reset),

        .prog_we            (prog_we),
        .prog_addr          (prog_addr),
        .prog_data          (prog_data),
        .prog_clear         (prog_clear),

        .pin_in             (pin_in),
        .pin_open_drain     (pin_open_drain),

        .pin_out            (pin_out),
        .pin_oe             (pin_oe),
        .pin_drive          (pin_drive),
        .pin_drive_enable   (pin_drive_enable),

        .halted             (halted),
        .faulted            (faulted),

        .timing_busy        (timing_busy),
        .timing_timeout     (timing_timeout),
        .timing_error       (timing_error)
    );

    // ============================================================
    // INSTRUCTION ENCODERS
    // Same encodings as tb_processor.v
    // ============================================================

    function [15:0] enc_ldi(
        input [2:0] rd,
        input [7:0] imm
    );
        enc_ldi = {5'b10001, rd, imm};
    endfunction

    function [15:0] enc_setoe(input [2:0] rs);
        enc_setoe = {5'b00010, rs, 8'b0};
    endfunction

    function [15:0] enc_pinout(
        input [2:0] rs,
        input [7:0] mask
    );
        enc_pinout = {5'b00000, rs, mask};
    endfunction

    localparam [15:0] HALT_INSTR = 16'b10011_00000000000;

    // ============================================================
    // CLOCK WAIT TASK
    // ============================================================

    task wait_clocks(input integer n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1)
                @(posedge clk);
        end
    endtask

    // ============================================================
    // SPI TRANSMISSION
    // Mode 0, MSB first
    // ============================================================

    task send_bit(input bit_value);
        begin
            // Data is stable before rising SCK edge.
            spi_sck = 0;
            spi_mosi = bit_value;
            wait_clocks(6);

            spi_sck = 1;
            wait_clocks(6);

            spi_sck = 0;
            wait_clocks(6);
        end
    endtask

    task send_byte(input [7:0] data);
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1)
                send_bit(data[i]);
        end
    endtask

    // ============================================================
    // MAIN TEST
    // ============================================================

    initial begin

        $display("------------------------------------------");
        $display(" SPI PROGRAMMER + PROCESSOR INTEGRATION");
        $display("------------------------------------------");

        // --------------------------------------------------------
        // 1. System reset
        // --------------------------------------------------------

        wait_clocks(5);
        reset = 0;

        // Allow startup prog_clear pulse to complete.
        wait_clocks(5);

        if (!cpu_reset)
            $fatal(1, "CPU should remain in reset before FINISH");

        $display("PASS: startup reset and program invalidation");

        // --------------------------------------------------------
        // 2. Begin SPI programming
        // --------------------------------------------------------

        spi_cs_n = 0;
        wait_clocks(5);

        // Explicitly clear previous program.
        send_byte(8'hC0);

        // Program:
        //
        // Address 0: LDI    R1, 1
        // Address 1: SET_OE R1
        // Address 2: PIN_OUT R1, 8'h01
        // Address 3: HALT
        //
        // Expected result: GPIO0 = HIGH, output enabled.

        // Instruction 0: LDI R1, 1
        instr_temp = enc_ldi(3'd1, 8'd1);
        send_byte(8'hA5);
        send_byte(instr_temp[15:8]);
        send_byte(instr_temp[7:0]);

        // Instruction 1: SET_OE R1
        instr_temp = enc_setoe(3'd1);
        send_byte(8'hA5);
        send_byte(instr_temp[15:8]);
        send_byte(instr_temp[7:0]);

        // Instruction 2: PIN_OUT R1, mask 0x01
        instr_temp = enc_pinout(3'd1, 8'h01);
        send_byte(8'hA5);
        send_byte(instr_temp[15:8]);
        send_byte(instr_temp[7:0]);

        // Instruction 3: HALT
        send_byte(8'hA5);
        send_byte(HALT_INSTR[15:8]);
        send_byte(HALT_INSTR[7:0]);

        // Allow final write to be consumed by instruction memory.
        wait_clocks(5);

        // --------------------------------------------------------
        // 3. Verify CPU is still held in reset
        // --------------------------------------------------------

        if (!cpu_reset)
            $fatal(1, "CPU released before FINISH");

        if (halted !== 1'b0)
            $fatal(1, "CPU should not have halted during programming");

        $display("PASS: CPU remains in reset during programming");

        // --------------------------------------------------------
        // 4. Finish programming
        // --------------------------------------------------------

        send_byte(8'hF0);
        wait_clocks(5);

        if (cpu_reset)
            $fatal(1, "CPU did not leave reset after FINISH");

        $display("PASS: FINISH releases CPU reset");

        // End SPI transaction.
        spi_cs_n = 1;
        wait_clocks(5);

        // --------------------------------------------------------
        // 5. Wait for processor execution
        // --------------------------------------------------------

        cycles = 0;

        while (!halted && !faulted && cycles < 100) begin
            @(posedge clk);
            #1;
            cycles = cycles + 1;
        end

        if (faulted)
            $fatal(1, "Processor raised an unexpected fault");

        if (!halted)
            $fatal(1, "Processor failed to execute HALT");

        $display("PASS: processor executed SPI-loaded program");

        // --------------------------------------------------------
        // 6. Verify GPIO result
        // --------------------------------------------------------

        if (pin_out[0] !== 1'b1)
            $fatal(1, "GPIO0 should be HIGH, got %b", pin_out[0]);

        if (pin_drive_enable[0] !== 1'b1)
            $fatal(1, "GPIO0 output driver is not enabled");

        if (pin_drive[0] !== 1'b1)
            $fatal(1, "GPIO0 drive value should be HIGH");

        $display("PASS: GPIO0 output value is HIGH");
        $display("PASS: GPIO0 output driver is enabled");

        // --------------------------------------------------------
        // 7. Verify no timing errors
        // --------------------------------------------------------

        if (timing_error || timing_timeout)
            $fatal(1, "Unexpected timing error or timeout");

        $display("PASS: no timing errors");
        $display("PASS: processor halted in %0d cycles", cycles);

        $display("------------------------------------------");
        $display("ALL SPI-TO-PROCESSOR TESTS PASSED");
        $display("------------------------------------------");

        $finish;
    end

    // ------------------------------------------------------------
    // Watchdog
    // ------------------------------------------------------------

    initial begin
        #200000;
        $fatal(1, "SPI processor testbench watchdog timeout");
    end

endmodule
