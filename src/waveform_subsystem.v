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
    output wire        wave_gpio_owned,

    input wire wave_gen_req,
    output wire wave_gen_grant,
    output reg wave_gen_buffer_id
);

    // 1. FIFO STATE DEFINITIONS

    localparam [1:0] FREE    = 2'b00;
    localparam [1:0] FILLING = 2'b01;
    localparam [1:0] READY   = 2'b10;
    localparam [1:0] PLAYING = 2'b11;

    // Independent state registers for the two FIFOs.
    reg [1:0] fifo0_state;
    reg [1:0] fifo1_state;

    // 2. OWNERSHIP REGISTERS

    // Generation ownership.
    reg gen_owned;
    reg gen_buffer_id;

    // Playback ownership.
    reg player_has_buffer;
    reg playing_buffer_id;

    // Indicates that the initial allocation has happened.
    reg started;



    // 3. FIFO SIGNALS

    wire fifo0_wr_valid;
    wire fifo1_wr_valid;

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



    // 4. GENERATION BUFFER ALLOCATOR

    reg allocation_available;
    reg allocation_buffer_id;

    always @(*) begin

        allocation_available = 1'b0;
        allocation_buffer_id = 1'b0;

        // --------------------------------------------------------
        // Initial allocation:
        // Both FIFOs are FREE.
        // The upstream arbiter must allow only MAIN to request
        // this initial allocation.
        // FIFO 0 is always selected.
        // --------------------------------------------------------

        if (!started &&
            (fifo0_state == FREE) &&
            (fifo1_state == FREE)) begin

            allocation_available = 1'b1;
            allocation_buffer_id = 1'b0;

        end

        // --------------------------------------------------------
        // FIFO 0 PLAYING, FIFO 1 FREE.
        // Allocate FIFO 1.
        // --------------------------------------------------------

        else if ((fifo0_state == PLAYING) &&
                 (fifo1_state == FREE)) begin

            allocation_available = 1'b1;
            allocation_buffer_id = 1'b1;

        end

        // --------------------------------------------------------
        // FIFO 1 PLAYING, FIFO 0 FREE.
        // Allocate FIFO 0.
        // --------------------------------------------------------

        else if ((fifo1_state == PLAYING) &&
                 (fifo0_state == FREE)) begin

            allocation_available = 1'b1;
            allocation_buffer_id = 1'b0;

        end

    end

    // Allocation is accepted only when the producer requests it.
    // Do not allocate on the cycle in which playback completes.
    assign wave_gen_grant =
        wave_gen_req &&
        allocation_available &&
        !gen_owned &&
        !wave_done;

    // The selected FIFO ID accompanies the grant.
    assign wave_gen_buffer_id = allocation_buffer_id;

    wire gen_fire = wave_gen_req && wave_gen_grant;



    // 5. FIFO WRITE ROUTING

    // Only the currently owned FILLING FIFO receives writes.
    assign fifo0_wr_valid =
        wave_wr_valid &&
        gen_owned &&
        (gen_buffer_id == 1'b0);

    assign fifo1_wr_valid =
        wave_wr_valid &&
        gen_owned &&
        (gen_buffer_id == 1'b1);

    // Producer sees ready from its allocated FIFO.
    assign wave_wr_ready =
        gen_owned &&
        ((gen_buffer_id == 1'b0) ?
            fifo0_wr_ready : fifo1_wr_ready);

    // Actual accepted write.
    wire gen_write_fire = wave_wr_valid && wave_wr_ready;

    // 6. FIFO 0 INSTANCE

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


    // 7. FIFO 1 INSTANCE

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

    //commit gate
   
    // Commit is permitted if:
    //   a) The generation producer owns a FIFO.
    //   b) The FIFO already contains data OR a final write is
    //      being accepted in the same cycle.
    //
    // This supports simultaneous final write + commit.

    wire gen_buffer_nonempty =
        gen_owned &&
        ((gen_buffer_id == 1'b0) ?
            (fifo0_level != 0) : (fifo1_level != 0));

    assign wave_commit_ready =
        gen_owned &&
        (gen_buffer_nonempty || gen_write_fire);

    wire commit_fire = wave_commit && wave_commit_ready;


    // 9. PLAYBACK BUFFER SELECTION

    reg tx_candidate_valid;
    reg tx_candidate_id;

    always @(*) begin

        tx_candidate_valid = 1'b0;
        tx_candidate_id = 1'b0;

        // Only search for a new playback buffer when the player
        // does not currently own one.
        if (!player_has_buffer) begin

            if (fifo0_state == READY) begin

                tx_candidate_valid = 1'b1;
                tx_candidate_id = 1'b0;

            end

            else if (fifo1_state == READY) begin

                tx_candidate_valid = 1'b1;
                tx_candidate_id = 1'b1;

            end

        end

    end

    wire player_commit_ready;

    // Player accepts the selected READY FIFO.
    wire tx_grant =
        tx_candidate_valid &&
        player_commit_ready;


    // 10. PLAYER FIFO READ MUX

    wire player_fifo_valid;
    wire player_fifo_ready;
    wire [31:0] player_fifo_data;

    // Before acquisition, select the READY candidate.
    // After acquisition, select the registered PLAYING FIFO.
    wire player_read_buffer_id =
        player_has_buffer ?
            playing_buffer_id : tx_candidate_id;

    assign player_fifo_valid =
        (player_read_buffer_id == 1'b0) ?
            fifo0_rd_valid : fifo1_rd_valid;

    assign player_fifo_data =
        (player_read_buffer_id == 1'b0) ?
            fifo0_rd_data : fifo1_rd_data;

    // Only the FIFO owned by the player can be popped.
    assign fifo0_rd_ready =
        player_has_buffer &&
        player_fifo_ready &&
        (playing_buffer_id == 1'b0);

    assign fifo1_rd_ready =
        player_has_buffer &&
        player_fifo_ready &&
        (playing_buffer_id == 1'b1);


    
    // 11. WAVEFORM PLAYER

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

    // 12. FIFO 0 STATE MACHINE

    always @(posedge clk) begin

        if (reset) begin

            fifo0_state <= FREE;

        end
        else begin

            case (fifo0_state)

                FREE: begin

                    if (gen_fire &&
                        (allocation_buffer_id == 1'b0)) begin

                        fifo0_state <= FILLING;

                    end

                end

                FILLING: begin

                    if (commit_fire &&
                        (gen_buffer_id == 1'b0)) begin

                        fifo0_state <= READY;

                    end

                end

                READY: begin

                    if (tx_grant &&
                        (tx_candidate_id == 1'b0)) begin

                        fifo0_state <= PLAYING;

                    end

                end

                PLAYING: begin

                    if (wave_done) begin

                        fifo0_state <= FREE;

                    end

                end

                default: begin

                    fifo0_state <= FREE;

                end

            endcase

        end

    end

    // 13. FIFO 1 STATE MACHINE

    always @(posedge clk) begin

        if (reset) begin

            fifo1_state <= FREE;

        end
        else begin

            case (fifo1_state)

                FREE: begin

                    if (gen_fire &&
                        (allocation_buffer_id == 1'b1)) begin

                        fifo1_state <= FILLING;

                    end

                end

                FILLING: begin

                    if (commit_fire &&
                        (gen_buffer_id == 1'b1)) begin

                        fifo1_state <= READY;

                    end

                end

                READY: begin

                    if (tx_grant &&
                        (tx_candidate_id == 1'b1)) begin

                        fifo1_state <= PLAYING;

                    end

                end

                PLAYING: begin

                    if (wave_done) begin

                        fifo1_state <= FREE;

                    end

                end

                default: begin

                    fifo1_state <= FREE;

                end

            endcase

        end

    end

    // 14. GENERATION OWNERSHIP REGISTER

    always @(posedge clk) begin

        if (reset) begin

            gen_owned     <= 1'b0;
            gen_buffer_id <= 1'b0;
            started       <= 1'b0;

        end
        else begin

            // Acquire the allocated FIFO.
            if (gen_fire) begin

                gen_owned     <= 1'b1;
                gen_buffer_id <= allocation_buffer_id;
                started       <= 1'b1;

            end

            // Release ownership only after accepted commit.
            if (commit_fire) begin

                gen_owned <= 1'b0;

            end

        end

    end

    // 15. PLAYBACK OWNERSHIP REGISTER

    always @(posedge clk) begin

        if (reset) begin

            player_has_buffer <= 1'b0;
            playing_buffer_id <= 1'b0;

        end
        else begin

            // Acquire READY FIFO for playback.
            if (tx_grant) begin

                player_has_buffer <= 1'b1;
                playing_buffer_id <= tx_candidate_id;

            end

            // Release the FIFO after playback completion.
            if (wave_done) begin

                player_has_buffer <= 1'b0;

            end

        end

    end


    // 16. GENERATION FIFO LEVEL

    // Preserve the original wave_level meaning:
    // report the level of the currently FILLING FIFO.

    assign wave_level =
        !gen_owned ?
            {FIFO_COUNT_WIDTH{1'b0}} :

        (gen_buffer_id == 1'b0) ?
            fifo0_level : fifo1_level;

endmodule