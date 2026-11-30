module ex_wb_reg (
    input wire clk,
    input wire reset,

    input wire stall,
    input wire flush,

    // Results from EX
    input wire        ex_result_valid,
    input wire [2:0]  ex_result_rd,
    input wire        ex_result_reg_write,
    input wire        ex_result_wb_from_pin,

    input wire [15:0] ex_result_data,
    input wire [15:0] ex_pin_read_data,

    input wire ex_result_halt,

    // ==================================
    // Outputs to WB stage
    // ==================================

    output reg        wb_valid,
    output reg [2:0]  wb_rd,
    output reg        wb_reg_write,
    output reg        wb_from_pin,

    output reg [15:0] wb_result_data,
    output reg [15:0] wb_pin_read_data,

    output reg wb_halt
);

    always @(posedge clk) begin
        if (reset || flush) begin
            wb_valid         <= 1'b0;
            wb_rd            <= 3'd0;
            wb_reg_write     <= 1'b0;
            wb_from_pin      <= 1'b0;

            wb_result_data   <= 16'd0;
            wb_pin_read_data <= 16'd0;

            wb_halt          <= 1'b0;
        end
        else if (!stall) begin
            wb_valid         <= ex_result_valid;
            wb_rd            <= ex_result_rd;
            wb_reg_write     <= ex_result_reg_write;
            wb_from_pin      <= ex_result_wb_from_pin;

            wb_result_data   <= ex_result_data;
            wb_pin_read_data <= ex_pin_read_data;

            wb_halt          <= ex_result_halt;
        end
    end

endmodule