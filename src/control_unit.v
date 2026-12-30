
`default_nettype none

module control_unit (
    input wire clk,
    input wire reset,

    // ------------------------------------------
    // Pipeline instruction validity
    // ------------------------------------------
    input wire id_valid,
    input wire ex_valid,
    input wire wb_valid,

    // ------------------------------------------
    // ID stage source registers
    // ------------------------------------------
    input wire [2:0] id_rs1,
    input wire [2:0] id_rs2,
    input wire [2:0] id_rs3,
    input wire       id_uses_rs1,
    input wire       id_uses_rs2,
    input wire       id_uses_rs3,

    // ------------------------------------------
    // EX stage source and destination registers
    // ------------------------------------------
    input wire [2:0] ex_rs1,
    input wire [2:0] ex_rs2,
    input wire [2:0] ex_rs3,
    input wire       ex_uses_rs3,
    input wire [2:0] ex_rd,
    input wire       ex_reg_write,
    input wire       ex_busy,

    // ------------------------------------------
    // WB stage destination register
    // ------------------------------------------
    input wire [2:0] wb_rd,
    input wire       wb_reg_write,

    // ------------------------------------------
    // Branch status
    // ------------------------------------------
    input wire branch_taken,

    // ------------------------------------------
    // HALT status
    // ------------------------------------------
    input wire wb_halt,
    output reg halted,

    // ------------------------------------------
    // Pipeline controls
    // ------------------------------------------
    output wire pc_stall,
    output wire if_id_stall,
    output wire id_ex_stall,
    output wire ex_wb_stall,

    output wire if_id_flush,
    output wire id_ex_flush,
    output wire ex_wb_flush,

    output wire fetch_enable,

    // ------------------------------------------
    // EX operand forwarding controls
    // ------------------------------------------
    output reg [1:0] forward_a,
    output reg [1:0] forward_b,
    output reg [1:0] forward_c
);

    // ==========================================
    // 1. RAW DATA HAZARD DETECTION
    // ==========================================

    wire hazard_rs1;
    wire hazard_rs2;
    wire hazard_rs3;
    wire data_hazard;

    assign hazard_rs1 =
        id_valid &&
        id_uses_rs1 &&
        ex_valid &&
        ex_reg_write &&
        (id_rs1 == ex_rd);

    assign hazard_rs2 =
        id_valid &&
        id_uses_rs2 &&
        ex_valid &&
        ex_reg_write &&
        (id_rs2 == ex_rd);

    assign hazard_rs3 =
        id_valid &&
        id_uses_rs3 &&
        ex_valid &&
        ex_reg_write &&
        (id_rs3 == ex_rd);

    assign data_hazard = hazard_rs1 || hazard_rs2 || hazard_rs3;


    // ==========================================
    // 2. WB -> EX FORWARDING
    // ==========================================

    // 00: Use register-file operand
    // 10: Forward from WB stage

    always @(*) begin
        forward_a = 2'b00;
        forward_b = 2'b00;
        forward_c = 2'b00;

        if (wb_valid && wb_reg_write) begin

            if (wb_rd == ex_rs1)
                forward_a = 2'b10;

            if (wb_rd == ex_rs2)
                forward_b = 2'b10;

            if (ex_uses_rs3 && (wb_rd == ex_rs3))
                forward_c = 2'b10;

        end
    end


    // ==========================================
    // 3. HALT MANAGEMENT
    // ==========================================

    // HALT commits only when it reaches WB.
    // This signal is combinational so younger pipeline
    // entries can be flushed on the same clock edge.

    wire halt_commit = wb_valid && wb_halt;

    always @(posedge clk) begin
        if (reset)
            halted <= 1'b0;
        else if (halt_commit)
            halted <= 1'b1;
    end


    // ==========================================
    // 4. PIPELINE STALL GENERATION
    // ==========================================

    // Stop fetch and decode during HALT commit as well.
    assign pc_stall =
        halted || halt_commit || ex_busy || data_hazard;

    assign if_id_stall =
        halted || halt_commit || ex_busy || data_hazard;

    // Hold ID/EX while the current EX operation
    // is still executing.
    assign id_ex_stall = ex_busy;

    // EX/WB is not stalled in the current design.
    assign ex_wb_stall = 1'b0;


    // ==========================================
    // 5. PIPELINE FLUSH GENERATION
    // ==========================================

    // Branch and HALT both discard younger instructions.
    // HALT in WB must flush IF/ID and ID/EX.
    // Do not flush EX/WB: the HALT instruction itself
    // must remain valid and commit.

    assign if_id_flush =
        branch_taken || halt_commit;

    assign id_ex_flush =
        branch_taken ||
        (data_hazard && !ex_busy) ||
        halt_commit;

    assign ex_wb_flush = 1'b0;


    // ==========================================
    // 6. FETCH CONTROL
    // ==========================================

    // Prevent another instruction from being fetched
    // during the HALT commit cycle.
    assign fetch_enable = !halted && !halt_commit;

endmodule

`default_nettype wire