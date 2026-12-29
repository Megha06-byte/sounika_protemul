
`default_nettype none

module waveform_subsystem #(
    parameter integer FIFO_DEPTH = 16,
    parameter integer FIFO_PTR_WIDTH =
        (FIFO_DEPTH <= 2) ? 1 : $clog2(FIFO_DEPTH),
    parameter integer FIFO_COUNT_WIDTH = $clog2(FIFO_DEPTH + 1),
    parameter integer COMMIT_DEPTH = 8
)(
    input wire clk,
    input wire reset,

    // From waveform_write
    input wire        wave_wr_valid,
    output wire       wave_wr_ready,
    input wire [40:0] wave_wr_data,

    // Playback status
    output wire wave_busy,
    output wire wave_done,
    output wire [7:0] wave_active_task_id,
    output wire [FIFO_COUNT_WIDTH-1:0] wave_level,

    // GPIO
    output wire wave_gpio_write,
    output wire [7:0] wave_gpio_mask,
    output wire [7:0] wave_gpio_value
);

    // Waveform FIFO read-side signals
    wire data_valid;
    wire data_ready;
    wire [40:0] data_head;

    // Commit FIFO signals
    wire playback_enable;
    wire commit_full;
    wire commit_empty;

    // ------------------------------------------------
    // Waveform FIFO
    // ------------------------------------------------

    waveform_fifo #(
        .DATA_WIDTH(41),
        .DEPTH(FIFO_DEPTH),
        .PTR_WIDTH(FIFO_PTR_WIDTH),
        .COUNT_WIDTH(FIFO_COUNT_WIDTH)
    ) u_data_fifo (
        .clk(clk),
        .rst_n(~reset),

        .wr_valid(wave_wr_valid),
        .wr_ready(wave_wr_ready),
        .wr_data(wave_wr_data),

        .rd_valid(data_valid),
        .rd_ready(data_ready),
        .rd_data(data_head),

        .level(wave_level)
    );

    // ------------------------------------------------
    // Commit FIFO
    // ------------------------------------------------

    commit_fifo #(
        .TASK_ID_WIDTH(8),
        .DEPTH(COMMIT_DEPTH)
    ) u_commit_fifo (
        .clk(clk),
        .rst(reset),

        // Observe actual waveform FIFO writes
        .fifo_data(wave_wr_data),
        .fifo_valid(wave_wr_valid),
        .fifo_ready(wave_wr_ready),

        // Observe waveform FIFO head
        .waveform_head_data(data_head),
        .waveform_head_valid(data_valid),

        .playback_done(wave_done),

        .playback_enable(playback_enable),

        .commit_full(commit_full),
        .commit_empty(commit_empty)
    );

    // ------------------------------------------------
    // Waveform Player
    // ------------------------------------------------

    waveform_player u_player (
        .clk(clk),
        .rst_n(~reset),

        .fifo_valid(data_valid),
        .fifo_ready(data_ready),
        .fifo_data(data_head),

        .playback_enable(playback_enable),

        .gpio_write(wave_gpio_write),
        .gpio_mask(wave_gpio_mask),
        .gpio_value(wave_gpio_value),

        .busy(wave_busy),
        .done(wave_done),
        .active_task_id(wave_active_task_id)
    );

endmodule

`default_nettype wire
