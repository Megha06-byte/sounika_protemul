
`default_nettype none

// Tiny Tapeout top-level wrapper for the single-processor Protocol Emulator.
//
// Top-level processor module: processor
//
// SPI interface:
//   ui_in[0]  : SPI SCK
//   ui_in[1]  : SPI CS_N
//   ui_in[2]  : SPI MOSI
//   uo_out[0] : SPI MISO
//
// GPIO interface:
//   uio_in    : GPIO input samples
//   uio_out   : GPIO output drive values
//   uio_oe    : GPIO output-enable signals
//
// Status mapping:
//   uo_out[1] : processor_busy
//   uo_out[2] : processor_halted
//   uo_out[3] : descriptor_error
//   uo_out[4] : timing_busy
//   uo_out[5] : timing_timeout
//   uo_out[6] : sampling_busy
//   uo_out[7] : waveform_busy
//
// Architecture:
//   - CPU prepares tasks independently of waveform playback.
//   - Completed waveform tasks are queued using COMMIT markers.
//   - Playback is serialized, one complete task at a time.
//   - Commit FIFO tracks task playback order.

module tt_um_protocol_emulator #(
    parameter [7:0] GPIO_OPEN_DRAIN_MASK = 8'h00,

    // Waveform DATA/COMMIT FIFO capacity.
    parameter integer WAVE_FIFO_DEPTH = 256,

    // Ordered task-commit queue capacity.
    parameter integer WAVE_COMMIT_DEPTH = 8,

    // Each player must hold one complete maximum-size task.
    parameter integer PLAYER_FIFO_DEPTH = 256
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

    // ------------------------------------------------------------
    // SPI
    // ------------------------------------------------------------

    wire spi_miso;

    // ------------------------------------------------------------
    // GPIO / pin controller
    // ------------------------------------------------------------

    wire [7:0] pin_out;
    wire [7:0] pin_oe;
    wire [7:0] pin_drive;
    wire [7:0] pin_drive_enable;

    // ------------------------------------------------------------
    // Processor status
    // ------------------------------------------------------------

    wire processor_busy;
    wire processor_halted;
    wire descriptor_error;

    // ------------------------------------------------------------
    // Timing engine status
    // ------------------------------------------------------------

    wire timing_busy;
    wire timing_timeout;
    wire timing_error;

    // ------------------------------------------------------------
    // Sampling engine status
    // ------------------------------------------------------------

    wire sampling_busy;
    wire sampling_done;
    wire sampling_overflow;
    wire sampling_error;

    // ------------------------------------------------------------
    // Waveform playback / queue status
    // ------------------------------------------------------------

    wire waveform_busy;
    wire waveform_done;
    wire [9:0] waveform_level;
    wire [7:0] waveform_active_task_id;

    // Task scheduler status
    wire [3:0] task_queue_occupancy;

    // ena is part of the Tiny Tapeout interface.
    // The processor core currently has no separate enable input.
    wire _unused_ena = ena;

    // ------------------------------------------------------------
    // Processor instance
    // ------------------------------------------------------------

    processor #(
        .GPIO_OPEN_DRAIN_MASK (GPIO_OPEN_DRAIN_MASK),
        .WAVE_FIFO_DEPTH      (WAVE_FIFO_DEPTH),
        .WAVE_COMMIT_DEPTH    (WAVE_COMMIT_DEPTH),
        .PLAYER_FIFO_DEPTH    (PLAYER_FIFO_DEPTH)
    ) u_processor (
        .clk                     (clk),
        .reset                   (~rst_n),

        // SPI programmer
        .spi_cs_n                (ui_in[1]),
        .spi_sck                 (ui_in[0]),
        .spi_mosi                (ui_in[2]),
        .spi_miso                (spi_miso),

        // GPIO
        .pin_in                  (uio_in),
        .pin_out                 (pin_out),
        .pin_oe                  (pin_oe),
        .pin_drive               (pin_drive),
        .pin_drive_enable        (pin_drive_enable),

        // Processor status
        .processor_busy          (processor_busy),
        .processor_halted        (processor_halted),
        .descriptor_error        (descriptor_error),

        // Timing engine
        .timing_busy             (timing_busy),
        .timing_timeout          (timing_timeout),
        .timing_error            (timing_error),

        // Sampling engine
        .sampling_busy           (sampling_busy),
        .sampling_done           (sampling_done),
        .sampling_overflow       (sampling_overflow),
        .sampling_error          (sampling_error),

        // Waveform subsystem
        .waveform_busy           (waveform_busy),
        .waveform_done           (waveform_done),
        .waveform_level          (waveform_level),
        .waveform_active_task_id (waveform_active_task_id),

        // Task scheduler
        .task_queue_occupancy    (task_queue_occupancy)
    );

    // ------------------------------------------------------------
    // Tiny Tapeout output mapping
    // ------------------------------------------------------------

    // SPI MISO
    assign uo_out[0] = spi_miso;

    // Processor and peripheral status
    assign uo_out[1] = processor_busy;
    assign uo_out[2] = processor_halted;
    assign uo_out[3] = descriptor_error;
    assign uo_out[4] = timing_busy;
    assign uo_out[5] = timing_timeout;
    assign uo_out[6] = sampling_busy;
    assign uo_out[7] = waveform_busy;

    // Resolved GPIO drive interface
    assign uio_out = pin_drive;
    assign uio_oe  = pin_drive_enable;

endmodule

`default_nettype wire