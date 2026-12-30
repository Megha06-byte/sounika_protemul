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

    // Waveform FIFO write-side handshake.
    input wire [40:0] fifo_data,
    input wire        fifo_valid,
    input wire        fifo_ready,

    // Metadata captured when a COMMIT marker enters the shared FIFO.
    input wire [31:0] commit_start_time,
    input wire [7:0]  commit_pin_mask,

    // Pin dispatcher signals that the complete task, including its
    // COMMIT marker, has been accepted by a player FIFO.
    input wire dispatch_done,

    // Head metadata consumed by pin_dispatcher.
    output wire [TASK_ID_WIDTH-1:0] head_task_id,
    output wire [31:0] head_start_time,
    output wire [7:0]  head_pin_mask,

    output wire commit_full,
    output wire commit_empty
);

    localparam ENTRY_COMMIT = 1'b1;

    reg [TASK_ID_WIDTH-1:0] mem [0:DEPTH-1];
    reg [31:0] start_time_mem [0:DEPTH-1];
    reg [7:0] pin_mask_mem [0:DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    wire commit_push =
        fifo_valid &&
        fifo_ready &&
        (fifo_data[40] == ENTRY_COMMIT);

    wire commit_pop = dispatch_done && !commit_empty;

    assign commit_full  = (count == DEPTH);
    assign commit_empty = (count == 0);

    assign head_task_id    = mem[rd_ptr];
    assign head_start_time = start_time_mem[rd_ptr];
    assign head_pin_mask   = pin_mask_mem[rd_ptr];

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == DEPTH-1)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = ptr + 1'b1;
        end
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            count  <= {COUNT_WIDTH{1'b0}};
        end
        else begin
            if (commit_push) begin
                mem[wr_ptr]            <= fifo_data[39:32];
                start_time_mem[wr_ptr] <= commit_start_time;
                pin_mask_mem[wr_ptr]   <= commit_pin_mask;
                wr_ptr                 <= ptr_next(wr_ptr);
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