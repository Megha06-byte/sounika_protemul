module fetch_stage (
    input  wire        clk,
    input  wire        reset,

    // Pipeline control
    input  wire        stall,

    // Branch control from execute stage
    input  wire        branch_taken,
    input  wire [7:0]  branch_target,

    // Program loading interface
    input  wire        prog_we,
    input  wire [7:0]  prog_addr,
    input  wire [15:0] prog_data,
    input  wire        prog_clear,

    // Outputs to IF/ID pipeline register
    output wire [7:0]  fetch_pc,
    output wire [15:0] fetch_instruction,
    output wire        fetch_valid
);

    // Internal PC is exposed as fetch_pc.
    program_counter PC (
        .clk           (clk),
        .reset         (reset || prog_clear),
        .stall          (stall || prog_we || prog_clear || !fetch_valid),
        .branch_taken   (branch_taken),
        .branch_target  (branch_target),
        .pc             (fetch_pc)
    );

    instruction_memory IMEM (
        .clk                (clk),
        .reset              (reset || prog_clear),

        .read_addr          (fetch_pc),
        .instruction        (fetch_instruction),
        .instruction_valid  (fetch_valid),

        .prog_we            (prog_we),
        .prog_addr          (prog_addr),
        .prog_data          (prog_data),
        .prog_clear         (prog_clear)
    );

endmodule