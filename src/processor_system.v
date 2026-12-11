`default_nettype none

// Dual-core system integration.
// Exactly one execution instance owns both execution stages and all shared
// resource arbiters. Each processor retains its own pipeline and writeback.
module processor_system (
    input  wire clk,
    input  wire reset,

    // Independent instruction-memory programming interfaces.
    input  wire        main_prog_we,
    input  wire [7:0]  main_prog_addr,
    input  wire [15:0] main_prog_data,
    input  wire        main_prog_clear,

    input  wire        helper_prog_we,
    input  wire [7:0]  helper_prog_addr,
    input  wire [15:0] helper_prog_data,
    input  wire        helper_prog_clear,

    // Physical GPIO interface.
    input  wire [7:0]  pin_in,
    input  wire [7:0]  pin_open_drain,
    output wire [7:0]  pin_out,
    output wire [7:0]  pin_oe,
    output wire [7:0]  pin_drive,
    output wire [7:0]  pin_drive_enable,

    // Per-processor status.
    output wire main_halted,
    output wire main_faulted,
    output wire helper_halted,
    output wire helper_faulted,

    // Shared timing status routed to the owning processor by execution.
    output wire timing_busy,
    output wire timing_timeout,
    output wire timing_error,

    // Shared waveform status.
    output wire [4:0] wave_level,
    output wire wave_gpio_owned
);

    wire [7:0] pin_sampled_internal;

    // ------------------------------------------------------------
    // Main processor <-> execution interface
    // ------------------------------------------------------------
    wire main_ex_valid;
    wire [2:0] main_unit_sel;
    wire [3:0] main_alu_op;
    wire [1:0] main_branch_op;
    wire main_branch_uses_reg;
    wire [1:0] main_pin_op;
    wire [7:0] main_pin_mask, main_pin_open_drain;
    wire [1:0] main_timing_op_in;
    wire [2:0] main_pin_index;
    wire [1:0] main_wait_cond;
    wire main_wave_write, main_wave_commit_in;
    wire [4:0] main_sample_opcode;
    wire [2:0] main_sample_rd;
    wire [7:0] main_sample_pc;
    wire [15:0] main_operand_a, main_operand_b;
    wire [7:0] main_imm8;
    wire main_ex_allow_advance;

    wire main_ex_complete, main_ex_result_valid;
    wire [15:0] main_ex_result_data, main_ex_pin_read_data;
    wire main_ex_result_wb_from_pin;
    wire main_branch_taken;
    wire [7:0] main_branch_target;
    wire main_timing_busy, main_timing_active;
    wire main_timing_timeout_status, main_timing_error;
    wire main_wave_busy, main_wave_done;

    // ------------------------------------------------------------
    // Helper processor <-> execution interface
    // ------------------------------------------------------------
    wire helper_ex_valid;
    wire [2:0] helper_unit_sel;
    wire [3:0] helper_alu_op;
    wire [1:0] helper_branch_op;
    wire helper_branch_uses_reg;
    wire [1:0] helper_pin_op;
    wire [7:0] helper_pin_mask, helper_pin_open_drain;
    wire [1:0] helper_timing_op_in;
    wire [2:0] helper_pin_index;
    wire [1:0] helper_wait_cond;
    wire helper_wave_write, helper_wave_commit_in;
    wire [4:0] helper_sample_opcode;
    wire [2:0] helper_sample_rd;
    wire [7:0] helper_sample_pc;
    wire [15:0] helper_operand_a, helper_operand_b;
    wire [7:0] helper_imm8;
    wire helper_ex_allow_advance;

    wire helper_ex_complete, helper_ex_result_valid;
    wire [15:0] helper_ex_result_data, helper_ex_pin_read_data;
    wire helper_ex_result_wb_from_pin;
    wire helper_branch_taken;
    wire [7:0] helper_branch_target;
    wire helper_timing_busy, helper_timing_active;
    wire helper_timing_timeout_status, helper_timing_error;
    wire helper_wave_busy, helper_wave_done;

    // ------------------------------------------------------------
    // Main pipeline: IF -> ID -> ID/EX -> EX (shared layer) -> WB
    // ------------------------------------------------------------
    processor_main u_processor_main (
        .clk(clk), .reset(reset),
        .prog_we(main_prog_we), .prog_addr(main_prog_addr),
        .prog_data(main_prog_data), .prog_clear(main_prog_clear),
        .pin_open_drain(pin_open_drain),

        .main_ex_valid(main_ex_valid),
        .main_unit_sel(main_unit_sel), .main_alu_op(main_alu_op),
        .main_branch_op(main_branch_op),
        .main_branch_uses_reg(main_branch_uses_reg),
        .main_pin_op(main_pin_op), .main_pin_mask(main_pin_mask),
        .main_pin_open_drain(main_pin_open_drain),
        .main_timing_op_in(main_timing_op_in),
        .main_pin_index(main_pin_index), .main_wait_cond(main_wait_cond),
        .main_wave_write(main_wave_write),
        .main_wave_commit_in(main_wave_commit_in),
        .main_sample_opcode(main_sample_opcode), .main_sample_rd(main_sample_rd),
        .main_sample_pc(main_sample_pc), .main_operand_a(main_operand_a),
        .main_operand_b(main_operand_b), .main_imm8(main_imm8),
        .main_ex_allow_advance(main_ex_allow_advance),

        .main_ex_complete(main_ex_complete),
        .main_ex_result_valid(main_ex_result_valid),
        .main_ex_result_data(main_ex_result_data),
        .main_ex_pin_read_data(main_ex_pin_read_data),
        .main_ex_result_wb_from_pin(main_ex_result_wb_from_pin),
        .main_branch_taken(main_branch_taken),
        .main_branch_target(main_branch_target),
        .main_timing_busy(main_timing_busy),
        .main_timing_active(main_timing_active),
        .main_timing_timeout_status(main_timing_timeout_status),
        .main_timing_error(main_timing_error),
        .main_wave_busy(main_wave_busy), .main_wave_done(main_wave_done),
        .halted(main_halted), .faulted(main_faulted)
    );

    // ------------------------------------------------------------
    // Helper pipeline: independent IF -> ID -> ID/EX -> EX -> WB
    // ------------------------------------------------------------
    processor_helper u_processor_helper (
        .clk(clk), .reset(reset),
        .prog_we(helper_prog_we), .prog_addr(helper_prog_addr),
        .prog_data(helper_prog_data), .prog_clear(helper_prog_clear),
        .pin_open_drain(pin_open_drain),

        .helper_ex_valid(helper_ex_valid),
        .helper_unit_sel(helper_unit_sel), .helper_alu_op(helper_alu_op),
        .helper_branch_op(helper_branch_op),
        .helper_branch_uses_reg(helper_branch_uses_reg),
        .helper_pin_op(helper_pin_op), .helper_pin_mask(helper_pin_mask),
        .helper_pin_open_drain(helper_pin_open_drain),
        .helper_timing_op_in(helper_timing_op_in),
        .helper_pin_index(helper_pin_index), .helper_wait_cond(helper_wait_cond),
        .helper_wave_write(helper_wave_write),
        .helper_wave_commit_in(helper_wave_commit_in),
        .helper_sample_opcode(helper_sample_opcode), .helper_sample_rd(helper_sample_rd),
        .helper_sample_pc(helper_sample_pc), .helper_operand_a(helper_operand_a),
        .helper_operand_b(helper_operand_b), .helper_imm8(helper_imm8),
        .helper_ex_allow_advance(helper_ex_allow_advance),

        .helper_ex_complete(helper_ex_complete),
        .helper_ex_result_valid(helper_ex_result_valid),
        .helper_ex_result_data(helper_ex_result_data),
        .helper_ex_pin_read_data(helper_ex_pin_read_data),
        .helper_ex_result_wb_from_pin(helper_ex_result_wb_from_pin),
        .helper_branch_taken(helper_branch_taken),
        .helper_branch_target(helper_branch_target),
        .helper_timing_busy(helper_timing_busy),
        .helper_timing_active(helper_timing_active),
        .helper_timing_timeout_status(helper_timing_timeout_status),
        .helper_timing_error(helper_timing_error),
        .helper_wave_busy(helper_wave_busy), .helper_wave_done(helper_wave_done),
        .halted(helper_halted), .faulted(helper_faulted)
    );

    // ------------------------------------------------------------
    // ONE shared execution layer: both EX stages + resource arbiters
    // ------------------------------------------------------------
    execution u_execution (
        .clk(clk), .reset(reset),

        .main_ex_valid(main_ex_valid),
        .main_unit_sel(main_unit_sel), .main_alu_op(main_alu_op),
        .main_branch_op(main_branch_op),
        .main_branch_uses_reg(main_branch_uses_reg),
        .main_pin_op(main_pin_op), .main_pin_mask(main_pin_mask),
        .main_pin_open_drain(main_pin_open_drain),
        .main_timing_op_in(main_timing_op_in),
        .main_pin_index(main_pin_index), .main_wait_cond(main_wait_cond),
        .main_wave_write(main_wave_write),
        .main_wave_commit_in(main_wave_commit_in),
        .main_sample_opcode(main_sample_opcode), .main_sample_rd(main_sample_rd),
        .main_sample_pc(main_sample_pc), .main_operand_a(main_operand_a),
        .main_operand_b(main_operand_b), .main_imm8(main_imm8),
        .main_ex_allow_advance(main_ex_allow_advance),

        .helper_ex_valid(helper_ex_valid),
        .helper_unit_sel(helper_unit_sel), .helper_alu_op(helper_alu_op),
        .helper_branch_op(helper_branch_op),
        .helper_branch_uses_reg(helper_branch_uses_reg),
        .helper_pin_op(helper_pin_op), .helper_pin_mask(helper_pin_mask),
        .helper_pin_open_drain(helper_pin_open_drain),
        .helper_timing_op_in(helper_timing_op_in),
        .helper_pin_index(helper_pin_index), .helper_wait_cond(helper_wait_cond),
        .helper_wave_write(helper_wave_write),
        .helper_wave_commit_in(helper_wave_commit_in),
        .helper_sample_opcode(helper_sample_opcode), .helper_sample_rd(helper_sample_rd),
        .helper_sample_pc(helper_sample_pc), .helper_operand_a(helper_operand_a),
        .helper_operand_b(helper_operand_b), .helper_imm8(helper_imm8),
        .helper_ex_allow_advance(helper_ex_allow_advance),

        .pin_in(pin_in), .pin_open_drain(pin_open_drain),
        .pin_sampled(pin_sampled_internal),
        .pin_out(pin_out), .pin_oe(pin_oe),
        .pin_drive(pin_drive), .pin_drive_enable(pin_drive_enable),

        .main_ex_complete(main_ex_complete),
        .main_ex_result_valid(main_ex_result_valid),
        .main_ex_result_data(main_ex_result_data),
        .main_ex_pin_read_data(main_ex_pin_read_data),
        .main_ex_result_wb_from_pin(main_ex_result_wb_from_pin),
        .main_timing_busy(main_timing_busy),
        .main_timing_active(main_timing_active),
        .main_timing_timeout_status(main_timing_timeout_status),
        .main_timing_error(main_timing_error),
        .main_wave_busy(main_wave_busy), .main_wave_done(main_wave_done),
        .main_branch_taken(main_branch_taken),
        .main_branch_target(main_branch_target),

        .helper_ex_complete(helper_ex_complete),
        .helper_ex_result_valid(helper_ex_result_valid),
        .helper_ex_result_data(helper_ex_result_data),
        .helper_ex_pin_read_data(helper_ex_pin_read_data),
        .helper_ex_result_wb_from_pin(helper_ex_result_wb_from_pin),
        .helper_timing_busy(helper_timing_busy),
        .helper_timing_active(helper_timing_active),
        .helper_timing_timeout_status(helper_timing_timeout_status),
        .helper_timing_error(helper_timing_error),
        .helper_wave_busy(helper_wave_busy), .helper_wave_done(helper_wave_done),
        .helper_branch_taken(helper_branch_taken),
        .helper_branch_target(helper_branch_target),

        .wave_level(wave_level), .wave_gpio_owned(wave_gpio_owned)
    );

    assign timing_busy =
        main_timing_busy || helper_timing_busy;
    assign timing_timeout =
        main_timing_timeout_status || helper_timing_timeout_status;
    assign timing_error =
        main_timing_error || helper_timing_error;

endmodule

`default_nettype wire