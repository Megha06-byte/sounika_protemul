`default_nettype none

module id_ex_reg (
    input wire clk,
    input wire reset,
    input wire stall,
    input wire flush,

    // Instruction metadata
    input wire        dec_valid,
    input wire [7:0]  dec_pc,
    input wire [15:0] dec_instruction,
    input wire [7:0]  dec_task_id,

    // Register indices
    input wire [4:0] dec_opcode,
    input wire [2:0] dec_rd,
    input wire [2:0] dec_rs1,
    input wire [2:0] dec_rs2,
    input wire [2:0] dec_rs3,

    // Read operands and immediate
    input wire [15:0] dec_operand_a,
    input wire [15:0] dec_operand_b,
    input wire [15:0] dec_operand_c,
    input wire [7:0]  dec_imm8,

    // Register usage and writeback controls
    input wire dec_uses_rs1,
    input wire dec_uses_rs2,
    input wire dec_uses_rs3,
    input wire dec_reg_write,

    // Execution unit selection
    input wire [2:0] dec_unit_sel,
    input wire [3:0] dec_alu_op,

    // Pin controller controls
    input wire [1:0] dec_pin_op,
    input wire [7:0] dec_pin_mask,

    // Timing engine controls
    input wire [1:0] dec_timing_op,
    input wire [2:0] dec_pin_index,
    input wire [1:0] dec_wait_cond,

    // Branch controls
    input wire [1:0] dec_branch_op,
    input wire dec_branch_uses_reg,
    input wire dec_call,
    input wire dec_ret,

    // Waveform buffer controls
    input wire dec_wave_write,
    input wire dec_wave_commit,

    // Other controls
    input wire dec_wb_from_pin,
    input wire dec_halt,

    // Outputs to EX stage
    output reg        ex_valid,
    output reg [7:0]  ex_pc,
    output reg [15:0] ex_instruction,
    output reg [7:0]  ex_task_id,

    output reg [4:0] ex_opcode,
    output reg [2:0] ex_rd,
    output reg [2:0] ex_rs1,
    output reg [2:0] ex_rs2,
    output reg [2:0] ex_rs3,

    output reg [15:0] ex_operand_a,
    output reg [15:0] ex_operand_b,
    output reg [15:0] ex_operand_c,
    output reg [7:0] ex_imm8,

    output reg ex_uses_rs1,
    output reg ex_uses_rs2,
    output reg ex_uses_rs3,
    output reg ex_reg_write,

    output reg [2:0] ex_unit_sel,
    output reg [3:0] ex_alu_op,

    output reg [1:0] ex_pin_op,
    output reg [7:0] ex_pin_mask,

    output reg [1:0] ex_timing_op,
    output reg [2:0] ex_pin_index,
    output reg [1:0] ex_wait_cond,

    output reg [1:0] ex_branch_op,
    output reg ex_branch_uses_reg,
    output reg ex_call,
    output reg ex_ret,

    // Waveform buffer controls
    output reg ex_wave_write,
    output reg ex_wave_commit,

    // Other controls
    output reg ex_wb_from_pin,
    output reg ex_halt
);

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            ex_valid           <= 1'b0;
            ex_pc              <= 8'd0;
            ex_instruction     <= 16'd0;
            ex_task_id         <= 8'd0;
            ex_opcode          <= 5'd0;
            ex_rd              <= 3'd0;
            ex_rs1             <= 3'd0;
            ex_rs2             <= 3'd0;
            ex_rs3             <= 3'd0;
            ex_operand_a       <= 16'd0;
            ex_operand_b       <= 16'd0;
            ex_operand_c       <= 16'd0;
            ex_imm8            <= 8'd0;
            ex_uses_rs1        <= 1'b0;
            ex_uses_rs2        <= 1'b0;
            ex_uses_rs3        <= 1'b0;
            ex_reg_write       <= 1'b0;
            ex_unit_sel        <= 3'd0;
            ex_alu_op          <= 4'd0;
            ex_pin_op          <= 2'd0;
            ex_pin_mask        <= 8'd0;
            ex_timing_op       <= 2'd0;
            ex_pin_index       <= 3'd0;
            ex_wait_cond       <= 2'd0;
            ex_branch_op       <= 2'd0;
            ex_branch_uses_reg <= 1'b0;
            ex_call            <= 1'b0;
            ex_ret             <= 1'b0;
            ex_wave_write      <= 1'b0;
            ex_wave_commit     <= 1'b0;
            ex_wb_from_pin     <= 1'b0;
            ex_halt            <= 1'b0;
        end else if (flush) begin
            // Flush takes priority over stall; invalidate the pipeline entry.
            ex_valid           <= 1'b0;
            ex_pc              <= 8'd0;
            ex_instruction     <= 16'd0;
            ex_task_id         <= 8'd0;
            ex_opcode          <= 5'd0;
            ex_rd              <= 3'd0;
            ex_rs1             <= 3'd0;
            ex_rs2             <= 3'd0;
            ex_rs3             <= 3'd0;
            ex_operand_a       <= 16'd0;
            ex_operand_b       <= 16'd0;
            ex_operand_c       <= 16'd0;
            ex_imm8            <= 8'd0;
            ex_uses_rs1        <= 1'b0;
            ex_uses_rs2        <= 1'b0;
            ex_uses_rs3        <= 1'b0;
            ex_reg_write       <= 1'b0;
            ex_unit_sel        <= 3'd0;
            ex_alu_op          <= 4'd0;
            ex_pin_op          <= 2'd0;
            ex_pin_mask        <= 8'd0;
            ex_timing_op       <= 2'd0;
            ex_pin_index       <= 3'd0;
            ex_wait_cond       <= 2'd0;
            ex_branch_op       <= 2'd0;
            ex_branch_uses_reg <= 1'b0;
            ex_call            <= 1'b0;
            ex_ret             <= 1'b0;
            ex_wave_write      <= 1'b0;
            ex_wave_commit     <= 1'b0;
            ex_wb_from_pin     <= 1'b0;
            ex_halt            <= 1'b0;
        end else if (!stall) begin
            ex_valid           <= dec_valid;
            ex_pc              <= dec_pc;
            ex_instruction     <= dec_instruction;
            ex_task_id         <= dec_task_id;
            ex_opcode          <= dec_opcode;
            ex_rd              <= dec_rd;
            ex_rs1             <= dec_rs1;
            ex_rs2             <= dec_rs2;
            ex_rs3             <= dec_rs3;
            ex_operand_a       <= dec_operand_a;
            ex_operand_b       <= dec_operand_b;
            ex_operand_c       <= dec_operand_c;
            ex_imm8            <= dec_imm8;
            ex_uses_rs1        <= dec_uses_rs1;
            ex_uses_rs2        <= dec_uses_rs2;
            ex_uses_rs3        <= dec_uses_rs3;
            ex_reg_write       <= dec_reg_write;
            ex_unit_sel        <= dec_unit_sel;
            ex_alu_op          <= dec_alu_op;
            ex_pin_op          <= dec_pin_op;
            ex_pin_mask        <= dec_pin_mask;
            ex_timing_op       <= dec_timing_op;
            ex_pin_index       <= dec_pin_index;
            ex_wait_cond       <= dec_wait_cond;
            ex_branch_op       <= dec_branch_op;
            ex_branch_uses_reg <= dec_branch_uses_reg;
            ex_call            <= dec_call;
            ex_ret             <= dec_ret;
            ex_wave_write      <= dec_wave_write;
            ex_wave_commit     <= dec_wave_commit;
            ex_wb_from_pin     <= dec_wb_from_pin;
            ex_halt            <= dec_halt;
        end
    end
endmodule

`default_nettype wire