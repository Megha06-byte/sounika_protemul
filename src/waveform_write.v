
`default_nettype none

// One-entry waveform staging register.
//
// FIFO entry format (41 bits):
//
// [40]    entry_type: 0 = DATA, 1 = COMMIT
// [39:32] task_id
// [31:16] duration
// [15:8]  value
// [7:0]   mask
//
// Commit markers are written directly into the FIFO,
// but only after the staging register becomes empty.

// One-entry staging register. Commit is permitted only when writer_empty=1.

module waveform_write (
    input wire clk,
    input wire reset,

    // Waveform data request
    input wire write_req,
    output wire write_ready,

    input wire [7:0] write_task_id,
    input wire [15:0] write_duration,
    input wire [7:0] write_value,
    input wire [7:0] write_mask,

    // FIFO write interface
    output wire fifo_wr_valid,
    input wire fifo_wr_ready,
    output wire [40:0] fifo_wr_data,

    // Indicates waveform data was transferred into FIFO
    output reg write_done,

    // Staging register status
    output wire writer_empty,

    // Commit request
    input wire commit_req,
    output wire commit_ready,
    input wire [7:0] commit_task_id,
    output wire commit_accept
);

    localparam ENTRY_DATA   = 1'b0;
    localparam ENTRY_COMMIT = 1'b1;

    reg writer_full;
    reg [39:0] writer_curr_data;

    assign writer_empty = !writer_full;
    assign write_ready = !writer_full || fifo_wr_ready;

    assign commit_ready = writer_empty && fifo_wr_ready;
    assign commit_accept = commit_req && commit_ready;

    wire write_accept = write_req && write_ready && !commit_req;
    

    
    assign fifo_wr_valid = writer_full || (commit_req && writer_empty);
    assign fifo_wr_data = writer_full ? {ENTRY_DATA, writer_curr_data} : {ENTRY_COMMIT, commit_task_id, 16'd0, 8'd0, 8'd0};

    wire writer_fire = writer_full && fifo_wr_ready;

    

    

    always @(posedge clk) begin
        if (reset) begin
            writer_full <= 0;
            writer_curr_data <= 40'd0;
            write_done <= 1'b0;
        end else begin
            write_done <= 1'b0;
            if (write_accept) begin
                writer_curr_data <= {write_task_id, write_duration, write_value, write_mask};
                writer_full <= 1'b1;
            end else if (writer_fire) begin
                writer_full <= 1'b0;
            end
            if (writer_fire)
                write_done <= 1'b1;
        end
    end
endmodule
`default_nettype wire
