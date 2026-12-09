module program_counter (
    input  wire       clk,
    input  wire       reset,

    input  wire       stall,

    input  wire       branch_taken,
    input  wire [7:0] branch_target,

    output reg  [7:0] pc
);

    always @(posedge clk) begin
        if (reset) begin
            pc <= 8'd0;
        end
        else if (branch_taken) begin
            // Redirect has priority over stall.
            pc <= branch_target;
        end
        else if (stall) begin
            pc <= pc;
        end
        else begin
            pc <= pc + 8'd1;
        end
    end

endmodule