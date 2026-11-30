module data_ram (
    input wire clk,
    input wire reset,

    input wire        req_valid,
    input wire        req_write,
    input wire [7:0]  req_addr,
    input wire [15:0] req_write_data,

    output wire       req_ready,

    output reg        resp_valid,
    output reg        read_valid,
    output reg [15:0] read_data
);

    reg [15:0] mem [0:255];
    reg [255:0] valid_bits;

    assign req_ready = 1'b1;

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            valid_bits <= 256'b0;
            resp_valid <= 1'b0;
            read_valid <= 1'b0;
            read_data  <= 16'd0;
        end
        else begin
            resp_valid <= 1'b0;
            read_valid <= 1'b0;

            if (req_valid && req_ready) begin
                resp_valid <= 1'b1;

                if (req_write) begin
                    mem[req_addr] <= req_write_data;
                    valid_bits[req_addr] <= 1'b1;
                end
                else begin
                    if (valid_bits[req_addr]) begin
                        read_data  <= mem[req_addr];
                        read_valid <= 1'b1;
                    end
                    else begin
                        read_data  <= 16'd0;
                        read_valid <= 1'b0;
                    end
                end
            end
        end
    end

endmodule