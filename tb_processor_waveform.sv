`timescale 1ns/1ps

module tb_processor_waveform;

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
    integer done_cycle = -1;
    integer saw_lock = 0;
    integer cycles;
    integer i;

    integer event_cycle [0:7];
    reg [7:0] event_value [0:7];
    reg [7:0] event_mask [0:7];

    reg done_seen = 1'b0;
    reg commit_seen = 1'b0;
    reg write_during_lock = 1'b0;
    reg event_before_commit = 1'b0;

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

    // ------------------------- Encoders -------------------------

    function [15:0] enc_ldi;
        input [2:0] rd;
        input [7:0] imm;
        begin
            enc_ldi = {5'b10001, rd, imm};
        end
    endfunction

    function [15:0] enc_setoe;
        input [2:0] rs;
        begin
            enc_setoe = {5'b00010, rs, 8'b0};
        end
    endfunction

    // Decoder format: opcode | 000 | RS1 | RS2 | 00.
    function [15:0] enc_wave_write;
        input [2:0] rs_value;
        input [2:0] rs_duration;
        begin
            enc_wave_write =
                {5'b10110, 3'b000, rs_value, rs_duration, 2'b00};
        end
    endfunction

    function [15:0] enc_wave_commit;
        begin
            enc_wave_commit = {5'b10111, 11'b0};
        end
    endfunction

    function [15:0] enc_pinout;
        input [2:0] rs;
        input [7:0] mask;
        begin
            enc_pinout = {5'b00000, rs, mask};
        end
    endfunction

    function [15:0] enc_halt;
        begin
            enc_halt = {5'b10011, 11'b0};
        end
    endfunction

    // ---------------------- Program loading ---------------------

    task load_word;
        input [7:0] address;
        input [15:0] instruction;
        begin
            @(negedge clk);
            prog_we   = 1'b1;
            prog_addr = address;
            prog_data = instruction;
            @(posedge clk);
            #1;
        end
    endtask

    task start_programming;
        begin
            @(negedge clk);
            reset = 1'b1;
            prog_we = 1'b0;
            prog_clear = 1'b0;
            repeat (2) @(negedge clk);
            reset = 1'b0;
            prog_clear = 1'b1;
            @(negedge clk);
            prog_clear = 1'b0;
        end
    endtask

    // ----------------------- Waveform monitor -------------------

    // Capture each accepted player GPIO event at the active clock edge.
    // Event spacing is measured in full clock periods.
    always @(posedge clk) begin
        cycle_count = cycle_count + 1;

        if (!reset && dut.u_execute.wave_wr_valid &&
                    dut.u_execute.wave_wr_ready) begin
            write_count = write_count + 1;
            if (dut.u_execute.wave_gpio_owned)
                write_during_lock = 1'b1;
        end

        if (!reset && dut.u_execute.wave_commit_accept)
            commit_seen = 1'b1;

        if (!reset && dut.u_execute.wave_gpio_write) begin
            if (!commit_seen)
                event_before_commit = 1'b1;

            if (event_count >= 8)
                $fatal(1, "Too many waveform GPIO events");

            event_cycle[event_count] = cycle_count;
            event_value[event_count] = dut.u_execute.wave_gpio_value;
            event_mask[event_count]  = dut.u_execute.wave_gpio_mask;
            event_count = event_count + 1;

            // Let the pin-controller nonblocking assignment settle, then
            // verify that the physical GPIO output latch took the event.
            #1;
            if ((pin_out & event_mask[event_count-1]) !==
                (event_value[event_count-1] &
                 event_mask[event_count-1]))
                $fatal(1, "GPIO latch did not apply captured waveform event");
        end
    end

    // done is a registered one-cycle pulse. Sample it on the falling edge
    // so done_cycle refers to the edge on which playback completed.
    always @(negedge clk) begin
        if (!reset) begin
            if (dut.u_execute.wave_gpio_owned)
                saw_lock = 1;

            if (dut.u_execute.wave_done) begin
                done_seen = 1'b1;
                done_cycle = cycle_count;
            end
        end
    end

    // ---------------------------- Test ---------------------------

    initial begin
        $dumpfile("tb_processor_waveform.vcd");
        $dumpvars(0, tb_processor_waveform);

        for (i = 0; i < 8; i = i + 1) begin
            event_cycle[i] = -1;
            event_value[i] = 8'hxx;
            event_mask[i]  = 8'hxx;
        end

        // Reset and clear program memory.
        repeat (2) @(negedge clk);
        reset = 1'b0;
        prog_clear = 1'b1;
        @(negedge clk);
        prog_clear = 1'b0;

        // Program:
        //   R7 = 0xFF; enable all GPIO outputs.
        //   Queue three waveform entries:
        //       value 0x01 for 3 clocks
        //       value 0x00 for 2 clocks
        //       value 0x01 for 0 clocks (normalized to 1 clock)
        //   Commit and wait for autonomous playback to finish.
        //   Execute a normal PIN_OUT afterwards to prove the CPU resumes.
        load_word(8'd0,  enc_ldi(3'd7, 8'hFF));
        load_word(8'd1,  enc_setoe(3'd7));

        load_word(8'd2,  enc_ldi(3'd1, 8'h01));
        load_word(8'd3,  enc_ldi(3'd2, 8'd3));
        load_word(8'd4,  enc_wave_write(3'd1, 3'd2));

        load_word(8'd5,  enc_ldi(3'd1, 8'h00));
        load_word(8'd6,  enc_ldi(3'd2, 8'd2));
        load_word(8'd7,  enc_wave_write(3'd1, 3'd2));

        load_word(8'd8,  enc_ldi(3'd1, 8'h01));
        load_word(8'd9,  enc_ldi(3'd2, 8'd0));
        load_word(8'd10, enc_wave_write(3'd1, 3'd2));

        load_word(8'd11, enc_wave_commit());
        load_word(8'd12, enc_ldi(3'd1, 8'hA5));
        load_word(8'd13, enc_pinout(3'd1, 8'hFF));
        load_word(8'd14, enc_halt());

        @(negedge clk);
        prog_we = 1'b0;

        cycles = 0;
        while (!halted && !faulted && cycles < 1000) begin
            @(posedge clk);
            #2;
            cycles = cycles + 1;
        end

        if (faulted)
            $fatal(1, "Processor raised fault during waveform test");

        if (!halted)
            $fatal(1, "Processor did not halt before timeout");

        if (write_count != 3)
            $fatal(1, "Expected 3 FIFO writes, observed %0d", write_count);

        if (event_count != 3)
            $fatal(1, "Expected 3 playback events, observed %0d", event_count);

        if (!commit_seen)
            $fatal(1, "WAVE_COMMIT was never accepted");

        if (!done_seen)
            $fatal(1, "Waveform player completion pulse was not observed");

        if (!saw_lock)
            $fatal(1, "Waveform buffer ownership/lock was never asserted");

        if (write_during_lock)
            $fatal(1, "Producer wrote into FIFO while committed buffer was locked");

        if (event_before_commit)
            $fatal(1, "GPIO waveform event occurred before WAVE_COMMIT");

        // Verify the ordered waveform contents.
        if (event_value[0] !== 8'h01 ||
            event_value[1] !== 8'h00 ||
            event_value[2] !== 8'h01)
            $fatal(1, "Waveform values/order incorrect: %h %h %h",
                   event_value[0], event_value[1], event_value[2]);

        if (event_mask[0] !== 8'hFF ||
            event_mask[1] !== 8'hFF ||
            event_mask[2] !== 8'hFF)
            $fatal(1, "Unexpected waveform GPIO mask");

        // Duration semantics: entry N remains active for N clock periods.
        if ((event_cycle[1] - event_cycle[0]) != 3)
            $fatal(1, "Entry 0 duration wrong: observed %0d clocks",
                   event_cycle[1] - event_cycle[0]);

        if ((event_cycle[2] - event_cycle[1]) != 2)
            $fatal(1, "Entry 1 duration wrong: observed %0d clocks",
                   event_cycle[2] - event_cycle[1]);

        // Zero duration is normalized to one clock period.
        if ((done_cycle - event_cycle[2]) != 1)
            $fatal(1, "Zero-duration entry was not normalized to 1 clock: observed %0d",
                   done_cycle - event_cycle[2]);

        // Ensure normal processor execution resumes after WAVE_COMMIT.
        if (pin_out !== 8'hA5)
            $fatal(1, "CPU did not resume after playback; expected pin_out=A5, got %h",
                   pin_out);

        if (pin_oe !== 8'hFF)
            $fatal(1, "GPIO output-enable mismatch: expected FF, got %h", pin_oe);

        if (pin_drive_enable !== 8'hFF || pin_drive !== 8'hA5)
            $fatal(1, "Physical push-pull output mismatch");

        if (timing_error || timing_timeout)
            $fatal(1, "Unexpected timing error/timeout");

        $display("PASS: WAVE_WRITE enqueue count and ordering");
        $display("PASS: no playback before explicit WAVE_COMMIT");
        $display("PASS: FIFO ownership lock during playback");
        $display("PASS: waveform values and masks");
        $display("PASS: exact durations 3, 2, and zero->1 clock");
        $display("PASS: WAVE_COMMIT completion and CPU resumes to PIN_OUT/HALT");
        $display("ALL WAVEFORM PROCESSOR TESTS PASSED in %0d cycles", cycles);

        #20;
        $finish;
    end

    // Independent deadlock watchdog.
    initial begin
        #200000;
        $fatal(1, "Global simulation timeout");
    end

endmodule
