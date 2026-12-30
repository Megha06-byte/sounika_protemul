module global_clock #(
    parameter TIME_WIDTH = 32
)(
    input  wire                 clk,
    input  wire                 rst,
    output reg [TIME_WIDTH-1:0] timestamp
);

always @(posedge clk or posedge rst) begin
    if (rst)
        timestamp <= {TIME_WIDTH{1'b0}};
    else
        timestamp <= timestamp + 1'b1;
end

endmodule