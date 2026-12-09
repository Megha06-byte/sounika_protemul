`timescale 1ns/1ps

module tb_handshake;

    localparam UNIT_WAVE = 3'b101;

    reg clk = 1'b0;
    reg reset = 1'b1;

    reg ex_valid = 1'b0;
    reg [2:0] unit_sel = 3'b000;
    reg [3:0] alu_op = 4'b0000;
    reg [1:0] branch_op = 2'b00;
    reg branch_uses_reg = 1'b0;
    reg [1:0] pin_op = 2'b00;
    reg [7:0] pin_mask = 8'h00;
    reg [7:0] pin_open_drain = 8'h00;
    reg [1:0] timing_op = 2'b00;
    reg [2:0] pin_index = 3'b000;
    reg [1:0] wait_cond = 2'b00;
    reg wave_write = 1'b0;
    reg wave_commit = 1'b0;
    reg [15:0] operand_a = 16'd0;
    reg [15:0] operand_b = 16'd0;
    reg [7:0] imm8 = 8'd0;
    reg [7:0] pin_in = 8'd0;
    reg ex_allow_advance = 1'b1;

    wire ex_complete;
    wire ex_result_valid;
    wire [15:0] ex_result_data;
    wire [15:0] ex_pin_read_data;
    wire branch_taken;
    wire [7:0] branch_target;
    wire timing_busy, timing_active, timing_timeout, timing_error;
    wire wave_busy, wave_done;
    wire [7:0] pin_out, pin_oe, pin_drive, pin_drive_enable;

    integer cycles;
    integer gpio_events = 0;
    integer gpio_event_cycle [0:0];
    integer cycle_count = 0;

    always #5 clk = ~clk;

    execution_stage dut (
        .clk(clk),
        .reset(reset),
        .ex_valid(ex_valid),
        .unit_sel(unit_sel),
        .alu_op(alu_op),
        .branch_op(branch_op),
        .branch_uses_reg(branch_uses_reg),
        .pin_op(pin_op),
        .pin_mask(pin_mask),
        .pin_open_drain(pin_open_drain),
        .timing_op(timing_op),
        .pin_index(pin_index),
        .wait_cond(wait_cond),
        .wave_write(wave_write),
        .wave_commit(wave_commit),
        .operand_a(operand_a),
        .operand_b(operand_b),
        .imm8(imm8),
        .pin_in(pin_in),
        .ex_allow_advance(ex_allow_advance),
        .ex_complete(ex_complete),
        .ex_result_valid(ex_result_valid),
        .ex_result_data(ex_result_data),
        .ex_pin_read_data(ex_pin_read_data),
        .branch_taken(branch_taken),
        .branch_target(branch_target),
        .timing_busy(timing_busy),
        .timing_active(timing_active),
        .timing_timeout(timing_timeout),
        .timing_error(timing_error),
        .wave_busy(wave_busy),
        .wave_done(wave_done),
        .pin_out(pin_out),
        .pin_oe(pin_oe),
        .pin_drive(pin_drive),
        .pin_drive_enable(pin_drive_enable)
    );

    always @(posedge clk) begin
        cycle_count = cycle_count + 1;
        if (!reset && dut.wave_gpio_write) begin
            gpio_events = gpio_events + 1;
            gpio_event_cycle[0] = cycle_count;
        end
    end

    initial begin
        $dumpfile("tb_execution_stage_commit_handshake.vcd");
        $dumpvars(0, tb_handshake);

        repeat (3) @(negedge clk);
        reset = 1'b0;

        // First enqueue one waveform event: GPIO = 0x5A for 6 clocks.
        @(negedge clk);
        ex_valid = 1'b1;
        unit_sel = UNIT_WAVE;
        wave_write = 1'b1;
        wave_commit = 1'b0;
        operand_a = 16'h005A;
        operand_b = 16'd6;
        ex_allow_advance = 1'b1;

        wait (ex_complete === 1'b1);
#1;

if (ex_result_valid !== 1'b1)
    $fatal(1, "WAVE_WRITE did not produce a valid completion");

$display("WAVE_WRITE completed: ready=%b, complete=%b, result_valid=%b",
         dut.wave_wr_ready, ex_complete, ex_result_valid);

        @(posedge clk);
        #1;
        ex_valid = 1'b0;
        wave_write = 1'b0;

        // Present WAVE_COMMIT. Keep EX from advancing during playback,
        // specifically to test that the one-cycle done pulse is retained.
        @(negedge clk);
        ex_valid = 1'b1;
        unit_sel = UNIT_WAVE;
        wave_commit = 1'b1;
        ex_allow_advance = 1'b0;

        wait (dut.wave_commit_started === 1'b1);
        $display("Commit accepted at cycle %0d", cycle_count);

        wait (wave_done === 1'b1);
        $display("Player done pulse observed at cycle %0d", cycle_count);

        // The latch samples wave_done on the next rising edge.
        @(posedge clk);
        #1;
        if (wave_done !== 1'b0)
            $fatal(1, "Expected wave_done to be a one-cycle pulse");

        if (dut.wave_commit_done_latched !== 1'b1)
            $fatal(1, "Completion pulse was not retained in the latch");

        if (ex_complete !== 1'b1)
            $fatal(1, "WAVE_COMMIT did not remain complete after done pulse");

        if (ex_result_valid !== 1'b0)
            $fatal(1, "EX result must remain blocked while ex_allow_advance=0");

        // Now permit EX to retire the commit instruction.
        @(negedge clk);
        ex_allow_advance = 1'b1;

        #1;
        if (ex_result_valid !== 1'b1)
            $fatal(1, "Latched completion was not presented when EX became ready");

        @(posedge clk);
        #1;
        ex_valid = 1'b0;
        wave_commit = 1'b0;

        if (gpio_events != 1)
            $fatal(1, "Expected exactly one waveform GPIO event, got %0d",
                   gpio_events);

        if (pin_out !== 8'h5A)
            $fatal(1, "Waveform GPIO output mismatch: expected 5A, got %h", pin_out);

        $display("PASS: WAVE_WRITE enqueue");
        $display("PASS: commit accepted and playback completed");
        $display("PASS: done pulse retained while EX backpressured");
        $display("PASS: commit retires after downstream readiness returns");
        $display("ALL COMMIT HANDSHAKE TESTS PASSED");

        #20;
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "Commit-handshake test timeout");
    end

endmodule
