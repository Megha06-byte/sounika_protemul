module helper_if_id (
    input  wire        clk,
    input  wire        reset,

    // Pipeline control
    input  wire        stall,
    input  wire        flush,

    // From helper_fetch_stage
    input  wire [7:0]  if_pc,
    input  wire [15:0] if_instruction,
    input  wire        if_valid,

    // To helper_decoder
    output reg  [7:0]  id_pc,
    output reg  [15:0] id_instruction,
    output reg         id_valid
);

    // A flush invalidates the instruction in this register.
    // A stall holds all fields, including id_valid, unchanged.
    // Otherwise, the current fetch result advances into decode.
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