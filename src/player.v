`default_nettype none

// -----------------------------------------------------------------------------
// player
// -----------------------------------------------------------------------------
// One independently scheduled waveform player.
//
// Responsibilities:
//   1. Accept one task allocation from pin_dispatcher.
//   2. Latch task_id, absolute start_time and GPIO ownership mask.
//   3. Buffer the complete task, including COMMIT, in private SRAM.
//   4. Wait until current_timestamp reaches start_time.
//   5. Replay DATA entries with cycle-accurate relative durations.
//   6. Consume COMMIT after all DATA durations have elapsed.
//   7. Release GPIO ownership and pulse task_done.
//
// SRAM implementation:
//   Three 256x16 single-port SRAM macros store each 41-bit entry.
//   SRAM reads are synchronous with one-cycle latency.
//   Writes happen during task preparation; reads happen during playback.
//
// Entry format:
//   [40]    entry_type
//   [39:32] task_id
//   [31:16] duration
//   [15:8]  GPIO value
//   [7:0]   GPIO mask
// -----------------------------------------------------------------------------

module player #(
    parameter integer NUM_PINS       = 8,
    parameter integer TASK_ID_WIDTH  = 8,
    parameter integer DATA_WIDTH     = 41,
    parameter integer FIFO_DEPTH     = 256,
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

    localparam ENTRY_DATA   = 1'b0;
    localparam ENTRY_COMMIT = 1'b1;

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

    // SRAM read output and validity.
    wire [DATA_WIDTH-1:0] fifo_head;
    reg head_valid;

    // Playback timing.
    reg [15:0] remaining_cycles;

    wire fifo_push;
    wire fifo_pop;
    wire issue_read;

    wire time_reached;

    wire head_is_commit;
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

    // Writes are accepted only while preparing a task.
    // Once COMMIT is received, the FIFO becomes read-only until playback ends.
    assign fifo_wr_ready =
        allocated &&
        !task_loaded &&
        (count < FIFO_DEPTH);

    assign fifo_push = fifo_wr_valid && fifo_wr_ready;

    // -------------------------------------------------------------------------
    // FIFO read interface / SRAM prefetch
    // -------------------------------------------------------------------------

    assign head_is_commit = fifo_head[40];

    // Consume only when playback is active, an entry is available,
    // and the previous DATA duration has elapsed.
    assign fifo_pop =
        (state == STATE_PLAY) &&
        task_loaded &&
        head_valid &&
        (remaining_cycles == 16'd0);

    // Fetch an entry when the output is empty.
    // Also fetch the next entry on the same edge that the current entry
    // is consumed, provided the current entry is not COMMIT.
    assign issue_read =
        (state == STATE_PLAY) &&
        task_loaded &&
        (count != 0) &&
        (!head_valid || fifo_pop) &&
        (!fifo_pop || ((count > 1) && !head_is_commit));

    assign head_entry_mask = fifo_head[7:0] & active_pin_mask;

    assign gpio_write =
        fifo_pop && !head_is_commit && (|head_entry_mask);

    assign gpio_mask  = head_entry_mask;
    assign gpio_value = fifo_head[15:8];

    assign fifo_level = count;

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
    // SRAM / behavioral storage
    // -------------------------------------------------------------------------

`ifdef USE_IHP_SRAM

    initial begin
        if (FIFO_DEPTH < 1 || FIFO_DEPTH > 256)
            $error("IHP SRAM player FIFO requires depth between 1 and 256");
        if (DATA_WIDTH != 41)
            $error("IHP SRAM player FIFO requires DATA_WIDTH=41");
    end

    wire [15:0] sram_q0;
    wire [15:0] sram_q1;
    wire [15:0] sram_q2;

    // Task preparation and playback are separate phases:
    //   fifo_push  -> SRAM write
    //   issue_read -> SRAM read
    //
    // The SRAM is single-port, so these operations cannot overlap.
    wire sram_men = fifo_push || issue_read;
    wire sram_wen = fifo_push;
    wire sram_ren = issue_read;

    wire [7:0] sram_addr =
        issue_read ? rd_ptr : wr_ptr;

    // Verify byte-mask polarity against the official IHP model.
    localparam [15:0] SRAM_BM = 16'hFFFF;

    // Bits [15:0]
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

    // Bits [31:16]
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

    // Bits [40:32]
    RM_IHPSG13_1P_256x16_c2_bm_bist u_player_sram2 (
        .A_CLK       (clk),
        .A_MEN       (sram_men),
        .A_WEN       (sram_wen),
        .A_REN       (sram_ren),
        .A_ADDR      (sram_addr),
        .A_DIN       ({7'b0, fifo_wr_data[40:32]}),
        .A_DLY       (1'b1),
        .A_DOUT      (sram_q2),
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

    assign fifo_head = {sram_q2[8:0], sram_q1, sram_q0};

`else

    // Synchronous behavioral model with the same one-cycle read latency.
    reg [DATA_WIDTH-1:0] fifo_mem [0:FIFO_DEPTH-1];
    reg [DATA_WIDTH-1:0] sim_mem_q;

    assign fifo_head = sim_mem_q;

    always @(posedge clk) begin
        if (fifo_push)
            fifo_mem[wr_ptr] <= fifo_wr_data;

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

                    remaining_cycles  <= 16'd0;
                    head_valid        <= 1'b0;

                    state <= STATE_WAIT_START;
                end
                else begin
                    protocol_error <= 1'b1;
                end
            end

            // -------------------------------------------------------------
            // Accept entries during task preparation.
            // -------------------------------------------------------------

            if (fifo_push) begin
                wr_ptr <= ptr_next(wr_ptr);

                if (fifo_wr_data[39:32] != active_task_id)
                    protocol_error <= 1'b1;

                if (fifo_wr_data[40] == ENTRY_COMMIT)
                    task_loaded <= 1'b1;
            end

            // -------------------------------------------------------------
            // Wait for complete task and scheduled start time.
            // -------------------------------------------------------------

            if (state == STATE_WAIT_START) begin
                if (task_loaded && time_reached)
                    state <= STATE_PLAY;
            end

            // -------------------------------------------------------------
            // SRAM read issue / output validity.
            // -------------------------------------------------------------

            if (issue_read) begin
                rd_ptr <= ptr_next(rd_ptr);
                head_valid <= 1'b1;
            end
            else if (fifo_pop) begin
                head_valid <= 1'b0;
            end

            // -------------------------------------------------------------
            // Playback entry consumption.
            // -------------------------------------------------------------

            if (fifo_pop) begin

                if (head_is_commit) begin

                    if (fifo_head[39:32] != active_task_id)
                        protocol_error <= 1'b1;

                    allocated        <= 1'b0;
                    task_loaded      <= 1'b0;

                    active_pin_mask  <= {NUM_PINS{1'b0}};
                    remaining_cycles <= 16'd0;

                    state            <= STATE_IDLE;
                    task_done        <= 1'b1;
                end
                else begin

                    if (fifo_head[39:32] != active_task_id)
                        protocol_error <= 1'b1;

                    if (|(fifo_head[7:0] & ~active_pin_mask))
                        protocol_error <= 1'b1;

                    // Zero duration is treated as one clock cycle.
                    if (fifo_head[31:16] == 16'd0)
                        remaining_cycles <= 16'd0;
                    else
                        remaining_cycles <= fifo_head[31:16] - 16'd1;
                end
            end
            else if ((state == STATE_PLAY) &&
                     (remaining_cycles != 16'd0)) begin

                remaining_cycles <= remaining_cycles - 16'd1;
            end

            // -------------------------------------------------------------
            // FIFO occupancy accounting.
            // -------------------------------------------------------------

            case ({fifo_push, fifo_pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase

        end
    end

endmodule

`default_nettype wire