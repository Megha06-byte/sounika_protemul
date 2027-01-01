`default_nettype none

// -----------------------------------------------------------------------------
// player
// -----------------------------------------------------------------------------
// One independently scheduled waveform player.
//
// Responsibilities:
//   1. Accept one task allocation from pin_dispatcher.
//   2. Latch task_id, absolute start_time and GPIO ownership mask.
//   3. Buffer DATA payloads in a private 32-bit FIFO.
//   4. Treat COMMIT as a control event; it is not stored in the FIFO.
//   5. Wait until current_timestamp reaches start_time.
//   6. Replay exactly the buffered DATA count with cycle-accurate durations.
//   7. Release GPIO ownership and pulse task_done after the final duration.
//
// The external write interface remains 41 bits:
//   [40]    entry_type (DATA=0, COMMIT=1)
//   [39:32] task_id
//   [31:16] duration
//   [15:8]  GPIO value
//   [7:0]   GPIO mask
//
// Only DATA payload [31:0] is stored in the player FIFO/SRAM.
// -----------------------------------------------------------------------------

module player #(
    parameter integer NUM_PINS       = 8,
    parameter integer TASK_ID_WIDTH  = 8,
    parameter integer DATA_WIDTH     = 41,
    parameter integer FIFO_DEPTH     = 32,
    parameter integer PTR_WIDTH      = (FIFO_DEPTH <= 2) ? 1 : $clog2(FIFO_DEPTH),
    parameter integer COUNT_WIDTH    = $clog2(FIFO_DEPTH + 1)
) (
    input  wire clk,
    input  wire rst,

    input  wire task_start_valid,
    input  wire [TASK_ID_WIDTH-1:0] task_id,
    input  wire [31:0] task_start_time,
    input  wire [NUM_PINS-1:0] task_pin_mask,

    input  wire [31:0] current_timestamp,

    input  wire fifo_wr_valid,
    output wire fifo_wr_ready,
    input  wire [DATA_WIDTH-1:0] fifo_wr_data,

    output wire player_available,
    output wire busy,
    output wire [NUM_PINS-1:0] gpio_active,

    output wire gpio_write,
    output wire [NUM_PINS-1:0] gpio_mask,
    output wire [NUM_PINS-1:0] gpio_value,

    output reg task_done,

    output reg protocol_error,
    output wire [COUNT_WIDTH-1:0] fifo_level
);

    localparam ENTRY_COMMIT = 1'b1;
    localparam PLAYER_WORD_WIDTH = 32;

    localparam STATE_IDLE       = 2'd0;
    localparam STATE_WAIT_START = 2'd1;
    localparam STATE_PLAY       = 2'd2;

    reg [1:0] state;

    // Task metadata / GPIO reservation.
    reg allocated;
    reg task_loaded;

    reg [TASK_ID_WIDTH-1:0] active_task_id;
    reg [31:0] active_start_time;
    reg [NUM_PINS-1:0] active_pin_mask;

    // FIFO pointers and occupancy.
    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    // FIFO head output and validity. Only the 32-bit DATA payload is stored.
    wire [PLAYER_WORD_WIDTH-1:0] fifo_head;
    reg head_valid;

    // Playback timing and task-level DATA accounting.
    reg [15:0] remaining_cycles;
    reg [COUNT_WIDTH-1:0] task_data_count;
    reg [COUNT_WIDTH-1:0] playback_remaining;

    wire fifo_accept;
    wire data_push;
    wire commit_accept;
    wire fifo_pop;
    wire issue_read;
    wire task_finish;

    wire time_reached;
    wire [NUM_PINS-1:0] head_entry_mask;

    // -------------------------------------------------------------------------
    // Status and task allocation
    // -------------------------------------------------------------------------

    assign player_available = !allocated;
    assign busy             = allocated;

    assign gpio_active =
        allocated ? active_pin_mask : {NUM_PINS{1'b0}};

    assign time_reached =
        ((current_timestamp - active_start_time) < 32'h8000_0000);

    // -------------------------------------------------------------------------
    // FIFO write interface
    // -------------------------------------------------------------------------

    // DATA consumes FIFO capacity; COMMIT is a control-only handshake and
    // must still be accepted when all DATA slots are occupied.
    assign fifo_wr_ready =
        allocated &&
        !task_loaded &&
        ((count < (FIFO_DEPTH - 1)) ||
         (fifo_wr_valid && (fifo_wr_data[40] == ENTRY_COMMIT)));

    assign fifo_accept  = fifo_wr_valid && fifo_wr_ready;
    assign data_push    = fifo_accept && (fifo_wr_data[40] != ENTRY_COMMIT);
    assign commit_accept = fifo_accept && (fifo_wr_data[40] == ENTRY_COMMIT);

    // -------------------------------------------------------------------------
    // FIFO read interface / SRAM prefetch
    // -------------------------------------------------------------------------

    // Only DATA entries are present in this FIFO. COMMIT is represented by
    // task_loaded plus playback_remaining, so every FIFO pop is a DATA pop.
    assign fifo_pop =
        (state == STATE_PLAY) &&
        task_loaded &&
        head_valid &&
        (playback_remaining != 0) &&
        (remaining_cycles == 16'd0);

    // Fetch the next DATA word when the head is empty, or replace the head
    // on the same edge that the current DATA word is consumed.
    assign issue_read =
        (state == STATE_PLAY) &&
        task_loaded &&
        (count != 0) &&
        (!head_valid || fifo_pop) &&
        (!fifo_pop || (count > 1));

    // Completion occurs only after the last DATA word's duration has elapsed.
    // This also handles an empty task (COMMIT with zero DATA entries).
    assign task_finish =
        (state == STATE_PLAY) &&
        task_loaded &&
        (playback_remaining == 0) &&
        (count == 0) &&
        !head_valid &&
        (remaining_cycles == 16'd0);

    assign head_entry_mask = fifo_head[7:0] & active_pin_mask;

    assign gpio_write = fifo_pop && (|head_entry_mask);

    assign gpio_mask  = head_entry_mask;
    assign gpio_value = fifo_head[15:8];

    // Preserve the original externally visible occupancy convention: the
    // accepted COMMIT contributes one logical FIFO entry until task completion.
    assign fifo_level = count + task_loaded;

    // -------------------------------------------------------------------------
    // Pointer increment
    // -------------------------------------------------------------------------

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == FIFO_DEPTH-1)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = ptr + 1'b1;
        end
    endfunction

    // -------------------------------------------------------------------------
    // Register-based FIFO storage by default
    // -------------------------------------------------------------------------

`ifdef USE_IHP_SRAM

    initial begin
        if (FIFO_DEPTH < 1 || FIFO_DEPTH > 256)
            $error("IHP SRAM player FIFO requires depth between 1 and 256");
        if (DATA_WIDTH != 41)
            $error("Player external FIFO interface requires DATA_WIDTH=41");
    end

    wire [15:0] sram_q0;
    wire [15:0] sram_q1;

    // The player SRAM stores only DATA payload [31:0].
    // COMMIT and task_id are consumed/checked on the external interface.
    // Preparation writes and playback reads remain mutually exclusive.
    wire sram_men = data_push || issue_read;
    wire sram_wen = data_push;
    wire sram_ren = issue_read;

    wire [7:0] sram_addr = issue_read ? rd_ptr : wr_ptr;

    localparam [15:0] SRAM_BM = 16'hFFFF;

    // DATA bits [15:0]: GPIO value and mask.
    RM_IHPSG13_1P_256x16_c2_bm_bist u_player_sram0 (
        .A_CLK       (clk),
        .A_MEN       (sram_men),
        .A_WEN       (sram_wen),
        .A_REN       (sram_ren),
        .A_ADDR      (sram_addr),
        .A_DIN       (fifo_wr_data[15:0]),
        .A_DLY       (1'b1),
        .A_DOUT      (sram_q0),
        .A_BM        (SRAM_BM),
        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'b0),
        .A_BIST_DIN  (16'b0),
        .A_BIST_BM   (16'b0)
    );

    // DATA bits [31:16]: duration.
    RM_IHPSG13_1P_256x16_c2_bm_bist u_player_sram1 (
        .A_CLK       (clk),
        .A_MEN       (sram_men),
        .A_WEN       (sram_wen),
        .A_REN       (sram_ren),
        .A_ADDR      (sram_addr),
        .A_DIN       (fifo_wr_data[31:16]),
        .A_DLY       (1'b1),
        .A_DOUT      (sram_q1),
        .A_BM        (SRAM_BM),
        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'b0),
        .A_BIST_DIN  (16'b0),
        .A_BIST_BM   (16'b0)
    );

    assign fifo_head = {sram_q1, sram_q0};

`else

    // Synchronous 32-bit DATA FIFO with one-cycle read latency.
    reg [PLAYER_WORD_WIDTH-1:0] fifo_mem [0:FIFO_DEPTH-1];
    reg [PLAYER_WORD_WIDTH-1:0] sim_mem_q;

    assign fifo_head = sim_mem_q;

    always @(posedge clk) begin
        if (data_push)
            fifo_mem[wr_ptr] <= fifo_wr_data[31:0];

        if (issue_read)
            sim_mem_q <= fifo_mem[rd_ptr];
    end

`endif

    // -------------------------------------------------------------------------
    // Main sequential logic
    // -------------------------------------------------------------------------

    always @(posedge clk) begin
        if (rst) begin
            state             <= STATE_IDLE;

            allocated         <= 1'b0;
            task_loaded       <= 1'b0;

            active_task_id    <= {TASK_ID_WIDTH{1'b0}};
            active_start_time <= 32'd0;
            active_pin_mask   <= {NUM_PINS{1'b0}};

            wr_ptr            <= {PTR_WIDTH{1'b0}};
            rd_ptr            <= {PTR_WIDTH{1'b0}};
            count             <= {COUNT_WIDTH{1'b0}};
            task_data_count   <= {COUNT_WIDTH{1'b0}};
            playback_remaining <= {COUNT_WIDTH{1'b0}};

            head_valid        <= 1'b0;

            remaining_cycles  <= 16'd0;

            task_done         <= 1'b0;
            protocol_error    <= 1'b0;
        end
        else begin

            task_done <= 1'b0;

            // -------------------------------------------------------------
            // Accept task allocation.
            // -------------------------------------------------------------

            if (task_start_valid) begin
                if (!allocated &&
                    (state == STATE_IDLE) &&
                    (count == 0)) begin

                    allocated         <= 1'b1;
                    task_loaded       <= 1'b0;

                    active_task_id    <= task_id;
                    active_start_time <= task_start_time;
                    active_pin_mask   <= task_pin_mask;

                    remaining_cycles   <= 16'd0;
                    task_data_count    <= {COUNT_WIDTH{1'b0}};
                    playback_remaining <= {COUNT_WIDTH{1'b0}};
                    head_valid         <= 1'b0;

                    state <= STATE_WAIT_START;
                end
                else begin
                    protocol_error <= 1'b1;
                end
            end

            // -------------------------------------------------------------
            // Accept entries during task preparation.
            // -------------------------------------------------------------

            if (fifo_accept) begin
                // task_id is checked while it is still present on the input
                // interface, but is deliberately not stored in player SRAM.
                if (fifo_wr_data[39:32] != active_task_id)
                    protocol_error <= 1'b1;
            end

            if (data_push) begin
                wr_ptr <= ptr_next(wr_ptr);
                task_data_count <= task_data_count + 1'b1;
            end

            if (commit_accept) begin
                // COMMIT is not written to SRAM. It closes the task and
                // snapshots the number of DATA words that playback must emit.
                task_loaded <= 1'b1;
                playback_remaining <= task_data_count;
            end

            // -------------------------------------------------------------
            // Wait for complete task and scheduled start time.
            // -------------------------------------------------------------

            if (state == STATE_WAIT_START) begin
                if (task_loaded && time_reached)
                    state <= STATE_PLAY;
            end

            // -------------------------------------------------------------
            // FIFO read issue / output validity.
            // -------------------------------------------------------------

            if (issue_read) begin
                rd_ptr <= ptr_next(rd_ptr);
                head_valid <= 1'b1;
            end
            else if (fifo_pop) begin
                head_valid <= 1'b0;
            end

            // -------------------------------------------------------------
            // Playback DATA consumption.
            // -------------------------------------------------------------

            if (fifo_pop) begin
                if (playback_remaining == 0)
                    protocol_error <= 1'b1;

                if (|(fifo_head[7:0] & ~active_pin_mask))
                    protocol_error <= 1'b1;

                playback_remaining <= playback_remaining - 1'b1;

                // Zero duration is treated as one clock cycle.
                if (fifo_head[31:16] == 16'd0)
                    remaining_cycles <= 16'd0;
                else
                    remaining_cycles <= fifo_head[31:16] - 16'd1;
            end
            else if ((state == STATE_PLAY) &&
                     (remaining_cycles != 16'd0)) begin
                remaining_cycles <= remaining_cycles - 16'd1;
            end

            // The final DATA duration has elapsed and no buffered DATA remains.
            if (task_finish) begin
                allocated         <= 1'b0;
                task_loaded       <= 1'b0;
                active_pin_mask   <= {NUM_PINS{1'b0}};
                remaining_cycles  <= 16'd0;
                playback_remaining <= {COUNT_WIDTH{1'b0}};
                task_data_count   <= {COUNT_WIDTH{1'b0}};
                state             <= STATE_IDLE;
                task_done         <= 1'b1;
            end

            // FIFO occupancy accounting.
            // -------------------------------------------------------------

            case ({data_push, fifo_pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase

        end
    end

endmodule

`default_nettype wire