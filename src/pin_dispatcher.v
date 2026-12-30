`default_nettype none

// Routes complete committed tasks from the shared waveform FIFO into
// the first available player's private waveform FIFO.
//
// Shared waveform entry format:
// [40]    entry_type: 0 = DATA, 1 = COMMIT
// [39:32] task_id
// [31:16] duration
// [15:8]  value
// [7:0]   per-entry GPIO mask
//
// Task-level GPIO ownership is acquired by the selected player when
// player_task_start_valid is asserted. The player must retain that
// ownership until its playback has completed.
//
// The commit FIFO head is popped only after the COMMIT entry has been
// accepted by the selected player's FIFO.

module pin_dispatcher #(
    parameter integer NUM_PLAYERS = 4,
    parameter integer NUM_PINS    = 8,
    parameter integer TASK_ID_WIDTH = 8,
    parameter integer DATA_WIDTH  = 41
) (
    input wire clk,
    input wire rst,

    // Commit FIFO head metadata.
    input wire commit_empty,
    input wire [TASK_ID_WIDTH-1:0] commit_head_task_id,
    input wire [31:0] commit_head_start_time,
    input wire [NUM_PINS-1:0] commit_head_pin_mask,
    output reg commit_dispatch_done,

    // GPIO manager interface.
    output wire [NUM_PINS-1:0] request_pin_mask,
    input wire request_available,

    // One bit per player: high when player can accept a new task.
    // This should mean the player is idle and has no task assigned.
    input wire [NUM_PLAYERS-1:0] player_available,

    // Shared waveform FIFO read interface.
    input wire waveform_rd_valid,
    output wire waveform_rd_ready,
    input wire [DATA_WIDTH-1:0] waveform_rd_data,

    // Per-player waveform FIFO write interfaces.
    output reg [NUM_PLAYERS-1:0] player_fifo_wr_valid,
    input wire [NUM_PLAYERS-1:0] player_fifo_wr_ready,
    output wire [DATA_WIDTH-1:0] player_fifo_wr_data,

    // Per-player task allocation metadata.
    // The selected player latches these fields when its valid bit is high.
    output reg [NUM_PLAYERS-1:0] player_task_start_valid,
    output reg [TASK_ID_WIDTH-1:0] player_task_id,
    output reg [31:0] player_task_start_time,
    output reg [NUM_PINS-1:0] player_task_pin_mask,

    // Sticky protocol error: shared FIFO head did not belong to the
    // task currently being transferred.
    output reg protocol_error,

    output wire busy,
    output wire [TASK_ID_WIDTH-1:0] active_task_id_status
);

    localparam ENTRY_COMMIT = 1'b1;

    localparam STATE_IDLE     = 1'b0;
    localparam STATE_TRANSFER = 1'b1;

    reg state;

    reg [TASK_ID_WIDTH-1:0] active_task_id;
    reg [NUM_PINS-1:0] active_pin_mask;
    reg [31:0] active_start_time;
    reg [NUM_PLAYERS-1:0] active_player;

    integer i;
    reg found_player;
    reg [NUM_PLAYERS-1:0] selected_player;

    wire [NUM_PLAYERS-1:0] selected_player_fifo_ready;
    wire selected_fifo_ready;

    assign request_pin_mask = commit_head_pin_mask;
    assign player_fifo_wr_data = waveform_rd_data;
    assign busy = (state == STATE_TRANSFER);
    assign active_task_id_status = active_task_id;

    // Pick the lowest-index available player.
    always @* begin
        found_player = 1'b0;
        selected_player = {NUM_PLAYERS{1'b0}};

        for (i = 0; i < NUM_PLAYERS; i = i + 1) begin
            // Select an idle player first. Its private FIFO write-ready
            // becomes asserted only after task_start_valid allocates it.
            if (!found_player && player_available[i]) begin
                found_player = 1'b1;
                selected_player[i] = 1'b1;
            end
        end
    end

    // Only the active player's FIFO may accept data during transfer.
    assign selected_player_fifo_ready =
        player_fifo_wr_ready & active_player;

    assign selected_fifo_ready = |selected_player_fifo_ready;

    // The shared FIFO is popped only when the selected player FIFO
    // accepts the current entry.
    assign waveform_rd_ready =
        (state == STATE_TRANSFER) &&
        waveform_rd_valid &&
        selected_fifo_ready &&
        (waveform_rd_data[39:32] == active_task_id);

    always @* begin
        player_fifo_wr_valid = {NUM_PLAYERS{1'b0}};

        if (state == STATE_TRANSFER &&
            waveform_rd_valid &&
            (waveform_rd_data[39:32] == active_task_id)) begin
            // VALID is independent of READY. The source FIFO is popped only
            // when VALID && READY are both asserted for the selected player.
            player_fifo_wr_valid = active_player;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state                    <= STATE_IDLE;
            active_task_id           <= {TASK_ID_WIDTH{1'b0}};
            active_pin_mask          <= {NUM_PINS{1'b0}};
            active_start_time        <= 32'b0;
            active_player            <= {NUM_PLAYERS{1'b0}};
            player_task_start_valid  <= {NUM_PLAYERS{1'b0}};
            player_task_id           <= {TASK_ID_WIDTH{1'b0}};
            player_task_start_time   <= 32'b0;
            player_task_pin_mask     <= {NUM_PINS{1'b0}};
            commit_dispatch_done     <= 1'b0;
            protocol_error           <= 1'b0;
        end
        else begin
            // Pulsed outputs default low.
            player_task_start_valid <= {NUM_PLAYERS{1'b0}};
            commit_dispatch_done    <= 1'b0;

            case (state)
                STATE_IDLE: begin
                    // dispatch_done is a registered pulse. Suppress a new
                    // allocation during that pulse because commit_fifo's
                    // read pointer consumes the old head on this same edge.
                    if (!commit_empty &&
                        !commit_dispatch_done &&
                        request_available &&
                        found_player) begin

                        active_task_id    <= commit_head_task_id;
                        active_pin_mask   <= commit_head_pin_mask;
                        active_start_time <= commit_head_start_time;
                        active_player     <= selected_player;

                        player_task_start_valid <= selected_player;
                        player_task_id          <= commit_head_task_id;
                        player_task_start_time  <= commit_head_start_time;
                        player_task_pin_mask    <= commit_head_pin_mask;

                        state <= STATE_TRANSFER;
                    end
                end

                STATE_TRANSFER: begin
                    if (waveform_rd_valid) begin
                        if (waveform_rd_data[39:32] != active_task_id) begin
                            // Do not consume an unexpected task's data.
                            protocol_error <= 1'b1;
                        end
                        else if (waveform_rd_ready) begin
                            // COMMIT is transferred like any other FIFO
                            // entry. Once accepted, this task is fully
                            // staged in the selected player's FIFO.
                            if (waveform_rd_data[40] == ENTRY_COMMIT) begin
                                commit_dispatch_done <= 1'b1;
                                active_player <= {NUM_PLAYERS{1'b0}};
                                state <= STATE_IDLE;
                            end
                        end
                    end
                end

                default: begin
                    state <= STATE_IDLE;
                    protocol_error <= 1'b1;
                end
            endcase
        end
    end

endmodule

`default_nettype wire