
`default_nettype none

module if_id_reg (
    input wire clk,
    input wire reset,

    // Pipeline control
    input wire stall,
    input wire flush,

    // Inputs from fetch stage
    input wire [7:0]  if_pc,
    input wire [15:0] if_instruction,
    input wire [7:0]  if_task_id,
    input wire        if_valid,

    // Outputs to decode stage
    output reg [7:0]  id_pc,
    output reg [15:0] id_instruction,
    output reg [7:0]  id_task_id,
    output reg        id_valid
);

    always @(posedge clk or posedge reset) begin

        if (reset) begin
            id_pc          <= 8'd0;
            id_instruction <= 16'd0;
            id_task_id     <= 8'd0;
            id_valid       <= 1'b0;
        end

        // Flush takes priority over stall.
        // Invalidates any instruction already in IF/ID.
        else if (flush) begin
            id_pc          <= 8'd0;
            id_instruction <= 16'd0;
            id_task_id     <= 8'd0;
            id_valid       <= 1'b0;
        end

        // Hold the current IF/ID contents during backpressure.
        else if (stall) begin
            // Intentionally hold all registers.
        end

        // Normal pipeline transfer.
        else begin
            id_pc          <= if_pc;
            id_instruction <= if_instruction;
            id_task_id     <= if_task_id;
            id_valid       <= if_valid;
        end

    end

endmodule

`default_nettype wire
