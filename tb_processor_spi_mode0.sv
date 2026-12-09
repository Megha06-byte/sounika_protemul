`timescale 1ns/1ps

// SPI Master Mode 0 (CPOL=0, CPHA=0), MSB first.
// GPIO mapping:
//   pin_out[0] = CS_n
//   pin_out[1] = SCLK
//   pin_out[2] = MOSI
//
// The test uses the processor's WAVE_WRITE/WAVE_COMMIT path.
// Initial PIN_OUT establishes CS low, SCLK low, and the first MOSI bit.
// Exactly 16 FIFO entries generate 8 rising/falling SCLK edges.
module tb_processor_spi_mode0;

    localparam [7:0] SPI_BYTE = 8'hA5;
    localparam integer HALF_PERIOD_CYCLES = 2;
    localparam integer SPI_EVENTS = 16;

    localparam [7:0] PIN_CS_N = 8'h01;
    localparam [7:0] PIN_SCLK = 8'h02;
    localparam [7:0] PIN_MOSI = 8'h04;
    localparam [7:0] SPI_MASK = 8'h07;

    reg clk = 1'b0;
    reg reset = 1'b1;
    reg prog_we = 1'b0;
    reg [7:0] prog_addr = 8'd0;
    reg [15:0] prog_data = 16'd0;
    reg prog_clear = 1'b0;
    reg [7:0] pin_in = 8'd0;
    reg [7:0] pin_open_drain = 8'd0;

    wire [7:0] pin_out;
    wire [7:0] pin_oe;
    wire [7:0] pin_drive;
    wire [7:0] pin_drive_enable;
    wire halted;
    wire faulted;
    wire timing_busy;
    wire timing_timeout;
    wire timing_error;

    integer cycle_count = 0;
    integer write_count = 0;
    integer event_count = 0;
    integer sampled_bit_count = 0;
    integer done_cycle = -1;
    integer event_cycle [0:SPI_EVENTS-1];
    reg [7:0] event_value [0:SPI_EVENTS-1];
    reg [7:0] expected_event_value [0:SPI_EVENTS-1];
    reg [7:0] sampled_byte = 8'h00;

    reg commit_seen = 1'b0;
    reg done_seen = 1'b0;
    reg event_before_commit = 1'b0;
    reg write_while_locked = 1'b0;
    reg previous_sclk = 1'b0;

    integer i;
    integer bit_index;
    integer cycles;
    reg [7:0] value_for_event;

    always #5 clk = ~clk;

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

    // ---------------------------- Encoders ----------------------------

    function [15:0] enc_ldi;
        input [2:0] rd;
        input [7:0] imm;
        begin enc_ldi = {5'b10001, rd, imm}; end
    endfunction

    function [15:0] enc_setoe;
        input [2:0] rs;
        begin enc_setoe = {5'b00010, rs, 8'b0}; end
    endfunction

    function [15:0] enc_pinout;
        input [2:0] rs;
        input [7:0] mask;
        begin enc_pinout = {5'b00000, rs, mask}; end
    endfunction

    // WAVE_WRITE: opcode | 000 | RS1(value) | RS2(duration) | 00.
    function [15:0] enc_wave_write;
        input [2:0] rs_value;
        input [2:0] rs_duration;
        begin
            enc_wave_write =
                {5'b10110, 3'b000, rs_value, rs_duration, 2'b00};
        end
    endfunction

    function [15:0] enc_wave_commit;
        begin enc_wave_commit = {5'b10111, 11'b0}; end
    endfunction

    function [15:0] enc_halt;
        begin enc_halt = {5'b10011, 11'b0}; end
    endfunction

    task load_word;
        input [7:0] address;
        input [15:0] instruction;
        begin
            @(negedge clk);
            prog_we = 1'b1;
            prog_addr = address;
            prog_data = instruction;
            @(posedge clk);
            #1;
        end
    endtask

    // -------------------------- SPI monitor ---------------------------

    // Count FIFO writes and record the actual player events.
    always @(posedge clk) begin
        cycle_count = cycle_count + 1;

        if (!reset && dut.u_execute.wave_wr_valid &&
                    dut.u_execute.wave_wr_ready) begin
            write_count = write_count + 1;
            if (dut.u_execute.wave_gpio_owned)
                write_while_locked = 1'b1;
        end

        if (!reset && dut.u_execute.wave_commit_accept)
            commit_seen = 1'b1;

        if (!reset && dut.u_execute.wave_gpio_write) begin
            if (!commit_seen)
                event_before_commit = 1'b1;

            if (event_count >= SPI_EVENTS)
                $fatal(1, "Unexpected extra SPI waveform event");

            event_cycle[event_count] = cycle_count;
            event_value[event_count] = dut.u_execute.wave_gpio_value;
            event_count = event_count + 1;
        end
    end

    // Observe SCLK after nonblocking GPIO updates have settled.
    // Mode 0 samples MOSI on each rising SCLK edge.
    always @(posedge clk) begin
        #1;
        if (!reset) begin
            if (pin_out[1] && !previous_sclk) begin
                if (pin_out[0] !== 1'b0)
                    $fatal(1, "CS_n deasserted during SPI rising edge");

                if (sampled_bit_count >= 8)
                    $fatal(1, "More than 8 SPI sampling edges detected");

                sampled_byte[7-sampled_bit_count] = pin_out[2];

                if (pin_out[2] !== SPI_BYTE[7-sampled_bit_count])
                    $fatal(1, "SPI MOSI bit %0d wrong: expected %b, got %b",
                           sampled_bit_count,
                           SPI_BYTE[7-sampled_bit_count], pin_out[2]);

                sampled_bit_count = sampled_bit_count + 1;
            end
            previous_sclk = pin_out[1];
        end else begin
            previous_sclk = 1'b0;
        end
    end

    always @(negedge clk) begin
        if (!reset && dut.u_execute.wave_done) begin
            done_seen = 1'b1;
            done_cycle = cycle_count;
        end
    end

    // ------------------------------ Test ------------------------------

    initial begin
        $dumpfile("tb_processor_spi_mode0.vcd");
        $dumpvars(0, tb_processor_spi_mode0);

        for (i = 0; i < SPI_EVENTS; i = i + 1) begin
            event_cycle[i] = -1;
            event_value[i] = 8'hxx;
            expected_event_value[i] = 8'hxx;
        end

        // Reset and clear instruction memory.
        repeat (2) @(negedge clk);
        reset = 1'b0;
        prog_clear = 1'b1;
        @(negedge clk);
        prog_clear = 1'b0;

        // Enable CS_n, SCLK and MOSI as outputs.
        load_word(8'd0, enc_ldi(3'd7, SPI_MASK));
        load_word(8'd1, enc_setoe(3'd7));

        // Establish SPI idle: CS_n=1, SCLK=0, MOSI=MSB of A5 (=1).
        load_word(8'd2, enc_ldi(3'd1, 8'h05));
        load_word(8'd3, enc_pinout(3'd1, SPI_MASK));

        // Set duration for every waveform entry.
        load_word(8'd4, enc_ldi(3'd2, HALF_PERIOD_CYCLES));

        // Assert CS_n low and prepare MOSI bit 7 before first rising edge.
        load_word(8'd5, enc_ldi(3'd1, 8'h04));
        load_word(8'd6, enc_pinout(3'd1, SPI_MASK));

        // The instruction-memory program must be laid out sequentially.
        // Reload the complete program in a second pass with a moving address.
        // First, overwrite the temporary address-0 write with the real program.
        // This avoids relying on a simulator-specific task argument side effect.
        begin : program_spi
            reg [7:0] pc;
            reg [7:0] bit_value;
            pc = 8'd7;

            for (bit_index = 7; bit_index >= 0; bit_index = bit_index - 1) begin
                bit_value = SPI_BYTE[bit_index] ? 8'h04 : 8'h00;

                // Rising edge: current bit is already stable from setup/falling edge.
                value_for_event = 8'h02 | bit_value;
                expected_event_value[(7-bit_index)*2] = value_for_event;
                load_word(pc, enc_ldi(3'd1, value_for_event)); pc = pc + 1'b1;
                load_word(pc, enc_wave_write(3'd1, 3'd2)); pc = pc + 1'b1;

                // Falling edge: SCLK=0; prepare next bit (or retain last bit).
                if (bit_index > 0)
                    value_for_event = SPI_BYTE[bit_index-1] ? 8'h04 : 8'h00;
                else
                    value_for_event = bit_value;

                expected_event_value[(7-bit_index)*2+1] = value_for_event;
                load_word(pc, enc_ldi(3'd1, value_for_event)); pc = pc + 1'b1;
                load_word(pc, enc_wave_write(3'd1, 3'd2)); pc = pc + 1'b1;
            end

            // Commit after 16 WAVE_WRITE instructions.
            load_word(pc, enc_wave_commit()); pc = pc + 1'b1;

            // Release chip select only after the committed waveform finishes.
            load_word(pc, enc_ldi(3'd1, 8'h05)); pc = pc + 1'b1;
            load_word(pc, enc_pinout(3'd1, SPI_MASK)); pc = pc + 1'b1;
            load_word(pc, enc_halt());
        end

        @(negedge clk);
        prog_we = 1'b0;

        cycles = 0;
        while (!halted && !faulted && cycles < 3000) begin
            @(posedge clk);
            #2;
            cycles = cycles + 1;
        end

        if (faulted)
            $fatal(1, "Processor faulted during SPI Mode 0 test");
        if (!halted)
            $fatal(1, "Processor did not halt; possible FIFO/commit deadlock");

        if (write_count != SPI_EVENTS)
            $fatal(1, "Expected %0d FIFO writes, observed %0d",
                   SPI_EVENTS, write_count);
        if (event_count != SPI_EVENTS)
            $fatal(1, "Expected %0d SPI playback events, observed %0d",
                   SPI_EVENTS, event_count);
        if (sampled_bit_count != 8)
            $fatal(1, "Expected 8 SPI sampling edges, observed %0d",
                   sampled_bit_count);
        if (sampled_byte !== SPI_BYTE)
            $fatal(1, "SPI received byte mismatch: expected %h, sampled %h",
                   SPI_BYTE, sampled_byte);
        if (!commit_seen || !done_seen)
            $fatal(1, "SPI commit/completion handshake did not complete");
        if (event_before_commit)
            $fatal(1, "SPI GPIO event occurred before WAVE_COMMIT");
        if (write_while_locked)
            $fatal(1, "FIFO write occurred while playback buffer was locked");

        // Check all 16 generated event values and exact half-period timing.
        for (i = 0; i < SPI_EVENTS; i = i + 1) begin
            if (event_value[i] !== expected_event_value[i])
                $fatal(1, "SPI event %0d wrong: expected %h, got %h",
                       i, expected_event_value[i], event_value[i]);

            if (event_value[i][0] !== 1'b0)
                $fatal(1, "CS_n must remain low throughout playback at event %0d", i);
        end

        for (i = 1; i < SPI_EVENTS; i = i + 1) begin
            if ((event_cycle[i] - event_cycle[i-1]) != HALF_PERIOD_CYCLES)
                $fatal(1, "SPI half-period error at event %0d: expected %0d clocks, got %0d",
                       i, HALF_PERIOD_CYCLES,
                       event_cycle[i] - event_cycle[i-1]);
        end

        if (pin_out[0] !== 1'b1)
            $fatal(1, "CS_n did not return HIGH after SPI transfer");
        if (pin_out[1] !== 1'b0)
            $fatal(1, "SCLK did not return to CPOL=0 idle LOW");
        if (pin_oe[2:0] !== 3'b111)
            $fatal(1, "SPI GPIO output enables incorrect: %b", pin_oe[2:0]);
        if (pin_drive_enable[2:0] !== 3'b111)
            $fatal(1, "SPI physical GPIO drive enables incorrect");
        if (timing_error || timing_timeout)
            $fatal(1, "Unexpected timing engine error/timeout");

        $display("PASS: SPI Mode 0 (CPOL=0, CPHA=0)");
        $display("PASS: CS_n asserted for all 8 transmitted bits");
        $display("PASS: 0x%02h transmitted MSB-first and sampled on rising edges",
                 SPI_BYTE);
        $display("PASS: exactly 8 SCLK rising edges and 8 falling edges");
        $display("PASS: SCLK half-period = %0d processor clocks",
                 HALF_PERIOD_CYCLES);
        $display("PASS: CS_n deasserted and SCLK returned LOW after transfer");
        $display("PASS: FIFO commit, playback completion and CPU resume");
        $display("ALL SPI MODE 0 TESTS PASSED in %0d processor cycles", cycles);

        #20;
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "Global SPI simulation timeout");
    end

endmodule
