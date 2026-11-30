module instruction_memory (
    input  wire        clk,
    input  wire        reset,

    // Instruction fetch interface
    input  wire [7:0]  read_addr,
    output wire [15:0] instruction,
    output wire        instruction_valid,

    // Program loading interface
    input  wire        prog_we,
    input  wire [7:0]  prog_addr,
    input  wire [15:0] prog_data,

    // Invalidate the previous program before reloading
    input  wire        prog_clear
);

    // 256 words, 16 bits each.
    reg [15:0] mem [0:255];

    // Tracks which instruction addresses have been loaded.
    reg [255:0] valid_bits;

    // ISA NOP encoding:
    // opcode = 5'b10010, remaining bits = 0.
    localparam [15:0] NOP_INSTR = {5'b10010, 11'b0};

    // Program loading and validity tracking.
    always @(posedge clk) begin
        if (reset) begin
            valid_bits <= 256'b0;
        end
        else if (prog_clear) begin
            valid_bits <= 256'b0;
        end
        else if (prog_we) begin
            mem[prog_addr] <= prog_data;
            valid_bits[prog_addr] <= 1'b1;
        end
    end

    // Combinational instruction read.
    assign instruction_valid = valid_bits[read_addr];

    assign instruction =
        instruction_valid ? mem[read_addr] : NOP_INSTR;

endmodule