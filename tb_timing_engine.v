`timescale 1ns/1ps

module tb_timing_engine;

    reg clk;
    reg reset;

    reg start;
    reg [1:0] timing_op;
    reg [15:0] delay_value;

    reg [7:0] pin_value;
    reg [2:0] pin_index;
    reg [1:0] wait_cond;
    reg [15:0] timeout_value;

    wire busy;
    wire done;
    wire timeout;
    wire error;

    integer tests;
    integer errors;
    integer cycles;

    localparam TIM_DELAY = 2'b01;
    localparam TIM_WAIT  = 2'b10;

    localparam WAIT_LOW     = 2'b00;
    localparam WAIT_HIGH    = 2'b01;
    localparam WAIT_RISING  = 2'b10;
    localparam WAIT_FALLING = 2'b11;

    timing_engine dut (
        .clk(clk),
        .reset(reset),
        .start(start),
        .timing_op(timing_op),
        .delay_value(delay_value),
        .pin_value(pin_value),
        .pin_index(pin_index),
        .wait_cond(wait_cond),
        .timeout_value(timeout_value),
        .busy(busy),
        .done(done),
        .timeout(timeout),
        .error(error)
    );

    always #5 clk = ~clk;

    task check;
        input expected_busy;
        input expected_done;
        input expected_timeout;
        input expected_error;
        input [200*8-1:0] msg;

        begin
            tests = tests + 1;

            if ((busy !== expected_busy) ||
                (done !== expected_done) ||
                (timeout !== expected_timeout) ||
                (error !== expected_error)) begin

                $display("FAIL: %0s", msg);
                $display("  Expected: busy=%b done=%b timeout=%b error=%b",
                         expected_busy, expected_done,
                         expected_timeout, expected_error);

                $display("  Actual:   busy=%b done=%b timeout=%b error=%b",
                         busy, done, timeout, error);

                errors = errors + 1;
            end
            else begin
                $display("PASS: %0s", msg);
            end
        end
    endtask

    // Start an operation on a falling edge
    task issue_start;
        input [1:0] op;
        begin
            @(negedge clk);
            timing_op = op;
            start = 1'b1;

            @(posedge clk);
            #1;
            start = 1'b0;
        end
    endtask

    // Wait for done, with a safety limit
    task wait_for_done;
        input integer max_cycles;
        begin
            cycles = 0;

            while ((done !== 1'b1) &&
                   (cycles < max_cycles)) begin
                @(posedge clk);
                #1;
                cycles = cycles + 1;
            end
        end
    endtask

    initial begin

        clk = 0;
        reset = 1;

        start = 0;
        timing_op = 0;
        delay_value = 0;

        pin_value = 0;
        pin_index = 0;
        wait_cond = WAIT_LOW;
        timeout_value = 0;

        tests = 0;
        errors = 0;
        cycles = 0;

        // -----------------------------------------
        // Reset
        // -----------------------------------------

        repeat (2) @(posedge clk);
        #1;
        reset = 0;

        check(0, 0, 0, 0, "Reset");

        // -----------------------------------------
        // DELAY 0
        // -----------------------------------------

        delay_value = 0;
        issue_start(TIM_DELAY);

        check(0, 1, 0, 0, "DELAY 0 completes immediately");

        @(posedge clk);
        #1;
        check(0, 0, 0, 0, "DELAY done is a pulse");

        // DELAY 1
delay_value = 1;
issue_start(TIM_DELAY);

check(1, 0, 0, 0, "DELAY 1 accepted");

@(posedge clk);
#1;
check(0, 1, 0, 0, "DELAY 1 completes after one cycle");

        // -----------------------------------------
        // DELAY 5
        // -----------------------------------------

        delay_value = 5;
        issue_start(TIM_DELAY);

        check(1, 0, 0, 0, "DELAY 5 starts");

        repeat (4) begin
            @(posedge clk);
            #1;
            check(1, 0, 0, 0, "DELAY still busy");
        end

        @(posedge clk);
        #1;
        check(0, 1, 0, 0, "DELAY 5 completes on fifth cycle");

        // -----------------------------------------
        // WAIT_PIN: HIGH already satisfied
        // -----------------------------------------

        pin_index = 3'd2;
        pin_value = 8'b00000100;
        wait_cond = WAIT_HIGH;
        timeout_value = 10;

        issue_start(TIM_WAIT);

        check(0, 1, 0, 0, "WAIT_HIGH already satisfied");

        // -----------------------------------------
        // WAIT_PIN: LOW already satisfied
        // -----------------------------------------

        pin_value = 8'b00000000;
        wait_cond = WAIT_LOW;

        issue_start(TIM_WAIT);

        check(0, 1, 0, 0, "WAIT_LOW already satisfied");

        // -----------------------------------------
        // WAIT_PIN: rising edge
        // -----------------------------------------

        pin_value = 8'b00000000;
        pin_index = 3'd1;
        wait_cond = WAIT_RISING;
        timeout_value = 10;

        // Allow low level to be sampled
        @(posedge clk);
        #1;

        issue_start(TIM_WAIT);

        check(1, 0, 0, 0, "WAIT_RISING starts");

        // Drive selected pin high
        @(negedge clk);
        pin_value[1] = 1'b1;

        @(posedge clk);
        #1;
        check(0, 1, 0, 0, "WAIT_RISING detects edge");

        // -----------------------------------------
        // WAIT_PIN: falling edge
        // -----------------------------------------

        pin_value = 8'b00000010;
        wait_cond = WAIT_FALLING;

        // Allow high level to be sampled
        @(posedge clk);
        #1;

        issue_start(TIM_WAIT);

        check(1, 0, 0, 0, "WAIT_FALLING starts");

        @(negedge clk);
        pin_value[1] = 1'b0;

        @(posedge clk);
        #1;
        check(0, 1, 0, 0, "WAIT_FALLING detects edge");

        // -----------------------------------------
        // WAIT_PIN timeout
        // -----------------------------------------

        pin_value = 8'b00000000;
        pin_index = 3'd2;
        wait_cond = WAIT_HIGH;
        timeout_value = 3;

        issue_start(TIM_WAIT);

        check(1, 0, 0, 0, "WAIT with timeout starts");

        repeat (2) begin
            @(posedge clk);
            #1;
            check(1, 0, 0, 0, "WAIT before timeout");
        end

        @(posedge clk);
        #1;
        check(0, 1, 1, 0, "WAIT times out after three cycles");

        // -----------------------------------------
        // Condition wins on final timeout cycle
        // -----------------------------------------

        pin_value = 0;
        timeout_value = 2;
        wait_cond = WAIT_HIGH;

        issue_start(TIM_WAIT);

        check(1, 0, 0, 0, "Final-cycle priority test starts");

        @(posedge clk);
        #1;
        check(1, 0, 0, 0, "One timeout cycle remains");

        @(negedge clk);
        pin_value[2] = 1'b1;

        @(posedge clk);
        #1;
        check(0, 1, 0, 0, "Condition wins over timeout");

        // -----------------------------------------
        // WAIT indefinitely when timeout is zero
        // -----------------------------------------

        pin_value = 0;
        timeout_value = 0;
        wait_cond = WAIT_HIGH;

        issue_start(TIM_WAIT);

        repeat (5) begin
            @(posedge clk);
            #1;
            check(1, 0, 0, 0, "Infinite wait remains active");
        end

        @(negedge clk);
        pin_value[2] = 1'b1;

        @(posedge clk);
        #1;
        check(0, 1, 0, 0, "Infinite wait eventually completes");

        // -----------------------------------------
        // Start ignored while busy
        // -----------------------------------------

        delay_value = 4;
        issue_start(TIM_DELAY);

        check(1, 0, 0, 0, "Busy test starts");

        // Attempt another operation while busy
        @(negedge clk);
        start = 1;
        timing_op = TIM_DELAY;
        delay_value = 1;

        @(posedge clk);
        #1;
        start = 0;

        check(1, 0, 0, 0, "Start ignored while busy");

        // Finish original operation
        repeat (3) begin
            @(posedge clk);
            #1;
        end

        check(0, 1, 0, 0, "Original operation completes");

        // -----------------------------------------
        // Invalid operation
        // -----------------------------------------

        issue_start(2'b11);

        check(0, 1, 0, 1, "Invalid timing operation");

        // -----------------------------------------
        // Reset during operation
        // -----------------------------------------

        delay_value = 10;
        issue_start(TIM_DELAY);

        check(1, 0, 0, 0, "Reset test starts");

        @(negedge clk);
        reset = 1;

        @(posedge clk);
        #1;
        check(0, 0, 0, 0, "Reset aborts active operation");

        @(negedge clk);
        reset = 0;

        // -----------------------------------------
        // Summary
        // -----------------------------------------

        $display("--------------------------------");
        $display("TIMING ENGINE TEST SUMMARY");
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