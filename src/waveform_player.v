
`default_nettype none

module waveform_player (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        fifo_valid,
    output wire        fifo_ready,
    input  wire [40:0] fifo_data,

    // Commit FIFO eligibility
    input  wire        playback_enable,

    // GPIO interface
    output wire        gpio_write,
    output wire [7:0]  gpio_mask,
    output wire [7:0]  gpio_value,

    // Playback status
    output reg         busy,
    output reg         done,
    output reg  [7:0]  active_task_id
);

    localparam ENTRY_DATA   = 1'b0;
    localparam ENTRY_COMMIT = 1'b1;

    reg [15:0] cycles_left;

    wire        entry_type     = fifo_data[40];
    wire [7:0]  entry_task_id  = fifo_data[39:32];
    wire [15:0] entry_duration = fifo_data[31:16];
    wire [7:0]  entry_value    = fifo_data[15:8];
    wire [7:0]  entry_mask     = fifo_data[7:0];

    wire [15:0] safe_duration =
        (entry_duration == 0) ? 16'd1 : entry_duration;

    wire entry_matches_active =
        fifo_valid && (entry_task_id == active_task_id);

    // A new DATA task can start only after its COMMIT
    // marker has been recorded in commit_fifo.
    wire start_data =
        !busy &&
        fifo_valid &&
        (entry_type == ENTRY_DATA) &&
        playback_enable;

    // Continue consuming entries belonging to active task.
    wire advance_data =
        busy &&
        (cycles_left == 16'd1) &&
        entry_matches_active &&
        (entry_type == ENTRY_DATA);

    wire finish_task =
        busy &&
        (cycles_left == 16'd1) &&
        entry_matches_active &&
        (entry_type == ENTRY_COMMIT);

    // Empty task: consume COMMIT directly.
    wire finish_empty_task =
        !busy &&
        fifo_valid &&
        (entry_type == ENTRY_COMMIT) &&
        playback_enable;

    assign fifo_ready =
        start_data ||
        advance_data ||
        finish_task ||
        finish_empty_task;

    assign gpio_write =
        fifo_valid &&
        fifo_ready &&
        (entry_type == ENTRY_DATA);

    assign gpio_mask  = entry_mask;
    assign gpio_value = entry_value;

    always @(posedge clk) begin
        if (!rst_n) begin
            cycles_left    <= 0;
            busy           <= 0;
            done           <= 0;
            active_task_id <= 0;
        end
        else begin
            done <= 0;

            if (start_data) begin
                active_task_id <= entry_task_id;
                cycles_left    <= safe_duration;
                busy           <= 1;
            end

            else if (busy && (cycles_left > 1)) begin
                cycles_left <= cycles_left - 1'b1;
            end

            else if (busy && (cycles_left == 1)) begin

                if (advance_data) begin
                    cycles_left <= safe_duration;
                end

                else if (finish_task) begin
                    cycles_left <= 0;
                    busy        <= 0;
                    done        <= 1;
                end
            end

            else if (finish_empty_task) begin
                done <= 1;
            end
        end
    end

endmodule

`default_nettype wire
