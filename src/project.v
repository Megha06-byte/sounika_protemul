/*
 * Copyright (c) 2024 Your Name
 * SPDX-License-Identifier: Apache-2.0
 *
 * Tiny Tapeout top-level wrapper for the Protocol Emulator.
 *
 * External pin assignment:
 *   ui_in[0]  : SPI programmer SCK
 *   ui_in[1]  : SPI programmer CS_N
 *   ui_in[2]  : SPI programmer MOSI
 *   uo_out[0] : SPI programmer MISO
 *   uo_out[1] : processor HALTED status
 *   uo_out[2] : processor FAULTED status
 *   uo_out[3] : timing engine BUSY status
 *   uo_out[4] : timing engine TIMEOUT status
 *   uo_out[5] : timing engine ERROR status
 *   uo_out[6] : processor reset status (active high)
 *   uo_out[7] : reserved, driven low
 *   uio[7:0]  : processor GPIO interface
 */

`default_nettype none

module tt_um_protocol_emulator #(
    // Set a bit to 1 for GPIO pins that are used as open-drain signals
    // (for example, I2C SCL/SDA). Leave as 0 for push-pull GPIO.
    // Choose the mask only after fixing the firmware-to-GPIO pin assignment.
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

    // ----------------------------------------------------------------
    // SPI programmer <-> processor instruction-memory programming bus
    // ----------------------------------------------------------------
    wire        prog_we;
    wire [7:0]  prog_addr;
    wire [15:0] prog_data;
    wire        prog_clear;
    wire        cpu_reset;
    wire        spi_miso;

    // ----------------------------------------------------------------
    // Processor GPIO and status signals
    // ----------------------------------------------------------------
    wire [7:0] pin_drive;
    wire [7:0] pin_drive_enable;

    wire halted;
    wire faulted;
    wire timing_busy;
    wire timing_timeout;
    wire timing_error;

    // The processor's pin controller synchronizes these external inputs.
    // uio_in remains connected even when a GPIO is configured as an output;
    // the processor decides whether and how to sample the returned pad value.
    wire [7:0] pin_in = uio_in;

    // ----------------------------------------------------------------
    // On-chip SPI programming slave
    // ----------------------------------------------------------------
    // This is the receive-only SPI slave used to load instruction memory.
    // It is distinct from the SPI master waveform capability implemented
    // by processor programs through the waveform TX datapath.
    spi_programmer u_spi_programmer (
        .clk        (clk),
        .reset      (~rst_n),

        .spi_cs_n   (ui_in[1]),
        .spi_sck    (ui_in[0]),
        .spi_mosi   (ui_in[2]),
        .spi_miso   (spi_miso),

        .prog_we    (prog_we),
        .prog_addr  (prog_addr),
        .prog_data  (prog_data),
        .prog_clear (prog_clear),
        .cpu_reset  (cpu_reset)
    );

    // ----------------------------------------------------------------
    // Main processor
    // ----------------------------------------------------------------
    // External reset is active-low. spi_programmer.cpu_reset is active-high
    // and holds the CPU in reset until the host sends CMD_FINISH.
    wire processor_reset = (~rst_n) | cpu_reset;

    processor u_processor (
        .clk                (clk),
        .reset              (processor_reset),

        .prog_we            (prog_we),
        .prog_addr          (prog_addr),
        .prog_data          (prog_data),
        .prog_clear         (prog_clear),

        .pin_in             (pin_in),
        .pin_open_drain     (GPIO_OPEN_DRAIN_MASK),

        // Physical pad drive signals are the final outputs of the pin
        // controller, including open-drain high-impedance behaviour.
        .pin_out            (),
        .pin_oe             (),
        .pin_drive          (pin_drive),
        .pin_drive_enable   (pin_drive_enable),

        .halted             (halted),
        .faulted            (faulted),
        .timing_busy        (timing_busy),
        .timing_timeout     (timing_timeout),
        .timing_error       (timing_error)
    );

    // ----------------------------------------------------------------
    // Tiny Tapeout output mapping
    // ----------------------------------------------------------------
    assign uo_out[0] = spi_miso;
    assign uo_out[1] = halted;
    assign uo_out[2] = faulted;
    assign uo_out[3] = timing_busy;
    assign uo_out[4] = timing_timeout;
    assign uo_out[5] = timing_error;
    assign uo_out[6] = processor_reset;
    assign uo_out[7] = 1'b0;

    // Tiny Tapeout bidirectional GPIO convention:
    //   uio_oe[i] = 1 -> actively drive pad i
    //   uio_oe[i] = 0 -> leave pad i high impedance
    // For an open-drain pin, pin_controller deasserts pin_drive_enable when
    // the logical output is 1, thereby releasing the line for its pull-up.
    assign uio_out = pin_drive;
    assign uio_oe  = pin_drive_enable;

    // ena and ui_in[7:3] are intentionally unused in this pin allocation.
    // ena is not used as a reset: changing it must not erase processor state.

endmodule

`default_nettype wire
