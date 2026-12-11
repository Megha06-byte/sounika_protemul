module helper_control_unit (
    input wire clk,
    input wire reset,

    // Instruction validity
    input wire id_valid,
    input wire ex_valid,
    input wire wb_valid,

    // Execution status
    input wire ex_busy,
    input wire ex_complete,

    // Branch status
    input wire branch_taken,

    // HALT decoded in ID
    input wire id_halt,

    // HALT instruction reaches WB
    input wire wb_halt,

    // Hazard unit signals
    input wire hazard_pc_stall,
    input wire hazard_if_id_stall,
    input wire hazard_id_ex_stall,
    input wire hazard_if_id_flush,
    input wire hazard_id_ex_flush,

    // Pipeline controls
    output wire pc_stall,
    output wire if_id_stall,
    output wire id_ex_stall,
    output wire ex_wb_stall,

    output wire if_id_flush,
    output wire id_ex_flush,
    output wire ex_wb_flush,

    output wire fetch_enable,
    output reg  halted
);

    // HALT is committed when it reaches WB.
    // This allows older instructions to finish.
    always @(posedge clk) begin
        if (reset)
            halted <= 1'b0;
        else if (wb_valid && wb_halt)
            halted <= 1'b1;
    end

    // Multi-cycle EX operations (including WAVE_COMMIT)
    // hold upstream stages while the current EX instruction waits.
    assign pc_stall =
        halted || ex_busy || hazard_pc_stall;

    assign if_id_stall =
        halted || ex_busy || hazard_if_id_stall;

    assign id_ex_stall =
        ex_busy || hazard_id_ex_stall;

    // EX/WB accepts a completed result.
    assign ex_wb_stall = 1'b0;

    // Flushes from hazards and branches.
    assign if_id_flush =
        hazard_if_id_flush || branch_taken;

    assign id_ex_flush =
        hazard_id_ex_flush || branch_taken;

    assign ex_wb_flush = 1'b0;

    assign fetch_enable = !halted;

endmodule