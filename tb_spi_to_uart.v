`timescale 1ns/1ps

// End-to-end regression:
// SPI Mode-0 programmer -> processor instruction memory -> software UART TX.
// SPI sends a program that emits 0x55, LSB first, on GPIO0, then HALTs.
//
// Compile this testbench together with:
//   spi_programmer.v, processor.v and all processor RTL dependencies.
// The processor's instruction memory is internal to processor and is loaded
// through the programmer's prog_* interface.

module tb_spi_to_uart;

    localparam integer CLK_PERIOD_NS = 10;
    localparam integer SPI_HALF_CYCLES = 6;
    localparam [7:0] CMD_CLEAR  = 8'hC0;
    localparam [7:0] CMD_WRITE  = 8'hA5;
    localparam [7:0] CMD_FINISH = 8'hF0;

    reg clk = 1'b0;
    reg sys_reset = 1'b1;

    reg spi_cs_n = 1'b1;
    reg spi_sck  = 1'b0;
    reg spi_mosi = 1'b0;
    wire spi_miso;

    wire prog_we;
    wire [7:0] prog_addr;
    wire [15:0] prog_data;
    wire prog_clear;
    wire cpu_reset;

    reg [7:0] pin_in = 8'h00;
    reg [7:0] pin_open_drain = 8'h00;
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
    integer spi_first_edge_cycle = -1;
    integer spi_last_write_cycle = -1;
    integer spi_cpu_release_cycle = -1;
    integer uart_start_cycle = -1;
    integer uart_stop_cycle = -1;
    integer uart_halt_cycle = -1;
    integer write_pulse_count = 0;
    integer uart_transition_count = 0;
    integer cpu_cycles = 0;
    integer i;

    reg previous_pin0 = 1'b0;
    reg uart_idle_seen = 1'b0;
    reg uart_started = 1'b0;
    reg [7:0] uart_transitions [0:9];

    always #(CLK_PERIOD_NS/2) clk = ~clk;

    spi_programmer u_spi_programmer (
        .clk(clk),
        .reset(sys_reset),
        .spi_cs_n(spi_cs_n),
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso),
        .prog_we(prog_we),
        .prog_addr(prog_addr),
        .prog_data(prog_data),
        .prog_clear(prog_clear),
        .cpu_reset(cpu_reset)
    );

    processor u_processor (
        .clk(clk),
        .reset(cpu_reset),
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

    // ---------------------------- ISA encoders ----------------------------

    function [15:0] enc_ldi;
        input [2:0] rd;
        input [7:0] imm;
        begin enc_ldi = {5'b10001, rd, imm}; end
    endfunction

    function [15:0] enc_rr;
        input [4:0] opcode;
        input [2:0] rd;
        input [2:0] rs1;
        input [2:0] rs2;
        begin enc_rr = {opcode, rd, rs1, rs2, 2'b00}; end
    endfunction

    function [15:0] enc_jnz;
        input [2:0] rs;
        input [7:0] target;
        begin enc_jnz = {5'b01110, rs, target}; end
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

    function [15:0] enc_delay;
        input [2:0] rs;
        begin enc_delay = {5'b00011, rs, 8'b0}; end
    endfunction

    function [15:0] enc_halt;
        begin enc_halt = {5'b10011, 11'b0}; end
    endfunction

    // -------------------------- SPI master tasks --------------------------

    task spi_idle_clocks;
        input integer count;
        integer k;
        begin
            for (k = 0; k < count; k = k + 1)
                @(negedge clk);
        end
    endtask

    // Mode 0: MOSI is set while SCK is low; receiver samples on rising edge.
    task spi_send_bit;
        input bit_value;
        begin
            spi_sck = 1'b0;
            spi_mosi = bit_value;
            spi_idle_clocks(SPI_HALF_CYCLES);
            spi_sck = 1'b1;
            spi_idle_clocks(SPI_HALF_CYCLES);
            spi_sck = 1'b0;
            spi_idle_clocks(SPI_HALF_CYCLES);
        end
    endtask

    task spi_send_byte;
        input [7:0] data;
        integer b;
        begin
            for (b = 7; b >= 0; b = b - 1)
                spi_send_bit(data[b]);
        end
    endtask

    task spi_write_instruction;
        input [15:0] instruction;
        begin
            spi_send_byte(CMD_WRITE);
            spi_send_byte(instruction[15:8]);
            spi_send_byte(instruction[7:0]);
        end
    endtask

    // ------------------------------ Monitors ------------------------------

    always @(posedge clk) begin
        cycle_count = cycle_count + 1;

        // prog_we is a one-cycle pulse from spi_programmer.
        if (prog_we) begin
            write_pulse_count = write_pulse_count + 1;
            spi_last_write_cycle = cycle_count;
        end
    end

    always @(posedge spi_sck) begin
        if (spi_first_edge_cycle < 0)
            spi_first_edge_cycle = cycle_count;
    end

    always @(negedge cpu_reset) begin
        spi_cpu_release_cycle = cycle_count;
    end

    // Establish idle-high baseline, then capture the ten UART transitions:
    // START + 8 data-bit transitions + STOP. For 0x55 LSB-first these are
    // 0,1,0,1,0,1,0,1,0,1. The initial idle-high transition is ignored.
    always @(negedge clk) begin
        if (!uart_started && !uart_idle_seen) begin
            if (pin_out[0] === 1'b1) begin
                uart_idle_seen = 1'b1;
                previous_pin0 = 1'b1;
            end
            else begin
                previous_pin0 = pin_out[0];
            end
        end
        else if (uart_idle_seen && (pin_out[0] !== previous_pin0)) begin
            if (!uart_started) begin
                // START must be the idle-high to low transition.
                if (previous_pin0 === 1'b1 && pin_out[0] === 1'b0) begin
                    uart_started = 1'b1;
                    uart_start_cycle = cycle_count;
                end
            end

            if (uart_started && uart_transition_count < 10) begin
                uart_transitions[uart_transition_count] = {7'd0, pin_out[0]};

                // The tenth captured transition is the STOP edge.
                if (uart_transition_count == 9 && pin_out[0] === 1'b1)
                    uart_stop_cycle = cycle_count;

                uart_transition_count = uart_transition_count + 1;
            end

            previous_pin0 = pin_out[0];
        end
        else begin
            previous_pin0 = pin_out[0];
        end
    end

    always @(posedge halted) begin
        uart_halt_cycle = cycle_count;
    end

    // -------------------------------- Test --------------------------------

    initial begin
        $dumpfile("tb_spi_to_uart.vcd");
        $dumpvars(0, tb_spi_to_uart);

        for (i = 0; i < 10; i = i + 1)
            uart_transitions[i] = 8'hxx;

        // Reset programmer; CPU remains held in reset by cpu_reset.
        repeat (5) @(negedge clk);
        sys_reset = 1'b0;
        spi_idle_clocks(8);

        // Clear instruction memory and hold CPU in reset.
        spi_cs_n = 1'b0;
        spi_idle_clocks(4);
        spi_send_byte(CMD_CLEAR);
        spi_cs_n = 1'b1;
        spi_idle_clocks(8);

        // Program software UART TX of 0x55, LSB first.
        // Explicitly establish idle-high before asserting START low.
        spi_cs_n = 1'b0;
        spi_idle_clocks(4);

        spi_write_instruction(enc_ldi(3'd1, 8'h55));       // 0: data
        spi_write_instruction(enc_ldi(3'd2, 8'd4));         // 1: bit delay
        spi_write_instruction(enc_ldi(3'd3, 8'd8));         // 2: bits left
        spi_write_instruction(enc_ldi(3'd4, 8'd1));         // 3: shift/decrement
        spi_write_instruction(enc_ldi(3'd5, 8'd1));         // 4: OE mask
        spi_write_instruction(enc_setoe(3'd5));             // 5: enable GPIO0
        spi_write_instruction(enc_ldi(3'd6, 8'd1));         // 6
        spi_write_instruction(enc_pinout(3'd6, 8'h01));     // 7: idle HIGH
        spi_write_instruction(enc_ldi(3'd6, 8'd0));         // 8
        spi_write_instruction(enc_pinout(3'd6, 8'h01));     // 9: START LOW
        spi_write_instruction(enc_delay(3'd2));             // 10
        spi_write_instruction(enc_pinout(3'd1, 8'h01));     // 11: UART loop
        spi_write_instruction(enc_delay(3'd2));             // 12
        spi_write_instruction(enc_rr(5'b00110, 3'd1,
                                      3'd1, 3'd4));         // 13: SHR
        spi_write_instruction(enc_rr(5'b01001, 3'd3,
                                      3'd3, 3'd4));         // 14: SUB
        spi_write_instruction(enc_jnz(3'd3, 8'd11));        // 15: loop
        spi_write_instruction(enc_ldi(3'd6, 8'd1));         // 16
        spi_write_instruction(enc_pinout(3'd6, 8'h01));     // 17: STOP HIGH
        spi_write_instruction(enc_halt());                  // 18: HALT

        spi_send_byte(CMD_FINISH);
        spi_cs_n = 1'b1;
        spi_mosi = 1'b0;
        spi_idle_clocks(12);

        if (write_pulse_count != 19)
            $fatal(1, "Expected 19 SPI instruction writes, observed %0d",
                   write_pulse_count);

        if (spi_first_edge_cycle < 0 || spi_last_write_cycle < 0)
            $fatal(1, "SPI activity was not detected");

        if (cpu_reset !== 1'b0)
            $fatal(1, "FINISH did not release processor reset");

        // Measure processor execution from reset release to HALT.
        cpu_cycles = 0;
        while (!halted && !faulted && cpu_cycles < 2000) begin
            @(posedge clk);
            #1;
            cpu_cycles = cpu_cycles + 1;
        end

        if (faulted)
            $fatal(1, "Processor faulted while executing SPI-loaded UART program");
        if (!halted)
            $fatal(1, "Processor did not HALT before timeout");

        if (uart_start_cycle < 0 || uart_stop_cycle < 0) begin
            $display("UART monitor debug: cpu_reset=%b halted=%b pin_out=%h pin_oe=%h idle_seen=%b started=%b transitions=%0d start_cycle=%0d stop_cycle=%0d",
                     cpu_reset, halted, pin_out, pin_oe, uart_idle_seen,
                     uart_started, uart_transition_count, uart_start_cycle,
                     uart_stop_cycle);
            $fatal(1, "UART START/STOP edge was not captured");
        end
        if (uart_transition_count != 10)
            $fatal(1, "Expected 10 UART transitions (START + data + STOP), got %0d",
                   uart_transition_count);

        if (uart_transitions[0] !== 8'd0 ||
            uart_transitions[1] !== 8'd1 ||
            uart_transitions[2] !== 8'd0 ||
            uart_transitions[3] !== 8'd1 ||
            uart_transitions[4] !== 8'd0 ||
            uart_transitions[5] !== 8'd1 ||
            uart_transitions[6] !== 8'd0 ||
            uart_transitions[7] !== 8'd1 ||
            uart_transitions[8] !== 8'd0 ||
            uart_transitions[9] !== 8'd1)
            $fatal(1, "UART output did not match 0x55 LSB-first plus STOP");

        if (pin_oe[0] !== 1'b1 || pin_out[0] !== 1'b1)
            $fatal(1, "GPIO0 did not finish enabled and HIGH");
        if (timing_error || timing_timeout)
            $fatal(1, "Timing engine reported an error or timeout");

        $display("");
        $display("============== END-TO-END SPI -> CPU -> UART ==============");
        $display("SPI first SCK edge       : cycle %0d", spi_first_edge_cycle);
        $display("Last instruction write   : cycle %0d", spi_last_write_cycle);
        $display("CPU reset released       : cycle %0d", spi_cpu_release_cycle);
        $display("UART START edge          : cycle %0d", uart_start_cycle);
        $display("UART STOP edge           : cycle %0d", uart_stop_cycle);
        $display("CPU HALT                 : cycle %0d", uart_halt_cycle);
        $display("SPI instruction writes  : %0d", write_pulse_count);
        $display("CPU execution cycles     : %0d", cpu_cycles);
        $display("UART START-to-STOP       : %0d cycles (%0d ns)",
                 uart_stop_cycle - uart_start_cycle,
                 (uart_stop_cycle - uart_start_cycle) * CLK_PERIOD_NS);
        $display("SPI first-edge-to-HALT   : %0d cycles (%0d ns)",
                 uart_halt_cycle - spi_first_edge_cycle,
                 (uart_halt_cycle - spi_first_edge_cycle) * CLK_PERIOD_NS);
        $display("============================================================");
        $display("PASS: SPI-programmed processor transmitted UART 0x55 and halted.");
        $finish;
    end

    initial begin
        #2000000;
        $fatal(1, "Global watchdog timeout");
    end

endmodule
