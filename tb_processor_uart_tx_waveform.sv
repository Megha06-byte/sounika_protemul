`timescale 1ns/1ps

// End-to-end UART TX waveform test using the processor's WAVE_WRITE +
// WAVE_COMMIT instructions. UART format: 8-N-1, LSB first.
// Test byte: 8'hA5. BIT_CYCLES is deliberately short for simulation.
module tb_processor_uart_tx_waveform;

    localparam integer BIT_CYCLES = 8;
    localparam [7:0] TX_BYTE = 8'hA5;
    localparam integer FRAME_ENTRIES = 12;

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
    integer event_count = 0;
    integer write_count = 0;
    integer done_cycle = -1;
    integer event_cycle [0:FRAME_ENTRIES-1];
    reg [7:0] event_value [0:FRAME_ENTRIES-1];
    reg [7:0] event_mask [0:FRAME_ENTRIES-1];

    reg commit_seen = 1'b0;
    reg done_seen = 1'b0;
    reg playback_seen = 1'b0;
    reg event_before_commit = 1'b0;
    reg write_while_locked = 1'b0;
    reg [7:0] expected_uart_value [0:FRAME_ENTRIES-1];

    integer i;
    integer cycles;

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

    // -------------------------- ISA encoders --------------------------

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

    // ---------------------- UART frame construction ------------------
    // Entries:
    //   0: idle high
    //   1: start low
    //   2..9: data bits D0..D7, LSB first
    //   10: stop high
    //   11: trailing idle high
    task queue_uart_bit;
        input bit_value;
        begin
            load_word(prog_addr_next, enc_ldi(3'd1, bit_value ? 8'h01 : 8'h00));
            prog_addr_next = prog_addr_next + 1'b1;
            load_word(prog_addr_next, enc_wave_write(3'd1, 3'd2));
            prog_addr_next = prog_addr_next + 1'b1;
        end
    endtask

    reg [7:0] prog_addr_next;
    reg bit_value_temp;

    // -------------------------- Waveform monitor ----------------------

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

            if (event_count >= FRAME_ENTRIES)
                $fatal(1, "Unexpected extra UART waveform event");

            event_cycle[event_count] = cycle_count;
            event_value[event_count] = dut.u_execute.wave_gpio_value;
            event_mask[event_count] = dut.u_execute.wave_gpio_mask;
            event_count = event_count + 1;
            playback_seen = 1'b1;

            #1;
            if (pin_out[0] !== event_value[event_count-1][0])
                $fatal(1, "GPIO pin 0 did not follow UART waveform event %0d",
                       event_count-1);
        end
        else if (!reset && playback_seen) begin
            // Check that the serial output remains stable between bit edges.
            #1;
            if (pin_out[0] !== event_value[event_count-1][0])
                $fatal(1, "UART TX line glitch between waveform events at cycle %0d",
                       cycle_count);
        end
    end

    always @(negedge clk) begin
        if (!reset && dut.u_execute.wave_done) begin
            done_seen = 1'b1;
            done_cycle = cycle_count;
        end
    end

    // ------------------------------- Test -----------------------------

    initial begin
        $dumpfile("tb_processor_uart_tx_waveform.vcd");
        $dumpvars(0, tb_processor_uart_tx_waveform);

        expected_uart_value[0]  = 8'h01; // idle
        expected_uart_value[1]  = 8'h00; // start
        expected_uart_value[2]  = 8'h01; // D0 = 1
        expected_uart_value[3]  = 8'h00; // D1 = 0
        expected_uart_value[4]  = 8'h01; // D2 = 1
        expected_uart_value[5]  = 8'h00; // D3 = 0
        expected_uart_value[6]  = 8'h00; // D4 = 0
        expected_uart_value[7]  = 8'h01; // D5 = 1
        expected_uart_value[8]  = 8'h00; // D6 = 0
        expected_uart_value[9]  = 8'h01; // D7 = 1
        expected_uart_value[10] = 8'h01; // stop
        expected_uart_value[11] = 8'h01; // trailing idle

        for (i = 0; i < FRAME_ENTRIES; i = i + 1) begin
            event_cycle[i] = -1;
            event_value[i] = 8'hxx;
            event_mask[i] = 8'hxx;
        end

        repeat (2) @(negedge clk);
        reset = 1'b0;
        prog_clear = 1'b1;
        @(negedge clk);
        prog_clear = 1'b0;

        // Configure GPIO0 as output and establish UART idle-high.
        load_word(8'd0, enc_ldi(3'd7, 8'h01));
        load_word(8'd1, enc_setoe(3'd7));
        load_word(8'd2, enc_ldi(3'd1, 8'h01));
        load_word(8'd3, enc_pinout(3'd1, 8'h01));

        // Duration register R2 = BIT_CYCLES (8 clocks).
        load_word(8'd4, enc_ldi(3'd2, BIT_CYCLES[7:0]));

        // Queue idle, start, 8 data bits LSB-first, stop, trailing idle.
        prog_addr_next = 8'd5;

        // Initial idle bit.
        queue_uart_bit(1'b1);

        // Start bit.
        queue_uart_bit(1'b0);

        // Data bits D0 through D7, LSB first.
        for (i = 0; i < 8; i = i + 1) begin
            bit_value_temp = TX_BYTE[i];
            queue_uart_bit(bit_value_temp);
        end

        // Stop bit and trailing idle.
        queue_uart_bit(1'b1);
        queue_uart_bit(1'b1);

        // Commit and let the waveform player transmit autonomously.
        load_word(prog_addr_next, enc_wave_commit());
        prog_addr_next = prog_addr_next + 1'b1;

        // After commit completes, execute one ordinary instruction and halt.
        load_word(prog_addr_next, enc_ldi(3'd1, 8'h01));
        prog_addr_next = prog_addr_next + 1'b1;
        load_word(prog_addr_next, enc_pinout(3'd1, 8'h01));
        prog_addr_next = prog_addr_next + 1'b1;
        load_word(prog_addr_next, enc_halt());

        @(negedge clk);
        prog_we = 1'b0;

        cycles = 0;
        while (!halted && !faulted && cycles < 2000) begin
            @(posedge clk);
            #2;
            cycles = cycles + 1;
        end

        if (faulted)
            $fatal(1, "Processor faulted during UART TX waveform test");
        if (!halted)
            $fatal(1, "Processor did not halt; possible commit/playback deadlock");

        if (write_count != FRAME_ENTRIES)
            $fatal(1, "Expected %0d FIFO writes, observed %0d",
                   FRAME_ENTRIES, write_count);
        if (event_count != FRAME_ENTRIES)
            $fatal(1, "Expected %0d UART waveform events, observed %0d",
                   FRAME_ENTRIES, event_count);
        if (!commit_seen)
            $fatal(1, "UART waveform was never committed");
        if (!done_seen)
            $fatal(1, "UART waveform completion pulse was not observed");
        if (event_before_commit)
            $fatal(1, "UART output changed before explicit commit");
        if (write_while_locked)
            $fatal(1, "FIFO write occurred while playback buffer was locked");

        // Check the complete UART 8-N-1 frame, including idle periods.
        for (i = 0; i < FRAME_ENTRIES; i = i + 1) begin
            if (event_value[i] !== expected_uart_value[i])
                $fatal(1, "UART bit %0d wrong: expected %h, got %h",
                       i, expected_uart_value[i], event_value[i]);
            if (event_mask[i] !== 8'hFF)
                $fatal(1, "Unexpected GPIO mask at UART event %0d: %h",
                       i, event_mask[i]);
        end

        // Every entry, including start/data/stop, must last exactly 8 clocks.
        for (i = 1; i < FRAME_ENTRIES; i = i + 1) begin
            if ((event_cycle[i] - event_cycle[i-1]) != BIT_CYCLES)
                $fatal(1, "UART bit period error at event %0d: expected %0d clocks, got %0d",
                       i, BIT_CYCLES, event_cycle[i] - event_cycle[i-1]);
        end

        if ((done_cycle - event_cycle[FRAME_ENTRIES-1]) != BIT_CYCLES)
            $fatal(1, "Trailing idle duration error: expected %0d clocks, got %0d",
                   BIT_CYCLES,
                   done_cycle - event_cycle[FRAME_ENTRIES-1]);

        if (pin_oe[0] !== 1'b1)
            $fatal(1, "GPIO0 output-enable was not set");
        if (pin_out[0] !== 1'b1)
            $fatal(1, "UART TX line did not finish in idle-high state");
        if (pin_drive[0] !== 1'b1 || pin_drive_enable[0] !== 1'b1)
            $fatal(1, "GPIO0 physical drive state is incorrect");
        if (timing_error || timing_timeout)
            $fatal(1, "Unexpected timing engine error/timeout");

        $display("PASS: UART idle-high before transmission");
        $display("PASS: start bit low for %0d clocks", BIT_CYCLES);
        $display("PASS: byte 0x%02h transmitted LSB-first", TX_BYTE);
        $display("PASS: stop bit high and trailing idle high");
        $display("PASS: all UART bit periods exactly %0d clocks", BIT_CYCLES);
        $display("PASS: no GPIO glitches between waveform events");
        $display("PASS: explicit commit, FIFO lock, completion and CPU resume");
        $display("ALL UART TX WAVEFORM TESTS PASSED in %0d processor cycles", cycles);

        #20;
        $finish;
    end

    initial begin
        #500000;
        $fatal(1, "Global UART TX simulation timeout");
    end

endmodule
