module helper_instruction_memory (
    input  wire        clk,
    input  wire        reset,

    // Helper instruction-fetch interface
    input  wire [7:0]  read_addr,
    output wire [15:0] instruction,
    output wire        instruction_valid,

    // Independent helper-program loading interface
    input  wire        prog_we,
    input  wire [7:0]  prog_addr,
    input  wire [15:0] prog_data,

    // Explicitly invalidate the previously loaded helper program
    input  wire        prog_clear
);

    // 256 words x 16 bits: private instruction memory for the helper core.
    reg [15:0] mem [0:255];

    // An address is valid only after its program word has been written.
    reg [255:0] valid_bits;

    // ISA NOP encoding: opcode = 5'b10010.
    localparam [15:0] NOP_INSTR = {5'b10010, 11'b0};

    // ------------------------------------------------------------
    // Program loading and validity tracking
    // ------------------------------------------------------------

    always @(posedge clk) begin
        if (prog_clear) begin
            valid_bits <= 256'b0;
        end
        else if (prog_we) begin
            mem[prog_addr] <= prog_data;
            valid_bits[prog_addr] <= 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Combinational instruction fetch
    // ------------------------------------------------------------

    assign instruction_valid = valid_bits[read_addr];

    // Unprogrammed addresses return NOP and are marked invalid.
    assign instruction =
        instruction_valid ? mem[read_addr] : NOP_INSTR;

endmodule