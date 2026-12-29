
`default_nettype none

// FIFO entry format:
//
// [40]    entry_type
// [39:32] task_id
// [31:16] duration
// [15:8]  value
// [7:0]   mask
//
// ENTRY_DATA   : waveform data entry
// ENTRY_COMMIT : task completion/commit marker
//
// For COMMIT entries, duration, value and mask are zero.

module waveform_fifo #(
    parameter integer DATA_WIDTH = 41,
    parameter integer DEPTH = 16,
    parameter integer PTR_WIDTH =
        (DEPTH <= 2) ? 1 : $clog2(DEPTH),
    parameter integer COUNT_WIDTH = $clog2(DEPTH+1)
) (
    input wire clk,
    input wire rst_n,

    // Write interface
    input wire wr_valid,
    output wire wr_ready,
    input wire [DATA_WIDTH-1:0] wr_data,

    // Read interface
    output wire rd_valid,
    input wire rd_ready,
    output wire [DATA_WIDTH-1:0] rd_data,

    output wire [COUNT_WIDTH-1:0] level
);

    localparam ENTRY_DATA   = 1'b0;
    localparam ENTRY_COMMIT = 1'b1;

    // Entry field positions
    localparam TYPE_BIT       = 40;
    localparam TASK_ID_MSB    = 39;
    localparam TASK_ID_LSB    = 32;
    localparam DURATION_MSB   = 31;
    localparam DURATION_LSB   = 16;
    localparam VALUE_MSB      = 15;
    localparam VALUE_LSB      = 8;
    localparam MASK_MSB       = 7;
    localparam MASK_LSB       = 0;

    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;

    reg [COUNT_WIDTH-1:0] count;

    wire push = wr_valid && wr_ready;
    wire pop  = rd_valid && rd_ready;

    assign wr_ready = (count < DEPTH);
    assign rd_valid = (count != 0);

    assign rd_data = mem[rd_ptr];
    assign level = count;

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] p;
        begin
            if (p == DEPTH-1)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = p + 1'b1;
        end
    endfunction

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            count  <= {COUNT_WIDTH{1'b0}};
        end
        else begin

            if (push) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr <= ptr_next(wr_ptr);
            end

            if (pop)
                rd_ptr <= ptr_next(rd_ptr);

            case ({push, pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

endmodule

`default_nettype wire
