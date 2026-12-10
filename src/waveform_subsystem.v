// Double-buffered waveform subsystem.
//
// External interface intentionally matches the original waveform_subsystem:
// execution_stage can continue to use wave_wr_valid/data and wave_commit.
//
// Buffer ownership:
//   FREE -> FILLING -> READY -> PLAYING -> FREE
//
// FIFO 0 and FIFO 1 are independent instances of the same waveform_fifo RTL.
// The generation side writes only the manager-granted FILLING buffer.
// The waveform_player reads only the manager-granted READY/PLAYING buffer.
//
// Reset is active HIGH at this module boundary. The FIFO, player, and
// waveform_buffer_manager receive the corresponding reset polarity.
module waveform_subsystem #(
    parameter integer FIFO_DEPTH       = 16,
    parameter integer FIFO_PTR_WIDTH   =
        (FIFO_DEPTH <= 2) ? 1 : $clog2(FIFO_DEPTH),
    parameter integer FIFO_COUNT_WIDTH = $clog2(FIFO_DEPTH + 1)
) (
    input  wire        clk,
    input  wire        reset,

    // Producer interface from execution_stage.
    input  wire        wave_wr_valid,
    output wire        wave_wr_ready,
    input  wire [31:0] wave_wr_data,

    // Commit seals the currently filling buffer.
    input  wire        wave_commit,
    output wire        wave_commit_ready,

    // Player status.
    output wire        wave_busy,
    output wire        wave_done,
    output wire [FIFO_COUNT_WIDTH-1:0] wave_level,

    // Synchronous GPIO update interface.
    output wire        wave_gpio_write,
    output wire [7:0]  wave_gpio_mask,
    output wire [7:0]  wave_gpio_value,

    // High while the player owns the GPIO waveform output.
    output wire        wave_gpio_owned
);

    // ------------------------------------------------------------------
    // Buffer manager
    // ------------------------------------------------------------------
    wire        gen_available;
    wire        gen_grant;
    wire [0:0]  gen_candidate_id;

    wire        tx_available;
    wire        tx_grant;
    wire [0:0]  tx_candidate_id;

    reg         gen_owned;
    reg  [0:0]  gen_owned_id;
    reg  [0:0]  playing_buffer_id;
    reg         player_has_buffer;

    wire [3:0]  buffer_states;

    wire        generation_done;
    wire        transmission_done;

    // Request a FREE buffer only when the producer has a write to perform
    // and does not already own a buffer.
    wire gen_requested = wave_wr_valid && !gen_owned;

    // The player's commit_ready is asserted only when it is idle and the
    // selected READY FIFO contains data. That condition drives tx request.
    wire player_commit_ready;
    wire tx_requested = tx_available && player_commit_ready;

    waveform_buffer_manager #(
        .BUFFER_COUNT    (2),
        .BUFFER_ID_WIDTH (1)
    ) u_buffer_manager (
        .clk                         (clk),
        .rst                         (reset),

        .gen_requested               (gen_requested),
        .gen_available               (gen_available),
        .gen_ready                   (gen_grant),
        .gen_buffer_id               (gen_candidate_id),
        .generation_done             (generation_done),
        .generation_done_buffer_id   (gen_owned_id),

        .tx_requested                (tx_requested),
        .tx_available                (tx_available),
        .tx_ready                    (tx_grant),
        .tx_buffer_id                (tx_candidate_id),
        .transmission_done           (transmission_done),
        .transmission_done_buffer_id (playing_buffer_id),

        .buffer_states               (buffer_states)
    );

    // Retain the generation buffer ID for the entire FILLING interval.
    // On the first write, gen_grant and wave_wr_ready can be asserted
    // combinationally, so the write and acquisition occur on the same edge.
    wire [0:0] active_gen_id = gen_owned ? gen_owned_id : gen_candidate_id;
    wire       gen_can_write = gen_owned || gen_grant;

    // ------------------------------------------------------------------
    // Two waveform FIFOs
    // ------------------------------------------------------------------
    wire fifo0_wr_ready;
    wire fifo1_wr_ready;
    wire fifo0_rd_valid;
    wire fifo1_rd_valid;
    wire fifo0_rd_ready;
    wire fifo1_rd_ready;
    wire [31:0] fifo0_rd_data;
    wire [31:0] fifo1_rd_data;
    wire [FIFO_COUNT_WIDTH-1:0] fifo0_level;
    wire [FIFO_COUNT_WIDTH-1:0] fifo1_level;

    wire fifo0_wr_valid = wave_wr_valid && gen_can_write &&
                          (active_gen_id == 1'b0);
    wire fifo1_wr_valid = wave_wr_valid && gen_can_write &&
                          (active_gen_id == 1'b1);

    assign wave_wr_ready =
        gen_can_write &&
        ((active_gen_id == 1'b0) ? fifo0_wr_ready : fifo1_wr_ready);

    waveform_fifo #(
        .DATA_WIDTH  (32),
        .DEPTH       (FIFO_DEPTH),
        .PTR_WIDTH   (FIFO_PTR_WIDTH),
        .COUNT_WIDTH (FIFO_COUNT_WIDTH)
    ) u_wave_fifo0 (
        .clk       (clk),
        .rst_n     (~reset),
        .wr_valid  (fifo0_wr_valid),
        .wr_ready  (fifo0_wr_ready),
        .wr_data   (wave_wr_data),
        .wr_lock   (1'b0),
        .rd_valid  (fifo0_rd_valid),
        .rd_ready  (fifo0_rd_ready),
        .rd_data   (fifo0_rd_data),
        .level     (fifo0_level)
    );

    waveform_fifo #(
        .DATA_WIDTH  (32),
        .DEPTH       (FIFO_DEPTH),
        .PTR_WIDTH   (FIFO_PTR_WIDTH),
        .COUNT_WIDTH (FIFO_COUNT_WIDTH)
    ) u_wave_fifo1 (
        .clk       (clk),
        .rst_n     (~reset),
        .wr_valid  (fifo1_wr_valid),
        .wr_ready  (fifo1_wr_ready),
        .wr_data   (wave_wr_data),
        .wr_lock   (1'b0),
        .rd_valid  (fifo1_rd_valid),
        .rd_ready  (fifo1_rd_ready),
        .rd_data   (fifo1_rd_data),
        .level     (fifo1_level)
    );

    // Report the fill level of the buffer currently owned by generation.
    // This preserves the original wave_level meaning for the producer side.
    assign wave_level = !gen_owned
                      ? {FIFO_COUNT_WIDTH{1'b0}}
                      : ((gen_owned_id == 1'b0) ? fifo0_level : fifo1_level);

    // ------------------------------------------------------------------
    // Player read-path mux
    // ------------------------------------------------------------------
    wire        player_fifo_valid;
    wire        player_fifo_ready;
    wire [31:0] player_fifo_data;

    // Before a playback grant, inspect the manager's READY candidate so
    // the player can assert commit_ready. After the grant edge, use the
    // registered playing_buffer_id for the entire playback interval.
    //
    // Do NOT use wave_gpio_owned here: the player's buffer_locked output
    // asserts combinationally in the commit-acceptance cycle. Feeding that
    // signal back into this mux would create a combinational loop through
    // tx_grant -> buffer_locked -> FIFO mux -> commit_ready -> tx_grant.
    wire [0:0] player_read_buffer_id =
        player_has_buffer ? playing_buffer_id : tx_candidate_id;

    assign player_fifo_valid =
        (player_read_buffer_id == 1'b0) ? fifo0_rd_valid : fifo1_rd_valid;

    assign player_fifo_data =
        (player_read_buffer_id == 1'b0) ? fifo0_rd_data : fifo1_rd_data;

    // Only the FIFO that has been granted to the player can be popped.
    assign fifo0_rd_ready =
        player_fifo_ready && (playing_buffer_id == 1'b0);
    assign fifo1_rd_ready =
        player_fifo_ready && (playing_buffer_id == 1'b1);

    waveform_player u_waveform_player (
        .clk             (clk),
        .rst_n           (~reset),

        .wave_commit     (tx_grant),
        .commit_ready    (player_commit_ready),
        .buffer_locked   (wave_gpio_owned),

        .fifo_valid      (player_fifo_valid),
        .fifo_ready      (player_fifo_ready),
        .fifo_data       (player_fifo_data),

        .gpio_write      (wave_gpio_write),
        .gpio_mask       (wave_gpio_mask),
        .gpio_value      (wave_gpio_value),

        .busy            (wave_busy),
        .done            (wave_done)
    );

    // Commit is accepted when the current generation buffer is owned and
    // non-empty. It changes FILLING -> READY; it does not wait for playback.
    wire gen_buffer_nonempty =
        gen_owned &&
        ((gen_owned_id == 1'b0) ? (fifo0_level != 0) : (fifo1_level != 0));

    assign wave_commit_ready = gen_buffer_nonempty;
    assign generation_done = wave_commit && wave_commit_ready;

    // Player completion releases the PLAYING buffer back to FREE.
    assign transmission_done = wave_done;

    // ------------------------------------------------------------------
    // Ownership ID bookkeeping
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (reset) begin
            gen_owned         <= 1'b0;
            gen_owned_id      <= 1'b0;
            playing_buffer_id <= 1'b0;
            player_has_buffer <= 1'b0;
        end else begin
            if (gen_grant) begin
                gen_owned    <= 1'b1;
                gen_owned_id <= gen_candidate_id;
            end

            if (generation_done)
                gen_owned <= 1'b0;

            if (tx_grant) begin
                playing_buffer_id <= tx_candidate_id;
                player_has_buffer <= 1'b1;
            end

            if (wave_done)
                player_has_buffer <= 1'b0;
        end
    end

endmodule
