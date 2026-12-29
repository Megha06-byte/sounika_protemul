
`default_nettype none

module ex_wb_reg (
    input  wire        clk,
    input  wire        reset,
    input  wire        stall,
    input  wire        flush,

    // EX -> WB
    input  wire        ex_result_valid,
    input  wire [2:0]  ex_result_rd,
    input  wire        ex_result_reg_write,
    input  wire [1:0]  ex_result_sel,

    input  wire [15:0] ex_result_data,
    input  wire [15:0] ex_pin_read_data,
    input  wire [15:0] ex_ram_read_data,

    input  wire        ex_result_halt,
    input  wire [7:0]  ex_task_id,

    // WB stage
    output reg         wb_valid,
    output reg  [2:0]  wb_rd,
    output reg         wb_reg_write,
    output reg  [1:0]  wb_result_sel,

    output reg  [15:0] wb_result_data,
    output reg  [15:0] wb_pin_read_data,
    output reg  [15:0] wb_ram_read_data,

    output reg         wb_halt,
    output reg  [7:0]  wb_task_id
);

    always @(posedge clk) begin
        if (reset) begin
            wb_valid          <= 1'b0;
            wb_rd             <= 3'd0;
            wb_reg_write      <= 1'b0;
            wb_result_sel     <= 2'b00;

            wb_result_data    <= 16'd0;
            wb_pin_read_data  <= 16'd0;
            wb_ram_read_data  <= 16'd0;

            wb_halt           <= 1'b0;
            wb_task_id        <= 8'd0;
        end
        else if (flush) begin
            // Invalidate the pipeline entry.
            wb_valid     <= 1'b0;
            wb_reg_write <= 1'b0;
            wb_halt      <= 1'b0;
        end
        else if (!stall) begin
            wb_valid          <= ex_result_valid;
            wb_rd             <= ex_result_rd;
            wb_reg_write      <= ex_result_reg_write;
            wb_result_sel     <= ex_result_sel;

            wb_result_data    <= ex_result_data;
            wb_pin_read_data  <= ex_pin_read_data;
            wb_ram_read_data  <= ex_ram_read_data;

            wb_halt           <= ex_result_halt;
            wb_task_id        <= ex_task_id;
        end
        // If stalled, retain the existing WB entry.
    end

endmodule

`default_nettype wire
