`timescale 1ns/1ps

module tb_waveform;

    reg clk;
    reg rst_n;

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    integer errors;
    integer cycle_count;
    integer event_count;
    integer i;

    // ------------------------------------------------------------
    // Standalone FIFO test instance
    // ------------------------------------------------------------
    reg         f_wr_valid;
    wire        f_wr_ready;
    reg  [31:0] f_wr_data;
    wire        f_rd_valid;
    reg         f_rd_ready;
    wire [31:0] f_rd_data;
    wire [2:0]  f_level;

    waveform_fifo #(
        .DATA_WIDTH(32), .DEPTH(4), .PTR_WIDTH(2), .COUNT_WIDTH(3)
    ) u_fifo_test (
        .clk(clk), .rst_n(rst_n),
        .wr_valid(f_wr_valid), .wr_ready(f_wr_ready),
        .wr_data(f_wr_data), .wr_lock(1'b0),
        .rd_valid(f_rd_valid), .rd_ready(f_rd_ready),
        .rd_data(f_rd_data), .level(f_level)
    );

    // ------------------------------------------------------------
    // Integrated FIFO + committed waveform player
    // ------------------------------------------------------------
    reg         p_wr_valid;
    wire        p_wr_ready;
    reg  [31:0] p_wr_data;
    wire        p_rd_valid;
    wire        p_rd_ready;
    wire [31:0] p_rd_data;
    wire [3:0]  p_level;

    reg         wave_commit;
    wire        commit_ready;
    wire        buffer_locked;

    wire        gpio_write;
    wire [7:0]  gpio_mask;
    wire [7:0]  gpio_value;
    wire        player_busy;
    wire        player_done;

    waveform_fifo #(
        .DATA_WIDTH(32), .DEPTH(8), .PTR_WIDTH(3), .COUNT_WIDTH(4)
    ) u_play_fifo (
        .clk(clk), .rst_n(rst_n),
        .wr_valid(p_wr_valid), .wr_ready(p_wr_ready),
        .wr_data(p_wr_data), .wr_lock(buffer_locked),
        .rd_valid(p_rd_valid), .rd_ready(p_rd_ready),
        .rd_data(p_rd_data), .level(p_level)
    );

    waveform_player u_player (
        .clk(clk), .rst_n(rst_n),
        .wave_commit(wave_commit),
        .commit_ready(commit_ready),
        .buffer_locked(buffer_locked),
        .fifo_valid(p_rd_valid),
        .fifo_ready(p_rd_ready),
        .fifo_data(p_rd_data),
        .gpio_write(gpio_write),
        .gpio_mask(gpio_mask),
        .gpio_value(gpio_value),
        .busy(player_busy),
        .done(player_done)
    );

    integer event_cycle [0:15];
    reg [7:0] event_mask [0:15];
    reg [7:0] event_value[0:15];

    always @(posedge clk) begin
        if (!rst_n) begin
            cycle_count <= 0;
        end else begin
            cycle_count <= cycle_count + 1;
            if (gpio_write) begin
                event_cycle[event_count] = cycle_count + 1;
                event_mask[event_count]  = gpio_mask;
                event_value[event_count] = gpio_value;
                event_count = event_count + 1;
            end
        end
    end

    // ------------------------------------------------------------
    // Driver tasks
    // ------------------------------------------------------------
    task fifo_push;
        input [31:0] data;
        begin
            @(negedge clk);
            f_wr_data = data;
            f_wr_valid = 1'b1;
            while (!f_wr_ready) @(negedge clk);
            @(posedge clk);
            @(negedge clk);
            f_wr_valid = 1'b0;
        end
    endtask

    task fifo_pop_check;
        input [31:0] expected;
        begin
            @(negedge clk);
            f_rd_ready = 1'b1;
            if (!f_rd_valid || f_rd_data !== expected) begin
                $display("ERROR: FIFO expected %h, valid=%b data=%h",
                         expected, f_rd_valid, f_rd_data);
                errors = errors + 1;
            end
            @(posedge clk);
            @(negedge clk);
            f_rd_ready = 1'b0;
        end
    endtask

    task playback_push;
        input [31:0] data;
        begin
            @(negedge clk);
            p_wr_data = data;
            p_wr_valid = 1'b1;
            while (!p_wr_ready) @(negedge clk);
            @(posedge clk);
            @(negedge clk);
            p_wr_valid = 1'b0;
        end
    endtask

    task commit_waveform;
        begin
            @(negedge clk);
            if (!commit_ready) begin
                $display("ERROR: commit_ready was not asserted");
                errors = errors + 1;
            end
            wave_commit = 1'b1;
            @(posedge clk);
            @(negedge clk);
            wave_commit = 1'b0;
        end
    endtask

    task check_event;
        input integer index;
        input [7:0] expected_mask;
        input [7:0] expected_value;
        begin
            if (event_mask[index] !== expected_mask ||
                event_value[index] !== expected_value) begin
                $display("ERROR: Event %0d expected mask=%h value=%h, got mask=%h value=%h",
                         index, expected_mask, expected_value,
                         event_mask[index], event_value[index]);
                errors = errors + 1;
            end
        end
    endtask

    // ------------------------------------------------------------
    // Main tests
    // ------------------------------------------------------------
    initial begin
        errors = 0;
        cycle_count = 0;
        event_count = 0;

        f_wr_valid = 0;
        f_wr_data = 0;
        f_rd_ready = 0;

        p_wr_valid = 0;
        p_wr_data = 0;
        wave_commit = 0;

        rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;

        // TEST 1: FIFO full/empty, ordering and pointer wrap.
        $display("\\n[TEST 1] FIFO full/empty, ordering and pointer wrap");
        fifo_push(32'h000A_1101);
        fifo_push(32'h000B_2202);
        fifo_push(32'h000C_3303);
        fifo_push(32'h000D_4404);

        @(negedge clk);
        if (f_level !== 3'd4 || f_wr_ready !== 1'b0 || f_rd_valid !== 1'b1) begin
            $display("ERROR: FIFO full status incorrect");
            errors = errors + 1;
        end

        fifo_pop_check(32'h000A_1101);
        fifo_pop_check(32'h000B_2202);
        fifo_push(32'h000E_5505);
        fifo_push(32'h000F_6606);
        fifo_pop_check(32'h000C_3303);
        fifo_pop_check(32'h000D_4404);
        fifo_pop_check(32'h000E_5505);
        fifo_pop_check(32'h000F_6606);

        @(negedge clk);
        if (f_level !== 0 || f_rd_valid !== 0 || f_wr_ready !== 1) begin
            $display("ERROR: FIFO empty status incorrect");
            errors = errors + 1;
        end

        // TEST 2: No playback before commit; locked buffer during playback.
        $display("\\n[TEST 2] Commit gating, playback order, duration and buffer lock");
        playback_push({16'd3, 8'hA5, 8'h0F});
        playback_push({16'd2, 8'h3C, 8'hF0});
        playback_push({16'd1, 8'h5A, 8'hFF});

        repeat (3) @(negedge clk);
        if (event_count != 0 || player_busy || buffer_locked) begin
            $display("ERROR: Player started before wave_commit");
            errors = errors + 1;
        end

        commit_waveform();

        if (!buffer_locked || p_wr_ready) begin
            $display("ERROR: Buffer was not locked after commit");
            errors = errors + 1;
        end

        // Attempt a producer write while playback owns the committed buffer.
        @(negedge clk);
        p_wr_data = {16'd1, 8'hEE, 8'hFF};
        p_wr_valid = 1'b1;
        #1;
        if (p_wr_ready !== 1'b0) begin
            $display("ERROR: FIFO accepted a write while buffer was locked");
            errors = errors + 1;
        end
        @(negedge clk);
        p_wr_valid = 1'b0;

        wait (player_done === 1'b1);
        @(negedge clk);

        if (event_count != 3) begin
            $display("ERROR: Expected 3 playback entries, observed %0d", event_count);
            errors = errors + 1;
        end else begin
            check_event(0, 8'h0F, 8'hA5);
            check_event(1, 8'hF0, 8'h3C);
            check_event(2, 8'hFF, 8'h5A);

            if ((event_cycle[1] - event_cycle[0]) != 3) begin
                $display("ERROR: First duration expected 3, got %0d",
                         event_cycle[1] - event_cycle[0]);
                errors = errors + 1;
            end
            if ((event_cycle[2] - event_cycle[1]) != 2) begin
                $display("ERROR: Second duration expected 2, got %0d",
                         event_cycle[2] - event_cycle[1]);
                errors = errors + 1;
            end
        end

        if (buffer_locked || p_wr_ready !== 1'b1 || player_busy) begin
            $display("ERROR: Buffer did not unlock after playback completion");
            errors = errors + 1;
        end

        // TEST 3: Zero duration is interpreted as one clock period.
        $display("\\n[TEST 3] Zero-duration handling");
        playback_push({16'd0, 8'h11, 8'h01});
        if (event_count != 3) begin
            $display("ERROR: Playback occurred before commit in zero-duration test");
            errors = errors + 1;
        end
        commit_waveform();
        wait (player_done === 1'b1);
        @(negedge clk);

        if (event_count != 4) begin
            $display("ERROR: Expected 4 total events, got %0d", event_count);
            errors = errors + 1;
        end else if ((cycle_count - event_cycle[3]) != 1) begin
            $display("ERROR: Zero duration should complete after 1 cycle; got %0d",
                     cycle_count - event_cycle[3]);
            errors = errors + 1;
        end

        // TEST 4: A committed sequence is immutable until done.
        $display("\\n[TEST 4] Committed buffer ownership");
        playback_push({16'd4, 8'h77, 8'h0F});
        commit_waveform();

        if (!buffer_locked || p_wr_ready) begin
            $display("ERROR: Buffer lock missing during playback");
            errors = errors + 1;
        end

        wait (player_done === 1'b1);
        @(negedge clk);

        if (buffer_locked || !p_wr_ready) begin
            $display("ERROR: Buffer lock was not released after done");
            errors = errors + 1;
        end

        if (event_count != 5) begin
            $display("ERROR: Expected 5 total events, got %0d", event_count);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("\\n======================================");
            $display("ALL WAVEFORM FIFO/PLAYER TESTS PASSED");
            $display("======================================");
        end else begin
            $display("\\n======================================");
            $display("WAVEFORM FIFO/PLAYER TESTS FAILED: %0d errors", errors);
            $display("======================================");
            $fatal(1, "Testbench failed");
        end

        $finish;
    end

    initial begin
        #200000;
        $fatal(1, "Global simulation timeout");
    end

endmodule
