
`default_nettype none

module commit_fifo #(
    parameter integer TASK_ID_WIDTH = 8,
    parameter integer DEPTH = 16,
    parameter integer PTR_WIDTH =
        (DEPTH <= 2) ? 1 : $clog2(DEPTH),
    parameter integer COUNT_WIDTH = $clog2(DEPTH + 1)
)(
    input wire clk,
    input wire rst,

    // Waveform FIFO write-side handshake
    input wire [40:0] fifo_data,
    input wire        fifo_valid,
    input wire        fifo_ready,

    // Waveform FIFO read-side head
    input wire [40:0] waveform_head_data,
    input wire        waveform_head_valid,

    // Asserted once when a complete task finishes playback
    input wire playback_done,

    // Playback eligibility
    output wire playback_enable,

    output wire commit_full,
    output wire commit_empty
);

    localparam ENTRY_COMMIT = 1'b1;

    reg [TASK_ID_WIDTH-1:0] mem [0:DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    wire commit_push =
        fifo_valid &&
        fifo_ready &&
        (fifo_data[40] == ENTRY_COMMIT);

    wire commit_pop = playback_done && !commit_empty;

    assign commit_full  = (count == DEPTH);
    assign commit_empty = (count == 0);

    // The waveform FIFO and commit FIFO preserve task order.
    assign playback_enable =
        waveform_head_valid &&
        !commit_empty &&
        (waveform_head_data[39:32] == mem[rd_ptr]);

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == DEPTH-1)
                ptr_next = 0;
            else
                ptr_next = ptr + 1'b1;
        end
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
            count  <= 0;
        end
        else begin

            if (commit_push) begin
                mem[wr_ptr] <= fifo_data[39:32];
                wr_ptr <= ptr_next(wr_ptr);
            end

            if (commit_pop)
                rd_ptr <= ptr_next(rd_ptr);

            case ({commit_push, commit_pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

endmodule

`default_nettype wire
