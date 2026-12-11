`include "defines.vh"

// Independent helper processor pipeline.
// The shared execution/resource-routing layer is instantiated once above
// both processor cores. This module owns IF, ID, ID/EX, register file,
// EX/WB and WB state for this processor only.
module processor_helper (
    input wire clk,
    input wire reset,

    // Private instruction-memory programming port.
    input wire prog_we,
    input wire [7:0] prog_addr,
    input wire [15:0] prog_data,
    input wire prog_clear,

    input wire [7:0] pin_open_drain,

    // ID/EX -> shared execution/resource-routing layer.
    output wire helper_ex_valid,
    output wire [2:0] helper_unit_sel,
    output wire [3:0] helper_alu_op,
    output wire [1:0] helper_branch_op,
    output wire helper_branch_uses_reg,
    output wire [1:0] helper_pin_op,
    output wire [7:0] helper_pin_mask,
    output wire [7:0] helper_pin_open_drain,
    output wire [1:0] helper_timing_op_in,
    output wire [2:0] helper_pin_index,
    output wire [1:0] helper_wait_cond,
    output wire helper_wave_write,
    output wire helper_wave_commit_in,
    output wire [4:0] helper_sample_opcode,
    output wire [2:0] helper_sample_rd,
    output wire [7:0] helper_sample_pc,
    output wire [15:0] helper_operand_a,
    output wire [15:0] helper_operand_b,
    output wire [7:0] helper_imm8,
    output wire helper_ex_allow_advance,

    // Shared execution layer -> this processor's EX/WB path.
    input wire helper_ex_complete,
    input wire helper_ex_result_valid,
    input wire [15:0] helper_ex_result_data,
    input wire [15:0] helper_ex_pin_read_data,
    input wire helper_ex_result_wb_from_pin,
    input wire helper_branch_taken,
    input wire [7:0] helper_branch_target,
    input wire helper_timing_busy,
    input wire helper_timing_active,
    input wire helper_timing_timeout_status,
    input wire helper_timing_error,
    input wire helper_wave_busy,
    input wire helper_wave_done,

    output wire halted,
    output reg faulted
);

    // ------------------------------ IF ------------------------------
    wire [7:0] fetch_pc;
    wire [15:0] fetch_instruction;
    wire fetch_valid;
    wire pc_stall;
    wire branch_taken;
    wire [7:0] branch_target;

    helper_fetch_stage u_fetch (
        .clk(clk), .reset(reset), .stall(pc_stall),
        .branch_taken(branch_taken), .branch_target(branch_target),
        .prog_we(prog_we), .prog_addr(prog_addr),
        .prog_data(prog_data), .prog_clear(prog_clear),
        .fetch_pc(fetch_pc), .fetch_instruction(fetch_instruction),
        .fetch_valid(fetch_valid)
    );

    // ---------------------------- IF/ID -----------------------------
    wire [7:0] id_pc;
    wire [15:0] id_instruction;
    wire id_valid;
    wire if_id_stall, if_id_flush;

    helper_if_id u_if_id (
        .clk(clk), .reset(reset), .stall(if_id_stall), .flush(if_id_flush),
        .if_pc(fetch_pc), .if_instruction(fetch_instruction),
        .if_valid(fetch_valid), .id_pc(id_pc),
        .id_instruction(id_instruction), .id_valid(id_valid)
    );

    // ------------------------------ ID ------------------------------
    wire [4:0] dec_opcode;
    wire [2:0] dec_rd, dec_rs1, dec_rs2;
    wire [7:0] dec_imm8;
    wire dec_valid, dec_illegal, dec_halt;
    wire dec_uses_rs1, dec_uses_rs2, dec_reg_write;
    wire [2:0] dec_unit_sel;
    wire [3:0] dec_alu_op;
    wire [1:0] dec_pin_op, dec_timing_op, dec_wait_cond, dec_branch_op;
    wire [7:0] dec_pin_mask;
    wire [2:0] dec_pin_index;
    wire dec_branch_uses_reg, dec_wb_from_pin;
    wire dec_wave_write, dec_wave_commit;

    helper_decoder u_decode (
        .instr(id_instruction), .opcode(dec_opcode), .rd(dec_rd),
        .rs1(dec_rs1), .rs2(dec_rs2), .imm8(dec_imm8),
        .valid(dec_valid), .illegal(dec_illegal), .halt(dec_halt),
        .uses_rs1(dec_uses_rs1), .uses_rs2(dec_uses_rs2),
        .reg_write(dec_reg_write), .unit_sel(dec_unit_sel),
        .alu_op(dec_alu_op), .pin_op(dec_pin_op),
        .pin_mask(dec_pin_mask), .timing_op(dec_timing_op),
        .pin_index(dec_pin_index), .wait_cond(dec_wait_cond),
        .branch_op(dec_branch_op), .branch_uses_reg(dec_branch_uses_reg),
        .wb_from_pin(dec_wb_from_pin),
        .wave_write(dec_wave_write), .wave_commit(dec_wave_commit)
    );

    wire [15:0] rf_data1, rf_data2;
    wire [2:0] wb_rd;
    wire [2:0] rf_waddr;
    wire [15:0] wb_data;
    wire wb_valid, wb_reg_write, wb_from_pin, wb_halt;
    wire rf_we;

    helper_register_file u_regfile (
        .clk(clk), .reset(reset), .rs1(dec_rs1), .rs2(dec_rs2),
        .read_data1(rf_data1), .read_data2(rf_data2),
        .rd(rf_waddr), .write_data(wb_data), .reg_write(rf_we)
    );

    // WB-to-ID bypass.
    wire [15:0] id_operand_a =
        (wb_valid && wb_reg_write && (wb_rd == dec_rs1)) ? wb_data : rf_data1;
    wire [15:0] id_operand_b =
        (wb_valid && wb_reg_write && (wb_rd == dec_rs2)) ? wb_data : rf_data2;

    // ---------------------------- ID/EX -----------------------------
    wire ex_valid;
    wire [7:0] ex_pc;
    wire [15:0] ex_instruction;
    wire [4:0] ex_opcode;
    wire [2:0] ex_rd, ex_rs1, ex_rs2;
    wire [15:0] ex_operand_a, ex_operand_b;
    wire [7:0] ex_imm8;
    wire ex_uses_rs1, ex_uses_rs2, ex_reg_write;
    wire [2:0] ex_unit_sel;
    wire [3:0] ex_alu_op;
    wire [1:0] ex_pin_op, ex_timing_op, ex_wait_cond, ex_branch_op;
    wire [7:0] ex_pin_mask;
    wire [2:0] ex_pin_index;
    wire ex_branch_uses_reg, ex_wb_from_pin, ex_halt;
    wire ex_wave_write, ex_wave_commit;
    wire id_ex_stall, id_ex_flush;

    // Local CALL/RET return-address stack.
    reg [7:0] return_stack [0:7];
    reg [3:0] return_stack_count;
    wire [2:0] return_stack_top_index = return_stack_count[2:0] - 3'd1;
    wire ex_call = ex_valid && (ex_opcode == `OP_CALL);
    wire ex_ret  = ex_valid && (ex_opcode == `OP_RET);
    wire call_overflow = ex_call && (return_stack_count == 4'd8);
    wire ret_underflow = ex_ret && (return_stack_count == 4'd0);
    wire stack_fault = call_overflow || ret_underflow;
    wire call_redirect = ex_call && !call_overflow;
    wire ret_redirect = ex_ret && !ret_underflow;

    // Branches from the EX datapath and CALL/RET are resolved locally.
    wire effective_branch_taken = helper_branch_taken || call_redirect || ret_redirect;
    wire [7:0] effective_branch_target =
        call_redirect ? ex_imm8 :
        ret_redirect ? return_stack[return_stack_top_index] :
        helper_branch_target;
    assign branch_taken = effective_branch_taken;
    assign branch_target = effective_branch_target;

    helper_id_ex u_id_ex (
        .clk(clk), .reset(reset), .stall(id_ex_stall), .flush(id_ex_flush),
        .dec_valid(id_valid && dec_valid && !dec_illegal),
        .dec_pc(id_pc), .dec_instruction(id_instruction),
        .dec_opcode(dec_opcode), .dec_rd(dec_rd), .dec_rs1(dec_rs1),
        .dec_rs2(dec_rs2), .dec_operand_a(id_operand_a),
        .dec_operand_b(id_operand_b), .dec_imm8(dec_imm8),
        .dec_uses_rs1(dec_uses_rs1), .dec_uses_rs2(dec_uses_rs2),
        .dec_reg_write(dec_reg_write), .dec_unit_sel(dec_unit_sel),
        .dec_alu_op(dec_alu_op), .dec_pin_op(dec_pin_op),
        .dec_pin_mask(dec_pin_mask), .dec_timing_op(dec_timing_op),
        .dec_pin_index(dec_pin_index), .dec_wait_cond(dec_wait_cond),
        .dec_branch_op(dec_branch_op),
        .dec_branch_uses_reg(dec_branch_uses_reg),
        .dec_wb_from_pin(dec_wb_from_pin), .dec_halt(dec_halt),
        .dec_wave_write(dec_wave_write), .dec_wave_commit(dec_wave_commit),
        .ex_valid(ex_valid), .ex_pc(ex_pc), .ex_instruction(ex_instruction),
        .ex_opcode(ex_opcode), .ex_rd(ex_rd), .ex_rs1(ex_rs1), .ex_rs2(ex_rs2),
        .ex_operand_a(ex_operand_a), .ex_operand_b(ex_operand_b),
        .ex_imm8(ex_imm8), .ex_uses_rs1(ex_uses_rs1),
        .ex_uses_rs2(ex_uses_rs2), .ex_reg_write(ex_reg_write),
        .ex_unit_sel(ex_unit_sel), .ex_alu_op(ex_alu_op),
        .ex_pin_op(ex_pin_op), .ex_pin_mask(ex_pin_mask),
        .ex_timing_op(ex_timing_op), .ex_pin_index(ex_pin_index),
        .ex_wait_cond(ex_wait_cond), .ex_branch_op(ex_branch_op),
        .ex_branch_uses_reg(ex_branch_uses_reg),
        .ex_wb_from_pin(ex_wb_from_pin), .ex_halt(ex_halt),
        .ex_wave_write(ex_wave_write), .ex_wave_commit(ex_wave_commit)
    );

    // EX operands: LDI and LDIH are immediate-format exceptions.
    wire [15:0] ex_forwarded_a =
        (wb_valid && wb_reg_write && (wb_rd == ex_rs1)) ? wb_data : ex_operand_a;
    wire [15:0] ex_forwarded_b =
        (wb_valid && wb_reg_write && (wb_rd == ex_rs2)) ? wb_data : ex_operand_b;
    wire [15:0] ex_exec_operand_a =
        (ex_opcode == `OP_LDI) ? {8'd0, ex_imm8} : ex_forwarded_a;
    wire [15:0] ex_exec_operand_b =
        (ex_opcode == `OP_LDIH) ? {ex_imm8, 8'd0} : ex_forwarded_b;

    // Export ID/EX payload to the shared execution layer.
    assign helper_ex_valid = ex_valid;
    assign helper_unit_sel = ex_unit_sel;
    assign helper_alu_op = ex_alu_op;
    assign helper_branch_op = ex_branch_op;
    assign helper_branch_uses_reg = ex_branch_uses_reg;
    assign helper_pin_op = ex_pin_op;
    assign helper_pin_mask = ex_pin_mask;
    assign helper_pin_open_drain = pin_open_drain;
    assign helper_timing_op_in = ex_timing_op;
    assign helper_pin_index = ex_pin_index;
    assign helper_wait_cond = ex_wait_cond;
    assign helper_wave_write = ex_wave_write;
    assign helper_wave_commit_in = ex_wave_commit;
    assign helper_sample_opcode = ex_opcode;
    assign helper_sample_rd = ex_rd;
    assign helper_sample_pc = ex_pc;
    assign helper_operand_a = ex_exec_operand_a;
    assign helper_operand_b = ex_exec_operand_b;
    assign helper_imm8 = ex_imm8;
    assign helper_ex_allow_advance = 1'b1;

    wire c_exwb_stall, c_exwb_flush;

    // ---------------------------- EX/WB + WB ------------------------
    wire ex_busy = ex_valid && !helper_ex_complete;
    helper_writeback u_helper_writeback (
        .clk(clk), .reset(reset),
        .wb_stall(c_exwb_stall), .wb_flush(c_exwb_flush),
        .ex_result_valid(helper_ex_result_valid),
        .ex_result_rd(ex_rd),
        .ex_result_reg_write(ex_reg_write),
        .ex_result_wb_from_pin(helper_ex_result_wb_from_pin),
        .ex_result_data(helper_ex_result_data),
        .ex_pin_read_data(helper_ex_pin_read_data),
        .ex_result_halt(ex_halt),
        .rf_we(rf_we), .rf_waddr(rf_waddr), .rf_wdata(wb_data),
        .wb_valid(wb_valid), .wb_rd(wb_rd), .wb_reg_write(wb_reg_write),
        .wb_from_pin(wb_from_pin), .wb_halt(wb_halt)
    );

    // ---------------------- Hazards and control ----------------------
    wire h_pc_stall, h_if_stall, h_idex_stall;
    wire h_if_flush, h_idex_flush;
    wire [1:0] unused_forward_a, unused_forward_b;
    hazard_unit u_hazards (
        .id_valid(id_valid && dec_valid && !dec_illegal),
        .id_rs1(dec_rs1), .id_rs2(dec_rs2),
        .id_uses_rs1(dec_uses_rs1), .id_uses_rs2(dec_uses_rs2),
        .ex_valid(ex_valid), .ex_rd(ex_rd), .ex_reg_write(ex_reg_write),
        .ex_busy(ex_busy), .wb_valid(wb_valid), .wb_rd(wb_rd),
        .wb_reg_write(wb_reg_write),
        .branch_taken(effective_branch_taken),
        .ex_rs1(ex_rs1), .ex_rs2(ex_rs2),
        .pc_stall(h_pc_stall), .if_id_stall(h_if_stall),
        .id_ex_stall(h_idex_stall), .if_id_flush(h_if_flush),
        .id_ex_flush(h_idex_flush), .forward_a(unused_forward_a),
        .forward_b(unused_forward_b)
    );

    wire control_halted;
    wire c_pc_stall, c_if_stall, c_idex_stall;
    wire c_if_flush, c_idex_flush, fetch_enable;
    helper_control_unit u_control (
        .clk(clk), .reset(reset), .id_valid(id_valid),
        .ex_valid(ex_valid), .wb_valid(wb_valid),
        .ex_busy(ex_busy), .ex_complete(helper_ex_complete),
        .branch_taken(effective_branch_taken),
        .id_halt(dec_halt && id_valid), .wb_halt(wb_halt),
        .hazard_pc_stall(h_pc_stall), .hazard_if_id_stall(h_if_stall),
        .hazard_id_ex_stall(h_idex_stall),
        .hazard_if_id_flush(h_if_flush), .hazard_id_ex_flush(h_idex_flush),
        .pc_stall(c_pc_stall), .if_id_stall(c_if_stall),
        .id_ex_stall(c_idex_stall), .ex_wb_stall(c_exwb_stall),
        .if_id_flush(c_if_flush), .id_ex_flush(c_idex_flush),
        .ex_wb_flush(c_exwb_flush), .fetch_enable(fetch_enable),
        .halted(control_halted)
    );

    integer stack_i;
    always @(posedge clk) begin
        if (reset) begin
            return_stack_count <= 4'd0;
            for (stack_i = 0; stack_i < 8; stack_i = stack_i + 1)
                return_stack[stack_i] <= 8'd0;
        end else begin
            if (call_redirect) begin
                return_stack[return_stack_count[2:0]] <= ex_pc + 8'd1;
                return_stack_count <= return_stack_count + 1'b1;
            end else if (ret_redirect) begin
                return_stack_count <= return_stack_count - 1'b1;
            end
        end
    end

    always @(posedge clk) begin
        if (reset)
            faulted <= 1'b0;
        else if ((id_valid && dec_illegal) || stack_fault)
            faulted <= 1'b1;
    end

    assign pc_stall = c_pc_stall || prog_we || prog_clear || ex_halt || faulted;
    assign if_id_stall = c_if_stall || prog_we || prog_clear || ex_halt || faulted;
    assign id_ex_stall = c_idex_stall;
    assign if_id_flush = c_if_flush || ex_halt ||
                         (id_valid && dec_illegal) || stack_fault;
    assign id_ex_flush = c_idex_flush || ex_halt ||
                         (id_valid && dec_illegal) || stack_fault;
    assign halted = control_halted || faulted;

endmodule