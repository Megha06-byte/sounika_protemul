`default_nettype none

// -----------------------------------------------------------------------------
// player
// -----------------------------------------------------------------------------
// One independently scheduled waveform player.
//
// Responsibilities:
//   1. Accept one task allocation from pin_dispatcher.
//   2. Latch task_id, absolute start_time and task-level GPIO ownership mask.
//   3. Buffer the complete task in a private waveform FIFO.
//   4. Wait until the shared timestamp reaches start_time.
//   5. Replay DATA entries with cycle-accurate relative durations.
//   6. Consume the task COMMIT marker only after all preceding DATA durations
//      have elapsed, then release GPIO ownership and pulse task_done.
//
// Shared waveform entry format (41 bits):
//   [40]    entry_type: 0 = DATA, 1 = COMMIT
//   [39:32] task_id
//   [31:16] duration in clock cycles
//   [15:8]  GPIO value
//   [7:0]   per-entry GPIO mask
//
// IMPORTANT:
//   The private FIFO must be deep enough to hold the largest complete task,
//   including its COMMIT marker. Playback intentionally waits for COMMIT to
//   arrive before starting, so a FIFO too small for the largest task would
//   back-pressure pin_dispatcher before COMMIT and deadlock the task.
// -----------------------------------------------------------------------------

module player #(
    parameter integer NUM_PINS       = 8,
    parameter integer TASK_ID_WIDTH  = 8,
    parameter integer DATA_WIDTH     = 41,
    parameter integer FIFO_DEPTH     = 512,
    parameter integer PTR_WIDTH      = (FIFO_DEPTH <= 2) ? 1 : $clog2(FIFO_DEPTH),
    parameter integer COUNT_WIDTH    = $clog2(FIFO_DEPTH + 1)
) (
    input  wire clk,
    input  wire rst,

    // Task allocation from pin_dispatcher.
    // A task_start_valid pulse is accepted only when player_available is high.
    input  wire task_start_valid,
    input  wire [TASK_ID_WIDTH-1:0] task_id,
    input  wire [31:0] task_start_time,
    input  wire [NUM_PINS-1:0] task_pin_mask,

    // Shared global timestamp, incremented once per system clock.
    input  wire [31:0] current_timestamp,

    // Private FIFO write interface from pin_dispatcher.
    input  wire fifo_wr_valid,
    output wire fifo_wr_ready,
    input  wire [DATA_WIDTH-1:0] fifo_wr_data,

    // Player status / GPIO ownership.
    output wire player_available,
    output wire busy,
    output wire [NUM_PINS-1:0] gpio_active,

    // Waveform write interface to the top-level GPIO write combiner.
    // gpio_write is a one-cycle pulse for each DATA entry.
    output wire gpio_write,
    output wire [NUM_PINS-1:0] gpio_mask,
    output wire [NUM_PINS-1:0] gpio_value,

    // Completion pulse: asserted after the COMMIT marker is consumed.
    output reg task_done,

    // Diagnostics.
    output reg protocol_error,
    output wire [COUNT_WIDTH-1:0] fifo_level
);

    localparam ENTRY_DATA   = 1'b0;
    localparam ENTRY_COMMIT = 1'b1;

    localparam STATE_IDLE      = 2'd0;
    localparam STATE_WAIT_START = 2'd1;
    localparam STATE_PLAY      = 2'd2;

    reg [1:0] state;

    // Task metadata / GPIO reservation.
    reg allocated;
    reg task_loaded;
    reg [TASK_ID_WIDTH-1:0] active_task_id;
    reg [31:0] active_start_time;
    reg [NUM_PINS-1:0] active_pin_mask;

    // Private waveform FIFO.
    reg [DATA_WIDTH-1:0] fifo_mem [0:FIFO_DEPTH-1];
    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    // Number of remaining cycles for the currently active DATA entry.
    // The DATA entry is applied on the pop edge; duration N therefore holds
    // that value for N clock periods before the next entry is applied.
    reg [15:0] remaining_cycles;

    wire fifo_push;
    wire fifo_pop;
    wire time_reached;
    wire [DATA_WIDTH-1:0] fifo_head;
    wire head_is_commit;
    wire [NUM_PINS-1:0] head_entry_mask;

    assign player_available = !allocated;
    assign busy             = allocated;
    assign gpio_active      = allocated ? active_pin_mask : {NUM_PINS{1'b0}};

    // No further entries are accepted after the COMMIT marker has arrived.
    assign fifo_wr_ready = allocated && !task_loaded && (count < FIFO_DEPTH);
    assign fifo_push = fifo_wr_valid && fifo_wr_ready;

    assign fifo_head = fifo_mem[rd_ptr];
    assign head_is_commit = fifo_head[40];

    // Standard modulo-2^32 timestamp comparison. Correct when scheduled times
    // are never more than 2^31 cycles ahead of the current timestamp.
    assign time_reached =
        ((current_timestamp - active_start_time) < 32'h8000_0000);

    // Pop only when PLAY is active and the preceding DATA duration has ended.
    assign fifo_pop =
        (state == STATE_PLAY) &&
        task_loaded &&
        (remaining_cycles == 16'd0) &&
        (count != 0);

    // A DATA entry updates the GPIO on the same edge that its FIFO entry pops.
    // The mask is clipped to the task's reserved pins as a safety measure.
    assign head_entry_mask = fifo_head[7:0] & active_pin_mask;
    assign gpio_write = fifo_pop && !head_is_commit && (|head_entry_mask);
    assign gpio_mask  = head_entry_mask;
    assign gpio_value = fifo_head[15:8];

    assign fifo_level = count;

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == FIFO_DEPTH-1)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = ptr + 1'b1;
        end
    endfunction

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
            remaining_cycles  <= 16'd0;
            task_done         <= 1'b0;
            protocol_error    <= 1'b0;
        end
        else begin
            task_done <= 1'b0;

            // Accept task metadata and reserve all requested GPIOs immediately,
            // before any waveform entry is transferred into this player.
            if (task_start_valid) begin
                if (!allocated && (state == STATE_IDLE) && (count == 0)) begin
                    allocated         <= 1'b1;
                    task_loaded       <= 1'b0;
                    active_task_id    <= task_id;
                    active_start_time <= task_start_time;
                    active_pin_mask   <= task_pin_mask;
                    remaining_cycles  <= 16'd0;
                    state             <= STATE_WAIT_START;
                end
                else begin
                    protocol_error <= 1'b1;
                end
            end

            // Buffer entries from pin_dispatcher. The dispatcher must preserve
            // the task's DATA...COMMIT ordering.
            if (fifo_push) begin
                fifo_mem[wr_ptr] <= fifo_wr_data;
                wr_ptr <= ptr_next(wr_ptr);

                if (fifo_wr_data[39:32] != active_task_id)
                    protocol_error <= 1'b1;

                if (fifo_wr_data[40] == ENTRY_COMMIT) begin
                    task_loaded <= 1'b1;
                end
            end

            // Wait for the complete task to be staged, then wait for its
            // scheduled absolute launch time.
            if (state == STATE_WAIT_START) begin
                if (task_loaded && time_reached)
                    state <= STATE_PLAY;
            end

            // Consume waveform entries in order.
            if (fifo_pop) begin
                rd_ptr <= ptr_next(rd_ptr);

                if (head_is_commit) begin
                    // The COMMIT marker is reached only after the previous
                    // DATA entry's full duration has elapsed.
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

                    // Detect a waveform entry attempting to touch a GPIO
                    // outside the task-level reservation mask.
                    if (|(fifo_head[7:0] & ~active_pin_mask))
                        protocol_error <= 1'b1;

                    // A zero duration is treated as one clock cycle.
                    if (fifo_head[31:16] == 16'd0)
                        remaining_cycles <= 16'd0;
                    else
                        remaining_cycles <= fifo_head[31:16] - 16'd1;
                end
            end
            else if ((state == STATE_PLAY) && (remaining_cycles != 16'd0)) begin
                remaining_cycles <= remaining_cycles - 16'd1;
            end

            // FIFO occupancy accounting supports simultaneous push and pop.
            case ({fifo_push, fifo_pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

endmodule

`default_nettype wire