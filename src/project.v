/*
 * Copyright (c) 2024 Your Name
 * SPDX-License-Identifier: Apache-2.0
 *
 * Tiny Tapeout top-level for the dual-processor Protocol Emulator.
 *
 * SPI programmer command bytes (Mode 0, MSB first):
 *   B0 : select main instruction memory
 *   B1 : select helper instruction memory
 *   C0 : clear the selected instruction memory
 *   A5 : write one 16-bit instruction (then send high byte, low byte)
 *   F0 : finish programming and release both processors from reset
 *
 * ui_in[0] = SPI SCK, ui_in[1] = SPI CS_N, ui_in[2] = SPI MOSI
 * uo_out[0] = SPI MISO
 * uo_out[1] = at least one processor halted
 * uo_out[2] = either processor faulted
 * uo_out[3] = shared timing engine busy
 * uo_out[4] = shared timing timeout
 * uo_out[5] = shared timing error
 * uo_out[6] = processor reset active
 * uo_out[7] = reserved
 * uio[7:0] = shared GPIO interface
 */

`default_nettype none

module tt_um_protocol_emulator #(
    parameter [7:0] GPIO_OPEN_DRAIN_MASK = 8'h00
) (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    // Main and helper instruction-memory programming buses.
    wire main_prog_we, main_prog_clear;
    wire [7:0] main_prog_addr;
    wire [15:0] main_prog_data;

    wire helper_prog_we, helper_prog_clear;
    wire [7:0] helper_prog_addr;
    wire [15:0] helper_prog_data;

    wire cpu_reset;
    wire spi_miso;
    wire processor_reset = (~rst_n) | cpu_reset;

    spi_programmer u_spi_programmer (
        .clk(clk),
        .reset(~rst_n),
        .spi_cs_n(ui_in[1]),
        .spi_sck(ui_in[0]),
        .spi_mosi(ui_in[2]),
        .spi_miso(spi_miso),

        .prog_we(main_prog_we),
        .prog_addr(main_prog_addr),
        .prog_data(main_prog_data),
        .prog_clear(main_prog_clear),

        .helper_prog_we(helper_prog_we),
        .helper_prog_addr(helper_prog_addr),
        .helper_prog_data(helper_prog_data),
        .helper_prog_clear(helper_prog_clear),

        .cpu_reset(cpu_reset)
    );

    wire [7:0] pin_out_internal, pin_oe_internal;
    wire [7:0] pin_drive;
    wire [7:0] pin_drive_enable;
    wire main_halted, main_faulted;
    wire helper_halted, helper_faulted;
    wire timing_busy, timing_timeout, timing_error;
    wire [4:0] wave_level;
    wire wave_gpio_owned;

    processor_system u_processor_system (
        .clk(clk),
        .reset(processor_reset),

        .main_prog_we(main_prog_we),
        .main_prog_addr(main_prog_addr),
        .main_prog_data(main_prog_data),
        .main_prog_clear(main_prog_clear),

        .helper_prog_we(helper_prog_we),
        .helper_prog_addr(helper_prog_addr),
        .helper_prog_data(helper_prog_data),
        .helper_prog_clear(helper_prog_clear),

        .pin_in(uio_in),
        .pin_open_drain(GPIO_OPEN_DRAIN_MASK),
        .pin_out(pin_out_internal),
        .pin_oe(pin_oe_internal),
        .pin_drive(pin_drive),
        .pin_drive_enable(pin_drive_enable),

        .main_halted(main_halted),
        .main_faulted(main_faulted),
        .helper_halted(helper_halted),
        .helper_faulted(helper_faulted),

        .timing_busy(timing_busy),
        .timing_timeout(timing_timeout),
        .timing_error(timing_error),

        .wave_level(wave_level),
        .wave_gpio_owned(wave_gpio_owned)
    );

    // Status bit 1 reports that either core has reached HALT.
    // Fault status is sticky within each processor and ORed here.
    assign uo_out[0] = spi_miso;
    assign uo_out[1] = main_halted | helper_halted;
    assign uo_out[2] = main_faulted | helper_faulted;
    assign uo_out[3] = timing_busy;
    assign uo_out[4] = timing_timeout;
    assign uo_out[5] = timing_error;
    assign uo_out[6] = processor_reset;
    assign uo_out[7] = (^{pin_out_internal, pin_oe_internal, wave_level, wave_gpio_owned}) & 1'b0;

    assign uio_out = pin_drive;
    assign uio_oe  = pin_drive_enable;

    // Legacy status vectors are retained internally; the wrapper exports
    // the resolved drive vectors instead.
    // ena and ui_in[7:3] are intentionally unused.
endmodule

`default_nettype wire