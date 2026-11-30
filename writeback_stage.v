module writeback_stage (
    input wire        wb_valid,
    input wire        wb_reg_write,
    input wire [2:0]  wb_rd,

    input wire [1:0]  wb_result_sel,

    input wire [15:0] wb_exec_data,
    input wire [15:0] wb_pin_data,
    input wire [15:0] wb_ram_data,

    output wire       rf_we,
    output wire [2:0] rf_waddr,
    output wire [15:0] rf_wdata
);

    localparam WB_EXEC = 2'b00;
    localparam WB_PIN  = 2'b01;
    localparam WB_RAM  = 2'b10;

    reg [15:0] selected_data;

    always @(*) begin
        case (wb_result_sel)
            WB_EXEC: selected_data = wb_exec_data;
            WB_PIN:  selected_data = wb_pin_data;
            WB_RAM:  selected_data = wb_ram_data;
            default: selected_data = 16'd0;
        endcase
    end

    assign rf_we    = wb_valid && wb_reg_write;
    assign rf_waddr = wb_rd;
    assign rf_wdata = selected_data;

endmodule