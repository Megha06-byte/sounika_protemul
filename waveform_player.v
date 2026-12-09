// Autonomous waveform playback engine.
// Entry format: {duration[15:0], value[7:0], mask[7:0]}.
// Playback starts only after wave_commit is accepted.
// The FIFO producer is locked from commit acceptance until playback completes.
// Verilog-2001 compatible.

module waveform_player (
    input  wire        clk,
    input  wire        rst_n,

    // Commit interface
    input  wire        wave_commit,
    output wire        commit_ready,
    output wire        buffer_locked,

    // FIFO consumer interface
    input  wire        fifo_valid,
    output wire        fifo_ready,
    input  wire [31:0] fifo_data,

    // Synchronous GPIO update interface
    output wire        gpio_write,
    output wire [7:0]  gpio_mask,
    output wire [7:0]  gpio_value,

    output reg         busy,
    output reg         done
);

    reg        playback_active;
    reg [15:0] cycles_left;

    wire [15:0] entry_duration;
    wire [15:0] safe_duration;
    wire        commit_accept;

    assign entry_duration = fifo_data[31:16];
    assign safe_duration  = (entry_duration == 16'd0)
                          ? 16'd1 : entry_duration;

    // A non-empty, idle buffer can be committed.
    assign commit_ready = !playback_active && !busy && fifo_valid;
    assign commit_accept = wave_commit && commit_ready;

    // Lock begins combinationally in the commit-acceptance cycle,
    // preventing a simultaneous producer write on that clock edge.
    assign buffer_locked = playback_active || commit_accept;

    // Player may pop only after a commit has been accepted.
    assign fifo_ready = playback_active &&
                        ((!busy) || (cycles_left == 16'd1));

    assign gpio_write = fifo_valid && fifo_ready;
    assign gpio_mask  = fifo_data[7:0];
    assign gpio_value = fifo_data[15:8];

    always @(posedge clk) begin
        if (!rst_n) begin
            playback_active <= 1'b0;
            cycles_left     <= 16'd0;
            busy            <= 1'b0;
            done            <= 1'b0;
        end else begin
            done <= 1'b0;

            if (commit_accept)
                playback_active <= 1'b1;

            if (playback_active) begin
                if (!busy) begin
                    if (gpio_write) begin
                        cycles_left <= safe_duration;
                        busy        <= 1'b1;
                    end
                end else if (cycles_left > 16'd1) begin
                    cycles_left <= cycles_left - 1'b1;
                end else begin
                    // Current entry ends on this edge. If another entry
                    // exists, it is applied on this same boundary.
                    if (gpio_write) begin
                        cycles_left <= safe_duration;
                        busy        <= 1'b1;
                    end else begin
                        cycles_left     <= 16'd0;
                        busy            <= 1'b0;
                        playback_active <= 1'b0;
                        done            <= 1'b1;
                    end
                end
            end
        end
    end

endmodule
