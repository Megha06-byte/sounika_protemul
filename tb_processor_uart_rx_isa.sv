`timescale 1ns/1ps

// End-to-end UART RX test using ONLY the existing protocol-processor ISA.
// UART RX is implemented as a software bit-banged routine:
// WAIT_PIN(falling) -> DELAY to D0 centre -> PIN_IN -> shift/OR assembly.
// GPIO0 is the UART RX input. Frame format: 8-N-1, LSB first.
module tb_processor_uart_rx_isa;
    localparam integer BIT_CYCLES = 64;
    localparam [7:0] RX_BYTE = 8'hA5;
    localparam integer WAIT_TIMEOUT = 0; // zero means wait without timeout in this ISA

    reg clk = 0;
    reg reset = 1;
    reg prog_we = 0;
    reg [7:0] prog_addr = 0;
    reg [15:0] prog_data = 0;
    reg prog_clear = 0;
    reg [7:0] pin_in = 8'h01; // UART idle high on GPIO0
    reg [7:0] pin_open_drain = 0;

    wire [7:0] pin_out, pin_oe, pin_drive, pin_drive_enable;
    wire halted, faulted, timing_busy, timing_timeout, timing_error;

    integer rx_sample_count = 0;
    integer rx_sample_cycle [0:7];
    reg [7:0] sampled_gpio_values [0:7];
    integer cycle_count = 0;
    integer i, pc, cycles;

    always #5 clk = ~clk;

    processor dut (
        .clk(clk), .reset(reset),
        .prog_we(prog_we), .prog_addr(prog_addr),
        .prog_data(prog_data), .prog_clear(prog_clear),
        .pin_in(pin_in), .pin_open_drain(pin_open_drain),
        .pin_out(pin_out), .pin_oe(pin_oe),
        .pin_drive(pin_drive), .pin_drive_enable(pin_drive_enable),
        .halted(halted), .faulted(faulted),
        .timing_busy(timing_busy), .timing_timeout(timing_timeout),
        .timing_error(timing_error)
    );

    // ---------------------------- ISA encoders ----------------------------
    function [15:0] enc_ldi;
        input [2:0] rd; input [7:0] imm;
        begin enc_ldi = {5'b10001, rd, imm}; end
    endfunction

    function [15:0] enc_pin_in;
        input [2:0] rd; input [7:0] mask;
        begin enc_pin_in = {5'b00001, rd, mask}; end
    endfunction

    function [15:0] enc_wait_falling;
        input [2:0] timeout_reg; input [2:0] pin_index;
        begin enc_wait_falling = {5'b00100, timeout_reg, pin_index, 2'b11, 3'b000}; end
    endfunction

    function [15:0] enc_delay;
        input [2:0] rs;
        begin enc_delay = {5'b00011, rs, 8'b0}; end
    endfunction

    function [15:0] enc_rr;
        input [4:0] opcode; input [2:0] rd, rs1, rs2;
        begin enc_rr = {opcode, rd, rs1, rs2, 2'b00}; end
    endfunction

    function [15:0] enc_halt;
        begin enc_halt = {5'b10011, 11'b0}; end
    endfunction

    task load_word;
        input [7:0] address; input [15:0] instruction;
        begin
            @(negedge clk);
            prog_we = 1;
            prog_addr = address;
            prog_data = instruction;
            @(posedge clk); #1;
        end
    endtask

    task uart_send_byte;
        input [7:0] data;
        integer b;
        begin
            // Start bit, then data bits LSB first, then stop bit.
            @(negedge clk); pin_in[0] = 1'b0;
            repeat (BIT_CYCLES) @(negedge clk);
            for (b = 0; b < 8; b = b + 1) begin
                pin_in[0] = data[b];
                repeat (BIT_CYCLES) @(negedge clk);
            end
            pin_in[0] = 1'b1;
            repeat (BIT_CYCLES*2) @(negedge clk);
        end
    endtask

    // Monitor each PIN_IN instruction as it reaches EX. This checks that
    // the software samples the physical serial line at the intended times.
    always @(posedge clk) begin
        cycle_count = cycle_count + 1;
        if (!reset && dut.u_execute.ex_valid &&
            dut.u_execute.unit_sel == 3'b010 &&
            dut.u_execute.pin_op == 2'b10) begin
            if (rx_sample_count < 8) begin
                rx_sample_cycle[rx_sample_count] = cycle_count;
                sampled_gpio_values[rx_sample_count] = dut.u_execute.pin_mask & dut.u_execute.PIN_CTRL.pin_sampled;
                $display("[PIN_IN] sample %0d at cycle %0d, synchronized GPIO=%02h",
                         rx_sample_count, cycle_count, dut.u_execute.PIN_CTRL.pin_sampled);
                rx_sample_count = rx_sample_count + 1;
            end
        end
    end

    initial begin
        $dumpfile("tb_processor_uart_rx_isa.vcd");
        $dumpvars(0, tb_processor_uart_rx_isa);
        for (i = 0; i < 8; i = i + 1) begin
            rx_sample_cycle[i] = -1;
            sampled_gpio_values[i] = 8'hxx;
        end

        // Reset and clear program memory.
        repeat (3) @(negedge clk);
        reset = 0;
        prog_clear = 1;
        @(negedge clk); prog_clear = 0;

        // Register allocation:
        // R1 = first-sample delay, R2 = 1, R3 = 7,
        // R4 = sampled bit, R5 = assembled byte, R6 = inter-bit delay,
        // R7 = WAIT_PIN timeout.
        pc = 0;
        load_word(pc, enc_ldi(3'd7, WAIT_TIMEOUT[7:0])); pc = pc + 1;
        load_word(pc, enc_ldi(3'd1, 8'd94)); pc = pc + 1; // 1.5 bit periods minus pipeline overhead
        load_word(pc, enc_ldi(3'd6, 8'd58)); pc = pc + 1; // 1 bit period minus 6 issue/hazard cycles
        load_word(pc, enc_ldi(3'd2, 8'd1)); pc = pc + 1;
        load_word(pc, enc_ldi(3'd3, 8'd7)); pc = pc + 1;
        load_word(pc, enc_ldi(3'd5, 8'd0)); pc = pc + 1;

        // Wait for the synchronized falling edge of the UART start bit.
        load_word(pc, enc_wait_falling(3'd7, 3'd0)); pc = pc + 1;
        load_word(pc, enc_delay(3'd1)); pc = pc + 1;

        // Sample D0..D7. PIN_IN returns the GPIO0 level in bit 0.
        // acc = (acc >> 1) | (sample << 7), preserving LSB-first ordering.
        for (i = 0; i < 8; i = i + 1) begin
            load_word(pc, enc_pin_in(3'd4, 8'h01)); pc = pc + 1;
            load_word(pc, enc_rr(5'b00101, 3'd4, 3'd4, 3'd3)); pc = pc + 1; // SHL R4,R4,R3
            load_word(pc, enc_rr(5'b00110, 3'd5, 3'd5, 3'd2)); pc = pc + 1; // SHR R5,R5,R2
            load_word(pc, enc_rr(5'b01100, 3'd5, 3'd5, 3'd4)); pc = pc + 1; // OR R5,R5,R4
            if (i != 7) begin
                load_word(pc, enc_delay(3'd6)); pc = pc + 1;
            end
        end
        load_word(pc, enc_halt());

        @(negedge clk); prog_we = 0;

        // Launch one frame after the processor has reached WAIT_PIN.
        cycles = 0;
        while (!timing_busy && !faulted && cycles < 500) begin
            @(posedge clk); #1; cycles = cycles + 1;
        end
        if (faulted) $fatal(1, "Processor faulted before UART frame");
        if (!timing_busy) $fatal(1, "Program never entered WAIT_PIN");

        fork
            uart_send_byte(RX_BYTE);
            begin
                cycles = 0;
                while (!halted && !faulted && cycles < 3000) begin
                    @(posedge clk); #1; cycles = cycles + 1;
                end
            end
        join

        if (faulted) $fatal(1, "Processor faulted during UART RX program");
        if (!halted) $fatal(1, "UART RX program did not halt");
        if (timing_timeout || timing_error)
            $fatal(1, "Timing engine timeout/error during UART RX");
        if (rx_sample_count != 8)
            $fatal(1, "Expected 8 PIN_IN samples, observed %0d", rx_sample_count);
        if (dut.u_regfile.registers[5] !== {8'd0, RX_BYTE})
            $fatal(1, "UART RX mismatch: expected %02h, got %04h",
                   RX_BYTE, dut.u_regfile.registers[5]);

        for (i = 0; i < 8; i = i + 1) begin
            if (sampled_gpio_values[i][0] !== RX_BYTE[i])
                $fatal(1, "UART data bit %0d sampled incorrectly: expected %b got %b",
                       i, RX_BYTE[i], sampled_gpio_values[i][0]);
        end

        for (i = 1; i < 8; i = i + 1) begin
            if ((rx_sample_cycle[i] - rx_sample_cycle[i-1]) < BIT_CYCLES-2 ||
                (rx_sample_cycle[i] - rx_sample_cycle[i-1]) > BIT_CYCLES+2)
                $fatal(1, "Sample interval %0d incorrect: %0d clocks",
                       i, rx_sample_cycle[i] - rx_sample_cycle[i-1]);
        end

        $display("PASS: WAIT_PIN detected UART start edge on GPIO0");
        $display("PASS: 8-N-1 UART frame sampled LSB first");
        $display("PASS: ISA shift/OR sequence reconstructed byte 0x%02h", RX_BYTE);
        $display("ALL ISA-BASED UART RX TESTS PASSED");
        #20; $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "Global UART RX ISA test timeout");
    end
endmodule
