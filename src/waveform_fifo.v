// Generic synchronous FIFO for waveform entries.
// Default entry format: {duration[15:0], value[7:0], mask[7:0]}.
// Verilog-2001 compatible.

module waveform_fifo #(
    parameter DATA_WIDTH   = 32,
    parameter DEPTH        = 16,
    parameter PTR_WIDTH    = 4,
    parameter COUNT_WIDTH  = 5
) (
    input  wire                   clk,
    input  wire                   rst_n,

    // Producer interface. Writes are blocked while wr_lock is asserted.
    input  wire                   wr_valid,
    output wire                   wr_ready,
    input  wire [DATA_WIDTH-1:0]  wr_data,
    input  wire                   wr_lock,

    // Consumer interface
    output wire                   rd_valid,
    input  wire                   rd_ready,
    output wire [DATA_WIDTH-1:0]  rd_data,

    output wire [COUNT_WIDTH-1:0] level
);

    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];
    reg [PTR_WIDTH-1:0]  wr_ptr;
    reg [PTR_WIDTH-1:0]  rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    wire push;
    wire pop;

    assign wr_ready = (count < DEPTH) && !wr_lock;
    assign rd_valid = (count != 0);
    assign rd_data  = mem[rd_ptr];
    assign level    = count;

    assign push = wr_valid && wr_ready;
    assign pop  = rd_valid && rd_ready;

    // DEPTH must be a power of two and PTR_WIDTH its address width.
    localparam [PTR_WIDTH-1:0] LAST_PTR = {PTR_WIDTH{1'b1}};

    function [PTR_WIDTH-1:0] increment_ptr;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == LAST_PTR)
                increment_ptr = {PTR_WIDTH{1'b0}};
            else
                increment_ptr = ptr + 1'b1;
        end
    endfunction

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            count  <= {COUNT_WIDTH{1'b0}};
        end else begin
            if (push) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr <= increment_ptr(wr_ptr);
            end

            if (pop)
                rd_ptr <= increment_ptr(rd_ptr);

            case ({push, pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

endmodule
