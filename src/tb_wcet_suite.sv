`timescale 1ns/1ps
`include "defines.vh"

module tb_wcet_suite;

    reg clk = 0;
    reg reset = 1;
    reg prog_we = 0;
    reg [7:0] prog_addr = 0;
    reg [15:0] prog_data = 0;
    reg prog_clear = 0;
    reg [7:0] pin_in = 0;
    reg [7:0] pin_open_drain = 0;

    wire [7:0] pin_out, pin_oe, pin_drive, pin_drive_enable;
    wire halted, faulted, timing_busy, timing_timeout, timing_error;

    integer cycles;
    integer raw_stalls;
    integer redirects;
    integer timing_active_cycles;
    integer timeout_seen;
    integer test_failed;

    always #5 clk = ~clk;

    processor dut (
        .clk(clk), .reset(reset),
        .prog_we(prog_we), .prog_addr(prog_addr), .prog_data(prog_data),
        .prog_clear(prog_clear),
        .pin_in(pin_in), .pin_open_drain(pin_open_drain),
        .pin_out(pin_out), .pin_oe(pin_oe),
        .pin_drive(pin_drive), .pin_drive_enable(pin_drive_enable),
        .halted(halted), .faulted(faulted),
        .timing_busy(timing_busy), .timing_timeout(timing_timeout),
        .timing_error(timing_error)
    );

    function [15:0] enc_ldi(input [2:0] rd, input [7:0] imm);
        enc_ldi = {`OP_LDI, rd, imm};
    endfunction

    function [15:0] enc_rr(input [4:0] op, input [2:0] rd,
                           input [2:0] rs1, input [2:0] rs2);
        enc_rr = {op, rd, rs1, rs2, 2'b00};
    endfunction

    function [15:0] enc_jnz(input [2:0] rs, input [7:0] target);
        enc_jnz = {`OP_JNZ, rs, target};
    endfunction

    function [15:0] enc_call(input [7:0] target);
        enc_call = {`OP_CALL, 3'b000, target};
    endfunction

    function [15:0] enc_delay(input [2:0] rs);
        enc_delay = {`OP_DELAY, rs, 8'b0};
    endfunction

    function [15:0] enc_wait_pin(input [2:0] timeout_reg,
                                  input [2:0] pin_index,
                                  input [1:0] condition);
        // opcode | timeout register | pin index | condition | reserved
        enc_wait_pin = {`OP_WAIT_PIN, timeout_reg, pin_index, condition, 3'b000};
    endfunction

    function [15:0] enc_wait_high_pin0(input [2:0] timeout_reg);
        enc_wait_high_pin0 = enc_wait_pin(timeout_reg, 3'd0, 2'b01);
    endfunction

    task load(input [7:0] addr, input [15:0] instr);
        begin
            @(negedge clk);
            prog_we = 1;
            prog_addr = addr;
            prog_data = instr;
            @(posedge clk);
            #1;
            prog_we = 0;
        end
    endtask

    // Latch the timeout pulse: timing_timeout is a one-cycle pulse and may
    // have deasserted by the time the processor reaches HALT.
    always @(posedge clk) begin
        if (reset) begin
            cycles = 0;
            raw_stalls = 0;
            redirects = 0;
            timing_active_cycles = 0;
            timeout_seen = 0;
        end else if (!halted) begin
            cycles = cycles + 1;

            if (dut.h_pc_stall && !dut.timing_active)
                raw_stalls = raw_stalls + 1;

            if (dut.branch_taken)
                redirects = redirects + 1;

            if (dut.timing_active)
                timing_active_cycles = timing_active_cycles + 1;

            if (timing_timeout)
                timeout_seen = 1;
        end
    end

    task begin_program;
        begin
            @(negedge clk);
            reset = 1;
            prog_we = 0;
            prog_clear = 1;
            pin_in = 8'h00; // Keep pin 0 LOW for WAIT_HIGH timeout test.
            repeat (2) @(negedge clk);
            prog_clear = 0;
        end
    endtask

    task run_and_report(
        input [8*44-1:0] test_name,
        input integer expected_wcet,
        input integer expected_raw,
        input integer expected_redirects,
        input integer expected_timing_extra,
        input integer expected_timing_instr_count,
        input integer expected_timeout
    );
        integer measured_timing_extra;
        integer ok;
        begin
            @(negedge clk);
            prog_we = 0;
            reset = 0;

            while (!halted && !faulted && cycles < 3000) begin
                @(posedge clk);
                #1;
            end

            // Each timing instruction contributes one request/acceptance
            // cycle in addition to its requested duration. Subtract one
            // fixed cycle per executed timing instruction to isolate the
            // requested timing duration (the WCET timing-extra term).
            measured_timing_extra = timing_active_cycles
                                  - expected_timing_instr_count;

            ok = 1;

            $display("\n--- %0s ---", test_name);
            $display("RTL total cycles          : %0d", cycles);
            $display("RTL RAW stalls            : %0d", raw_stalls);
            $display("RTL taken redirects       : %0d", redirects);
            $display("RTL timing-active cycles  : %0d", timing_active_cycles);
            $display("RTL timing extra estimate : %0d", measured_timing_extra);
            $display("RTL timeout observed      : %0d", timeout_seen);
            $display("Expected WCET             : %0d", expected_wcet);

            if (faulted) begin
                $display("FAIL: processor faulted");
                ok = 0;
            end else if (!halted) begin
                $display("FAIL: watchdog expired");
                ok = 0;
            end

            if (raw_stalls != expected_raw) begin
                $display("FAIL: RAW expected %0d", expected_raw);
                ok = 0;
            end

            if (redirects != expected_redirects) begin
                $display("FAIL: redirects expected %0d", expected_redirects);
                ok = 0;
            end

            if (measured_timing_extra != expected_timing_extra) begin
                $display("FAIL: timing extra expected %0d", expected_timing_extra);
                ok = 0;
            end

            if (expected_timeout && !timeout_seen) begin
                $display("FAIL: WAIT_PIN timeout pulse was not observed");
                ok = 0;
            end

            if (cycles != expected_wcet) begin
                $display("FAIL: total expected %0d", expected_wcet);
                ok = 0;
            end

            if (ok)
                $display("PASS: RTL matches expected result");
            else
                test_failed = 1;
        end
    endtask


    // Observe a WAIT_PIN program without assuming its exact completion
    // latency yet. This is intentional: G1-G5 establish the measured timing
    // behavior before we bake those values into the C++ WCET estimator.
    task run_and_observe(
        input [8*44-1:0] test_name,
        input integer expected_timeout,
        input integer timing_instruction_count
    );
        begin
            @(negedge clk);
            prog_we = 0;
            reset = 0;

            while (!halted && !faulted && cycles < 3000) begin
                @(posedge clk);
                #1;
            end

            $display("\n--- %0s ---", test_name);
            $display("RTL total cycles                 : %0d", cycles);
            $display("RTL RAW stalls                   : %0d", raw_stalls);
            $display("RTL taken redirects              : %0d", redirects);
            $display("RTL timing-active cycles         : %0d", timing_active_cycles);
            $display("Timing instructions in program   : %0d", timing_instruction_count);
            $display("RTL timeout observed             : %0d", timeout_seen);
            $display("Expected timeout pulse           : %0d", expected_timeout);

            if (faulted || !halted) begin
                $display("FAIL: processor faulted or watchdog expired");
                test_failed = 1;
            end else if (timeout_seen != expected_timeout) begin
                $display("FAIL: timeout observation mismatch");
                test_failed = 1;
            end else begin
                $display("PASS: WAIT_PIN completed with expected timeout behavior");
            end
        end
    endtask

    // Raise pin 0 after a chosen number of active WAIT_PIN sampling edges.
    // The pin controller has a two-flop synchronizer, so the timing engine
    // observes this external transition after the synchronizer latency.
    task raise_pin_after_wait_edges(input integer wait_edges);
        integer seen_edges;
        begin
            wait (timing_busy);
            seen_edges = 0;
            while (seen_edges < wait_edges) begin
                @(posedge clk);
                if (dut.timing_active)
                    seen_edges = seen_edges + 1;
            end
            @(negedge clk);
            pin_in[0] = 1'b1;
        end
    endtask

    initial begin
        test_failed = 0;

        // A: independent operations / throughput baseline.
        begin_program();
        load(0, enc_ldi(1, 8'd3));
        load(1, enc_ldi(2, 8'd4));
        load(2, enc_rr(`OP_ADD, 3, 1, 2));
        load(3, enc_rr(`OP_ADD, 4, 1, 2));
        load(4, {`OP_HALT, 11'b0});
        run_and_report("A: independent operations", 9, 1, 0, 0, 0, 0);

        // B: three adjacent producer-consumer dependencies.
        begin_program();
        load(0, enc_ldi(1, 8'd3));
        load(1, enc_ldi(2, 8'd4));
        load(2, enc_rr(`OP_ADD, 3, 1, 2));
        load(3, enc_rr(`OP_SUB, 4, 3, 2));
        load(4, enc_rr(`OP_AND, 5, 4, 1));
        load(5, {`OP_HALT, 11'b0});
        run_and_report("B: RAW dependency chain", 12, 3, 0, 0, 0, 0);

        // C: outer loop x2, inner loop x3.
        begin_program();
        load(0, enc_ldi(1, 8'd2));
        load(1, enc_ldi(3, 8'd1));
        load(2, enc_ldi(2, 8'd3));
        load(3, enc_rr(`OP_SUB, 2, 2, 3));
        load(4, enc_jnz(2, 8'd3));
        load(5, enc_rr(`OP_SUB, 1, 1, 3));
        load(6, enc_jnz(1, 8'd2));
        load(7, {`OP_HALT, 11'b0});
        run_and_report("C: nested loops 2 x 3", 44, 10, 5, 0, 0, 0);

        // D: main calls a subroutine, which returns to HALT.
        begin_program();
        load(0, enc_call(8'd4));
        load(1, {`OP_HALT, 11'b0});
        load(4, enc_ldi(1, 8'd1));
        load(5, {`OP_RET, 11'b0});
        run_and_report("D: CALL and RET", 11, 0, 2, 0, 0, 0);

        // E1-E4: DELAY sweep. For this 3-instruction program:
        // WCET = 3 dynamic + 3 pipeline + 1 RAW + N delay + 1 timing overhead.
        begin_program();
        load(0, enc_ldi(1, 8'd1));
        load(1, enc_delay(1));
        load(2, {`OP_HALT, 11'b0});
        run_and_report("E1: DELAY 1", 9, 1, 0, 1, 1, 0);

        begin_program();
        load(0, enc_ldi(1, 8'd2));
        load(1, enc_delay(1));
        load(2, {`OP_HALT, 11'b0});
        run_and_report("E2: DELAY 2", 10, 1, 0, 2, 1, 0);

        begin_program();
        load(0, enc_ldi(1, 8'd5));
        load(1, enc_delay(1));
        load(2, {`OP_HALT, 11'b0});
        run_and_report("E3: DELAY 5", 13, 1, 0, 5, 1, 0);

        begin_program();
        load(0, enc_ldi(1, 8'd10));
        load(1, enc_delay(1));
        load(2, {`OP_HALT, 11'b0});
        run_and_report("E4: DELAY 10", 18, 1, 0, 10, 1, 0);

        // E5: two timing instructions. Each is preceded by an LDI to establish
        // the delay operand. Expected timing extra = 2 + 3; two fixed costs.
        begin_program();
        load(0, enc_ldi(1, 8'd2));
        load(1, enc_delay(1));
        load(2, enc_ldi(2, 8'd3));
        load(3, enc_delay(2));
        load(4, {`OP_HALT, 11'b0});
        run_and_report("E5: consecutive DELAY operations", 17, 2, 0, 5, 2, 0);

        // F: WAIT_HIGH on pin 0. Pin stays LOW throughout, so timeout must
        // expire. The timeout pulse is latched in timeout_seen.
        begin_program();
        load(0, enc_ldi(1, 8'd20));
        load(1, enc_wait_high_pin0(1));
        load(2, {`OP_HALT, 11'b0});
        run_and_report("F: WAIT_PIN timeout 20", 28, 1, 0, 20, 1, 1);

        // G1: WAIT_HIGH is already satisfied before the request is issued.
        // Raise the external pin while the CPU remains in reset/loading.
        begin_program();
        load(0, enc_ldi(1, 8'd20));
        load(1, enc_wait_high_pin0(1));
        load(2, {`OP_HALT, 11'b0});
        @(negedge clk);
        pin_in[0] = 1'b1;
        run_and_observe("G1: WAIT_PIN condition already HIGH", 0, 1);

        // G2: pin becomes HIGH during the wait, well before timeout.
        begin_program();
        load(0, enc_ldi(1, 8'd20));
        load(1, enc_wait_high_pin0(1));
        load(2, {`OP_HALT, 11'b0});
        fork
            raise_pin_after_wait_edges(3);
            run_and_observe("G2: WAIT_PIN early completion", 0, 1);
        join

        // G3: pin remains LOW; finite timeout must expire.
        begin_program();
        load(0, enc_ldi(1, 8'd8));
        load(1, enc_wait_high_pin0(1));
        load(2, {`OP_HALT, 11'b0});
        run_and_observe("G3: WAIT_PIN full timeout 8", 1, 1);

        // G4: arrange for synchronized HIGH to be visible on the final
        // timeout sampling edge. The timing engine specifies condition-wins
        // if condition and timeout expiry occur on the same edge.
        begin_program();
        load(0, enc_ldi(1, 8'd20));
        load(1, enc_wait_high_pin0(1));
        load(2, {`OP_HALT, 11'b0});
        fork
            raise_pin_after_wait_edges(17);
            run_and_observe("G4: WAIT_PIN timeout-boundary condition", 0, 1);
        join

        // G5: two WAIT_PIN instructions, both immediately satisfied.
        // This checks sequential timing requests and per-instruction overhead.
        begin_program();
        load(0, enc_ldi(1, 8'd20));
        load(1, enc_wait_high_pin0(1));
        load(2, enc_wait_high_pin0(1));
        load(3, {`OP_HALT, 11'b0});
        @(negedge clk);
        pin_in[0] = 1'b1;
        run_and_observe("G5: consecutive WAIT_PIN operations", 0, 2);

        $display("\n========================================");
        if (test_failed)
            $display("WCET RTL SUITE: SOME TESTS FAILED");
        else
            $display("WCET RTL SUITE: ALL TESTS PASSED");
        $display("========================================");
        $finish;
    end

    initial begin
        #300000;
        $fatal(1, "Global watchdog timeout");
    end

endmodule
