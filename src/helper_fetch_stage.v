module helper_fetch_stage (
    input  wire        clk,
    input  wire        reset,

    // Pipeline control: hold the helper PC while IF/ID cannot accept
    // another instruction.
    input  wire        stall,

    // Branch control from the helper execution/control path
    input  wire        branch_taken,
    input  wire [7:0]  branch_target,

    // Independent helper-program loading interface
    input  wire        prog_we,
    input  wire [7:0]  prog_addr,
    input  wire [15:0] prog_data,
    input  wire        prog_clear,

    // Outputs to helper IF/ID pipeline register
    output wire [7:0]  fetch_pc,
    output wire [15:0] fetch_instruction,
    output wire        fetch_valid
);

    // The helper has its own PC; it does not share the main processor PC.
    program_counter HELPER_PC (
        .clk           (clk),
        .reset         (reset || prog_clear),
        .stall         (stall || prog_we || prog_clear || !fetch_valid),
        .branch_taken  (branch_taken),
        .branch_target (branch_target),
        .pc            (fetch_pc)
    );

    // Private instruction memory for the helper instruction stream.
    helper_instruction_memory HELPER_IMEM (
        .clk               (clk),
        .reset             (reset),
        .read_addr         (fetch_pc),
        .instruction       (fetch_instruction),
        .instruction_valid (fetch_valid),
        .prog_we           (prog_we),
        .prog_addr         (prog_addr),
        .prog_data         (prog_data),
        .prog_clear        (prog_clear)
    );

endmodule