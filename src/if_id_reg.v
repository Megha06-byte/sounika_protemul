module if_id_reg (
    input wire clk,
    input wire reset,

    input wire stall,
    input wire flush,

    input wire [7:0]  if_pc,
    input wire [15:0] if_instruction,
    input wire        if_valid,

    output reg [7:0]  id_pc,
    output reg [15:0] id_instruction,
    output reg        id_valid
);

    always @(posedge clk) begin
        if (reset || flush) begin
            id_pc          <= 8'd0;
            id_instruction <= 16'd0;
            id_valid       <= 1'b0;
        end
        else if (!stall) begin
            id_pc          <= if_pc;
            id_instruction <= if_instruction;
            id_valid       <= if_valid;
        end
    end

endmodule