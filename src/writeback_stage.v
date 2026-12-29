
`default_nettype none

module writeback_stage (
    input  wire        wb_valid,
    input  wire        wb_reg_write,
    input  wire [2:0]  wb_rd,

    input  wire [1:0]  wb_result_sel,

    input  wire [15:0] wb_exec_data,
    input  wire [15:0] wb_pin_data,
    input  wire [15:0] wb_ram_data,

    output wire        rf_we,
    output wire [2:0]  rf_waddr,
    output wire [15:0] rf_wdata
);

    localparam [1:0] WB_EXEC = 2'b00;
    localparam [1:0] WB_PIN  = 2'b01;
    localparam [1:0] WB_RAM  = 2'b10;

    reg [15:0] selected_data;
    reg        sel_valid;

    always @(*) begin
        selected_data = 16'd0;
        sel_valid     = 1'b0;

        case (wb_result_sel)
            WB_EXEC: begin
                selected_data = wb_exec_data;
                sel_valid     = 1'b1;
            end

            WB_PIN: begin
                selected_data = wb_pin_data;
                sel_valid     = 1'b1;
            end

            WB_RAM: begin
                selected_data = wb_ram_data;
                sel_valid     = 1'b1;
            end

            default: begin
                selected_data = 16'd0;
                sel_valid     = 1'b0;
            end
        endcase
    end

    assign rf_we    = wb_valid && wb_reg_write && sel_valid;
    assign rf_waddr = wb_rd;
    assign rf_wdata = selected_data;

endmodule

`default_nettype wire
