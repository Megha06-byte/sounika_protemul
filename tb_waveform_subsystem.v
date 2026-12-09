`timescale 1ns/1ps

module tb_waveform_subsystem;

    localparam FIFO_DEPTH = 2;
    localparam FIFO_PTR_WIDTH = 1;
    localparam FIFO_COUNT_WIDTH = 2;

    reg clk;
    reg reset;

    reg wave_wr_valid;
    wire wave_wr_ready;
    reg [31:0] wave_wr_data;

    reg wave_commit;
    wire wave_commit_ready;

    wire wave_busy;
    wire wave_done;
    wire [FIFO_COUNT_WIDTH-1:0] wave_level;

    wire wave_gpio_write;
    wire [7:0] wave_gpio_mask;
    wire [7:0] wave_gpio_value;
    wire wave_gpio_owned;

    integer gpio_event_count;
    reg [7:0] gpio_values [0:7];
    reg [7:0] gpio_masks  [0:7];

    integer cycle_count;
    integer errors;
    integer timeout_count;

    waveform_subsystem #(
        .FIFO_DEPTH(FIFO_DEPTH),
        .FIFO_PTR_WIDTH(FIFO_PTR_WIDTH),
        .FIFO_COUNT_WIDTH(FIFO_COUNT_WIDTH)
    ) dut (
        .clk(clk),
        .reset(reset),

        .wave_wr_valid(wave_wr_valid),
        .wave_wr_ready(wave_wr_ready),
        .wave_wr_data(wave_wr_data),

        .wave_commit(wave_commit),
        .wave_commit_ready(wave_commit_ready),

        .wave_busy(wave_busy),
        .wave_done(wave_done),
        .wave_level(wave_level),

        .wave_gpio_write(wave_gpio_write),
        .wave_gpio_mask(wave_gpio_mask),
        .wave_gpio_value(wave_gpio_value),
        .wave_gpio_owned(wave_gpio_owned)
    );

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    always @(posedge clk) begin
        cycle_count <= cycle_count + 1;

        if (!reset && wave_gpio_write) begin
            if (gpio_event_count < 8) begin
                gpio_values[gpio_event_count] = wave_gpio_value;
                gpio_masks[gpio_event_count]  = wave_gpio_mask;
            end
            $display("[%0t] GPIO event %0d: mask=%02h value=%02h",
                     $time, gpio_event_count, wave_gpio_mask,
                     wave_gpio_value);
            gpio_event_count = gpio_event_count + 1;
        end

        if (!reset && wave_done)
            $display("[%0t] waveform player done pulse", $time);
    end

    task write_entry;
        input [15:0] duration;
        input [7:0] value;
        input [7:0] mask;
        reg accepted;
        begin
            @(negedge clk);
            wave_wr_data  = {duration, value, mask};
            wave_wr_valid = 1'b1;

            accepted = 1'b0;
            while (!accepted) begin
                @(posedge clk);
                if (wave_wr_ready)
                    accepted = 1'b1;
                else
                    $display("[%0t] waiting for waveform FIFO space",
                             $time);
            end

            @(negedge clk);
            wave_wr_valid = 1'b0;
        end
    endtask

    task commit_buffer;
        reg accepted;
        begin
            @(negedge clk);
            wave_commit = 1'b1;
            accepted = 1'b0;

            while (!accepted) begin
                @(posedge clk);
                if (wave_commit_ready)
                    accepted = 1'b1;
                else
                    $display("[%0t] waiting for non-empty generation buffer",
                             $time);
            end

            @(negedge clk);
            wave_commit = 1'b0;
        end
    endtask

    task check;
        input condition;
        input [8*120-1:0] message;
        begin
            if (condition) begin
                $display("PASS: %0s", message);
            end else begin
                $display("FAIL: %0s", message);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        reset = 1'b1;
        wave_wr_valid = 1'b0;
        wave_wr_data = 32'd0;
        wave_commit = 1'b0;

        gpio_event_count = 0;
        cycle_count = 0;
        errors = 0;
        timeout_count = 0;

        repeat (4) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;

        check(dut.buffer_states == 4'b0000,
              "both buffers start FREE after reset");
        check(!wave_commit_ready,
              "empty buffer cannot be committed");

        $display("\n==============================================");
        $display(" TEST 1: Fill and commit waveform buffer A");
        $display("==============================================");

        // A long duration keeps buffer A in PLAYING while B is generated.
        write_entry(16'd30, 8'hA1, 8'hFF);
        check(wave_commit_ready, "A is non-empty and ready to commit");

        commit_buffer();

        // Wait until the first A GPIO update has occurred and playback is active.
        timeout_count = 0;
        while ((!wave_busy || !wave_gpio_owned) && timeout_count < 100) begin
            @(posedge clk);
            timeout_count = timeout_count + 1;
        end

        check(timeout_count < 100, "A playback starts");
        check(wave_gpio_owned, "player owns GPIO during A playback");
        check(dut.buffer_states[1:0] == 2'b11,
              "buffer 0 is in PLAYING state");

        $display("\n==============================================");
        $display(" TEST 2: Generate B while A is transmitting");
        $display("==============================================");

        // These writes must go to buffer 1 while buffer 0 is PLAYING.
        write_entry(16'd2, 8'hB2, 8'h0F);
        check(wave_busy && wave_gpio_owned,
              "A is still playing while B's first entry is written");
        check(dut.buffer_states[3:2] == 2'b01,
              "buffer 1 is FILLING while buffer 0 is PLAYING");

        write_entry(16'd2, 8'hB3, 8'hF0);
        check(wave_busy && wave_gpio_owned,
              "A remains in playback during B's second write");

        // FIFO_DEPTH=2: B's FIFO should now be full.
        @(negedge clk);
        #1;
        check(!wave_wr_ready, "B FIFO applies backpressure when full");

        check(dut.buffer_states[1:0] == 2'b11 &&
              dut.buffer_states[3:2] == 2'b01,
              "A is PLAYING concurrently with B FILLING");

        commit_buffer();
        check(dut.buffer_states[3:2] == 2'b10,
              "B transitions to READY before A finishes");

        $display("\n==============================================");
        $display(" TEST 3: Check ordered playback of A then B");
        $display("==============================================");

        // Wait for all three entries to be applied, with a generous timeout.
        timeout_count = 0;
        while ((gpio_event_count < 3) && timeout_count < 300) begin
            @(posedge clk);
            timeout_count = timeout_count + 1;
        end

        check(gpio_event_count == 3,
              "all three waveform entries were played");

        if (gpio_event_count >= 1) begin
            check(gpio_values[0] == 8'hA1 && gpio_masks[0] == 8'hFF,
                  "A's GPIO value/mask are correct");
        end else begin
            check(1'b0, "A GPIO event exists");
        end

        if (gpio_event_count >= 2) begin
            check(gpio_values[1] == 8'hB2 && gpio_masks[1] == 8'h0F,
                  "B entry 1 follows A and has correct data");
        end else begin
            check(1'b0, "B entry 1 GPIO event exists");
        end

        if (gpio_event_count >= 3) begin
            check(gpio_values[2] == 8'hB3 && gpio_masks[2] == 8'hF0,
                  "B entry 2 follows B entry 1 and has correct data");
        end else begin
            check(1'b0, "B entry 2 GPIO event exists");
        end

        // Wait for B's final completion and both buffers to return to FREE.
        timeout_count = 0;
        while ((dut.buffer_states != 4'b0000) && timeout_count < 100) begin
            @(posedge clk);
            timeout_count = timeout_count + 1;
        end

        check(dut.buffer_states == 4'b0000,
              "both buffers return to FREE after playback");
        check(!wave_gpio_owned, "GPIO ownership is released after playback");

        $display("\n==============================================");
        if (errors == 0)
            $display(" ALL TESTS PASSED");
        else
            $display(" TESTS FAILED: %0d error(s)", errors);
        $display(" GPIO events observed: %0d", gpio_event_count);
        $display("==============================================\n");

        $finish;
    end

    initial begin
        #100000;
        $display("FATAL: global testbench timeout");
        $finish;
    end

endmodule
