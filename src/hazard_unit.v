module hazard_unit (
    // ------------------------------------------
    // ID stage source registers
    // ------------------------------------------

    input wire       id_valid,
    input wire [2:0] id_rs1,
    input wire [2:0] id_rs2,
    input wire       id_uses_rs1,
    input wire       id_uses_rs2,

    // ------------------------------------------
    // EX stage destination
    // ------------------------------------------

    input wire       ex_valid,
    input wire [2:0] ex_rd,
    input wire       ex_reg_write,
    input wire       ex_busy,

    // ------------------------------------------
    // WB stage destination
    // ------------------------------------------

    input wire       wb_valid,
    input wire [2:0] wb_rd,
    input wire       wb_reg_write,

    // Branch resolution
    input wire branch_taken,

    // ------------------------------------------
    // Pipeline controls
    // ------------------------------------------

    output wire pc_stall,
    output wire if_id_stall,
    output wire id_ex_stall,

    output wire if_id_flush,
    output wire id_ex_flush,

    // ------------------------------------------
    // EX operand forwarding controls
    // ------------------------------------------

    input wire [2:0] ex_rs1,
    input wire [2:0] ex_rs2,

    output reg [1:0] forward_a,
    output reg [1:0] forward_b
);

    // ------------------------------------------
    // RAW hazard detection
    // ------------------------------------------

    wire hazard_rs1;
    wire hazard_rs2;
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

    assign data_hazard = hazard_rs1 || hazard_rs2;

    // ------------------------------------------
    // Pipeline stall and flush generation
    // ------------------------------------------

    assign pc_stall =
        ex_busy || data_hazard;

    assign if_id_stall =
        ex_busy || data_hazard;

    // Hold ID/EX only while EX itself is busy.
    assign id_ex_stall = ex_busy;

    // A data hazard inserts a bubble into EX.
    // A taken branch also discards the younger ID instruction.
    assign id_ex_flush =
        data_hazard || branch_taken;

    // Discard the fetched younger instruction on branch.
    assign if_id_flush = branch_taken;

    // ------------------------------------------
    // WB -> EX forwarding
    // ------------------------------------------

    always @(*) begin

        forward_a = 2'b00;
        forward_b = 2'b00;

        if (wb_valid && wb_reg_write) begin

            if (wb_rd == ex_rs1)
                forward_a = 2'b10;

            if (wb_rd == ex_rs2)
                forward_b = 2'b10;

        end

    end

endmodule