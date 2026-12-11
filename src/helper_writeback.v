// Helper processor writeback path.
// Captures the helper EX result in its own EX/WB pipeline register,
// selects execution vs GPIO pin-read data, and drives only the helper
// register file write port.
module helper_writeback (
    input wire clk,
    input wire reset,

    // Pipeline control for the helper EX/WB register.
    input wire wb_stall,
    input wire wb_flush,

    // Results and metadata from helper_execution_stage / helper ID/EX.
    input wire        ex_result_valid,
    input wire [2:0]  ex_result_rd,
    input wire        ex_result_reg_write,
    input wire        ex_result_wb_from_pin,
    input wire [15:0] ex_result_data,
    input wire [15:0] ex_pin_read_data,
    input wire        ex_result_halt,

    // Helper register-file write interface.
    output wire        rf_we,
    output wire [2:0]  rf_waddr,
    output wire [15:0] rf_wdata,

    // Writeback-stage status for helper hazard/control logic.
    output wire        wb_valid,
    output wire [2:0]  wb_rd,
    output wire        wb_reg_write,
    output wire        wb_from_pin,
    output wire        wb_halt
);

    // EX/WB pipeline-register outputs.
    wire [15:0] wb_exec_data;
    wire [15:0] wb_pin_data;

    // The current helper ISA writes either an execution result or a
    // GPIO pin-read result. RAM selection is not used in this path.
    wire [1:0] wb_result_sel;

    localparam WB_EXEC = 2'b00;
    localparam WB_PIN  = 2'b01;

    assign wb_result_sel = wb_from_pin ? WB_PIN : WB_EXEC;

    ex_wb_reg u_helper_ex_wb (
        .clk                   (clk),
        .reset                 (reset),
        .stall                 (wb_stall),
        .flush                 (wb_flush),

        .ex_result_valid       (ex_result_valid),
        .ex_result_rd          (ex_result_rd),
        .ex_result_reg_write   (ex_result_reg_write),
        .ex_result_wb_from_pin (ex_result_wb_from_pin),
        .ex_result_data        (ex_result_data),
        .ex_pin_read_data      (ex_pin_read_data),
        .ex_result_halt        (ex_result_halt),

        .wb_valid              (wb_valid),
        .wb_rd                 (wb_rd),
        .wb_reg_write          (wb_reg_write),
        .wb_from_pin           (wb_from_pin),
        .wb_result_data        (wb_exec_data),
        .wb_pin_read_data      (wb_pin_data),
        .wb_halt               (wb_halt)
    );

    writeback_stage u_helper_writeback_stage (
        .wb_valid       (wb_valid),
        .wb_reg_write   (wb_reg_write),
        .wb_rd          (wb_rd),
        .wb_result_sel  (wb_result_sel),
        .wb_exec_data   (wb_exec_data),
        .wb_pin_data    (wb_pin_data),
        .wb_ram_data    (16'd0),

        .rf_we          (rf_we),
        .rf_waddr       (rf_waddr),
        .rf_wdata       (rf_wdata)
    );

endmodule