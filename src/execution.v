`include "defines.vh"

// Top-level execution/resource-routing layer.
// Instantiates the main and helper execution stages and connects their
// resource requests to the shared, resource-specific arbiters.
module execution (
    input wire clk,
    input wire reset,

    // ---------------- Main execution-stage inputs ----------------
    input wire        main_ex_valid,
    input wire [2:0]  main_unit_sel,
    input wire [3:0]  main_alu_op,
    input wire [1:0]  main_branch_op,
    input wire        main_branch_uses_reg,
    input wire [1:0]  main_pin_op,
    input wire [7:0]  main_pin_mask,
    input wire [7:0]  main_pin_open_drain,
    input wire [1:0]  main_timing_op_in,
    input wire [2:0]  main_pin_index,
    input wire [1:0]  main_wait_cond,
    input wire        main_wave_write,
    input wire        main_wave_commit_in,
    input wire [4:0]  main_sample_opcode,
    input wire [2:0]  main_sample_rd,
    input wire [7:0]  main_sample_pc,
    input wire [15:0] main_operand_a,
    input wire [15:0] main_operand_b,
    input wire [7:0]  main_imm8,
    input wire        main_ex_allow_advance,

    // ---------------- Helper execution-stage inputs ----------------
    input wire        helper_ex_valid,
    input wire [2:0]  helper_unit_sel,
    input wire [3:0]  helper_alu_op,
    input wire [1:0]  helper_branch_op,
    input wire        helper_branch_uses_reg,
    input wire [1:0]  helper_pin_op,
    input wire [7:0]  helper_pin_mask,
    input wire [7:0]  helper_pin_open_drain,
    input wire [1:0]  helper_timing_op_in,
    input wire [2:0]  helper_pin_index,
    input wire [1:0]  helper_wait_cond,
    input wire        helper_wave_write,
    input wire        helper_wave_commit_in,
    input wire [4:0]  helper_sample_opcode,
    input wire [2:0]  helper_sample_rd,
    input wire [7:0]  helper_sample_pc,
    input wire [15:0] helper_operand_a,
    input wire [15:0] helper_operand_b,
    input wire [7:0]  helper_imm8,
    input wire        helper_ex_allow_advance,

    // ---------------- Physical GPIO interface ----------------
    input wire [7:0] pin_in,
    input wire [7:0] pin_open_drain,
    output wire [7:0] pin_sampled,
    output wire [7:0] pin_out,
    output wire [7:0] pin_oe,
    output wire [7:0] pin_drive,
    output wire [7:0] pin_drive_enable,

    

    // ---------------- Main execution results ----------------
    output wire        main_ex_complete,
    output wire        main_ex_result_valid,
    output wire [15:0] main_ex_result_data,
    output wire [15:0] main_ex_pin_read_data,
    output wire        main_ex_result_wb_from_pin,
    output wire        main_timing_busy,
    output wire        main_timing_active,
    output wire        main_timing_timeout_status,
    output wire        main_timing_error,
    output wire        main_wave_busy,
    output wire        main_wave_done,
    output wire        main_branch_taken,
    output wire [7:0]  main_branch_target,

    // ---------------- Helper execution results ----------------
    output wire        helper_ex_complete,
    output wire        helper_ex_result_valid,
    output wire [15:0] helper_ex_result_data,
    output wire [15:0] helper_ex_pin_read_data,
    output wire        helper_ex_result_wb_from_pin,
    output wire        helper_timing_busy,
    output wire        helper_timing_active,
    output wire        helper_timing_timeout_status,
    output wire        helper_timing_error,
    output wire        helper_wave_busy,
    output wire        helper_wave_done,
    output wire        helper_branch_taken,
    output wire [7:0]  helper_branch_target,

    // ---------------- Shared resource status ----------------
    output wire [4:0] wave_level,
    output wire wave_gpio_owned
);

// ---------------- Writeback selection ----------------
    // PIN_READ (2'b10) returns pin_sampled & pin_mask through the GPIO
    // arbiter's pin_controller. Carry this selector with the EX result
    // into ex_wb_reg so writeback_stage selects the pin-read data.
    assign main_ex_result_wb_from_pin =
        main_ex_valid && (main_unit_sel == 3'b010) &&
        (main_pin_op == 2'b10) && main_ex_result_valid;

    assign helper_ex_result_wb_from_pin =
        helper_ex_valid && (helper_unit_sel == 3'b010) &&
        (helper_pin_op == 2'b10) && helper_ex_result_valid;

    // ============================================================
    // GPIO arbiter-side processor interfaces
    // ============================================================
    wire main_gpio_req;
    wire [1:0] main_gpio_op;
    wire [7:0] main_gpio_mask, main_gpio_wdata, main_gpio_rdata;
    wire [7:0] main_gpio_open_drain;
    wire main_gpio_ready, main_gpio_accept;

    wire helper_gpio_req;
    wire [1:0] helper_gpio_op;
    wire [7:0] helper_gpio_mask, helper_gpio_wdata, helper_gpio_rdata;
    wire [7:0] helper_gpio_open_drain;
    wire helper_gpio_ready, helper_gpio_accept;

    // ============================================================
    // Timing arbiter-side processor interfaces
    // ============================================================
    wire main_timing_req, main_timing_ready, main_timing_accept;
    wire [1:0] main_timing_op;
    wire [15:0] main_timing_delay, main_timing_timeout;
    wire [7:0] main_timing_pin_value;
    wire [2:0] main_timing_pin_index;
    wire [1:0] main_timing_wait_cond;
    wire main_timing_busy_i, main_timing_done_i;
    wire main_timing_timeout_i, main_timing_error_i;

    wire helper_timing_req, helper_timing_ready, helper_timing_accept;
    wire [1:0] helper_timing_op;
    wire [15:0] helper_timing_delay, helper_timing_timeout;
    wire [7:0] helper_timing_pin_value;
    wire [2:0] helper_timing_pin_index;
    wire [1:0] helper_timing_wait_cond;
    wire helper_timing_busy_i, helper_timing_done_i;
    wire helper_timing_timeout_i, helper_timing_error_i;

    // ============================================================
    // Waveform arbiter-side processor interfaces
    // ============================================================
    wire main_wave_gen_req, main_wave_gen_grant;
    wire main_wave_wr_valid, main_wave_wr_ready, main_wave_commit;
    wire [31:0] main_wave_wr_data;
    wire main_wave_commit_ready;

    wire helper_wave_gen_req, helper_wave_gen_grant;
    wire helper_wave_wr_valid, helper_wave_wr_ready, helper_wave_commit;
    wire [31:0] helper_wave_wr_data;
    wire helper_wave_commit_ready;

    // Arbiter reports a one-cycle allocation acceptance. Convert it
    // into the persistent ownership grant expected by each EX stage.
    reg main_wave_owned;
    reg helper_wave_owned;

    wire wave_busy_i, wave_done_i;
    wire wave_gpio_write;
    wire [7:0] wave_gpio_mask, wave_gpio_value;

    assign main_wave_gen_grant = main_wave_owned;
    assign helper_wave_gen_grant = helper_wave_owned;
    assign main_wave_busy = wave_busy_i;
    assign main_wave_done = wave_done_i;
    assign helper_wave_busy = wave_busy_i;
    assign helper_wave_done = wave_done_i;

    always @(posedge clk) begin
        if (reset) begin
            main_wave_owned   <= 1'b0;
            helper_wave_owned <= 1'b0;
        end else begin
            if (main_wave_gen_req && main_wave_gen_accept)
                main_wave_owned <= 1'b1;
            else if (main_wave_commit && main_wave_commit_ready)
                main_wave_owned <= 1'b0;

            if (helper_wave_gen_req && helper_wave_gen_accept)
                helper_wave_owned <= 1'b1;
            else if (helper_wave_commit && helper_wave_commit_ready)
                helper_wave_owned <= 1'b0;
        end
    end

    wire main_wave_gen_ready, main_wave_gen_accept;
    wire main_wave_gen_buffer_id;
    wire helper_wave_gen_ready, helper_wave_gen_accept;
    wire helper_wave_gen_buffer_id;

    // ============================================================
    // Sampling arbiter-side processor interfaces
    // ============================================================
    wire main_sample_cfg_valid, main_sample_cfg_ready;
    wire main_sample_cfg_raw_mode;
    wire [7:0] main_sample_cfg_capture_mask;
    wire [2:0] main_sample_cfg_data_pin;
    wire main_sample_cfg_trigger_enable;
    wire [2:0] main_sample_cfg_trigger_pin;
    wire main_sample_cfg_trigger_rising;
    wire main_sample_cfg_trigger_qual_enable;
    wire [2:0] main_sample_cfg_trigger_qual_pin;
    wire main_sample_cfg_trigger_qual_level;
    wire main_sample_cfg_stop_enable;
    wire [2:0] main_sample_cfg_stop_pin;
    wire main_sample_cfg_stop_rising;
    wire main_sample_cfg_stop_qual_enable;
    wire [2:0] main_sample_cfg_stop_qual_pin;
    wire main_sample_cfg_stop_qual_level;
    wire main_sample_cfg_external_clock;
    wire [2:0] main_sample_cfg_clock_pin;
    wire main_sample_cfg_clock_rising;
    wire [15:0] main_sample_cfg_first_delay;
    wire [15:0] main_sample_cfg_period, main_sample_cfg_count;
    wire [4:0] main_sample_cfg_word_width;
    wire main_sample_cfg_msb_first;
    wire main_sample_start_req, main_sample_start_ready, main_sample_start_accept;
    wire main_sample_stop_req, main_sample_stop_ready, main_sample_stop_accept;
    wire main_sample_busy, main_sample_done, main_sample_overflow, main_sample_error;
    wire main_sample_rx_valid, main_sample_rx_ready;
    wire [15:0] main_sample_rx_data;
    wire [4:0] main_sample_rx_bits, main_sample_rx_level;

    wire helper_sample_cfg_valid, helper_sample_cfg_ready;
    wire helper_sample_cfg_raw_mode;
    wire [7:0] helper_sample_cfg_capture_mask;
    wire [2:0] helper_sample_cfg_data_pin;
    wire helper_sample_cfg_trigger_enable;
    wire [2:0] helper_sample_cfg_trigger_pin;
    wire helper_sample_cfg_trigger_rising;
    wire helper_sample_cfg_trigger_qual_enable;
    wire [2:0] helper_sample_cfg_trigger_qual_pin;
    wire helper_sample_cfg_trigger_qual_level;
    wire helper_sample_cfg_stop_enable;
    wire [2:0] helper_sample_cfg_stop_pin;
    wire helper_sample_cfg_stop_rising;
    wire helper_sample_cfg_stop_qual_enable;
    wire [2:0] helper_sample_cfg_stop_qual_pin;
    wire helper_sample_cfg_stop_qual_level;
    wire helper_sample_cfg_external_clock;
    wire [2:0] helper_sample_cfg_clock_pin;
    wire helper_sample_cfg_clock_rising;
    wire [15:0] helper_sample_cfg_first_delay;
    wire [15:0] helper_sample_cfg_period, helper_sample_cfg_count;
    wire [4:0] helper_sample_cfg_word_width;
    wire helper_sample_cfg_msb_first;
    wire helper_sample_start_req, helper_sample_start_ready, helper_sample_start_accept;
    wire helper_sample_stop_req, helper_sample_stop_ready, helper_sample_stop_accept;
    wire helper_sample_busy, helper_sample_done, helper_sample_overflow, helper_sample_error;
    wire helper_sample_rx_valid, helper_sample_rx_ready;
    wire [15:0] helper_sample_rx_data;
    wire [4:0] helper_sample_rx_bits, helper_sample_rx_level;

    // The execution stages keep SAMPLE_CFG fields in local shadow registers.
    // The sampling arbiter accepts the complete bundle when SAMPLE_START
    // allocates the sampler. Thus individual CFG instructions complete locally.
    assign main_sample_cfg_ready = 1'b1;
    assign helper_sample_cfg_ready = 1'b1;

    // The arbiter's single session request captures the stable config bundle.
    assign main_sample_start_ready = main_sample_ready;
    assign main_sample_start_accept = main_sample_accept;
    assign helper_sample_start_ready = helper_sample_ready;
    assign helper_sample_start_accept = helper_sample_accept;

    // The arbiter exposes STOP as a level input, not a separate handshake.
    // A held STOP request is acknowledged locally while it is presented.
    assign main_sample_stop_ready = 1'b1;
    assign main_sample_stop_accept = main_sample_stop_req;
    assign helper_sample_stop_ready = 1'b1;
    assign helper_sample_stop_accept = helper_sample_stop_req;

    wire main_sample_ready, main_sample_accept;
    wire helper_sample_ready, helper_sample_accept;

    // ============================================================
    // Main execution stage
    // ============================================================
    execution_stage_main MAIN_EX (
        .clk(clk), .reset(reset),
        .ex_valid(main_ex_valid),
        .unit_sel(main_unit_sel), .alu_op(main_alu_op),
        .branch_op(main_branch_op), .branch_uses_reg(main_branch_uses_reg),
        .pin_op(main_pin_op), .pin_mask(main_pin_mask),
        .pin_open_drain(main_pin_open_drain),
        .timing_op(main_timing_op_in), .pin_index(main_pin_index),
        .wait_cond(main_wait_cond),
        .wave_write(main_wave_write), .wave_commit(main_wave_commit_in),
        .sample_opcode(main_sample_opcode), .sample_rd(main_sample_rd),
        .sample_pc(main_sample_pc),
        .operand_a(main_operand_a), .operand_b(main_operand_b), .imm8(main_imm8),
        .pin_sampled(pin_sampled),
        .ex_allow_advance(main_ex_allow_advance),
        .ex_complete(main_ex_complete),
        .ex_result_valid(main_ex_result_valid),
        .ex_result_data(main_ex_result_data),
        .ex_pin_read_data(main_ex_pin_read_data),
        .timing_busy(main_timing_busy),
        .timing_active(main_timing_active),
        .timing_timeout(main_timing_timeout_status),
        .timing_error(main_timing_error),
        .wave_busy(main_wave_busy), .wave_done(main_wave_done),
        .branch_taken(main_branch_taken), .branch_target(main_branch_target),

        .main_gpio_req(main_gpio_req), .main_gpio_op(main_gpio_op),
        .main_gpio_mask(main_gpio_mask), .main_gpio_wdata(main_gpio_wdata),
        .main_gpio_open_drain(main_gpio_open_drain),
        .main_gpio_ready(main_gpio_ready), .main_gpio_accept(main_gpio_accept),
        .main_gpio_rdata(main_gpio_rdata),

        .main_timing_req(main_timing_req), .main_timing_op(main_timing_op),
        .main_timing_delay(main_timing_delay),
        .main_timing_pin_value(main_timing_pin_value),
        .main_timing_pin_index(main_timing_pin_index),
        .main_timing_wait_cond(main_timing_wait_cond),
        .main_timing_timeout(main_timing_timeout),
        .main_timing_ready(main_timing_ready), .main_timing_accept(main_timing_accept),
        .main_timing_busy(main_timing_busy_i), .main_timing_done(main_timing_done_i),
        .main_timing_timeout_status(main_timing_timeout_i),
        .main_timing_error(main_timing_error_i),

        .main_wave_gen_req(main_wave_gen_req), .main_wave_gen_grant(main_wave_gen_grant),
        .main_wave_wr_valid(main_wave_wr_valid), .main_wave_wr_ready(main_wave_wr_ready),
        .main_wave_wr_data(main_wave_wr_data), .main_wave_commit(main_wave_commit),
        .main_wave_commit_ready(main_wave_commit_ready),
        .main_wave_busy(main_wave_busy), .main_wave_done(main_wave_done),
        .main_wave_level(wave_level),

        .main_sample_cfg_valid(main_sample_cfg_valid),
        .main_sample_cfg_ready(main_sample_cfg_ready),
        .main_sample_cfg_raw_mode(main_sample_cfg_raw_mode),
        .main_sample_cfg_capture_mask(main_sample_cfg_capture_mask),
        .main_sample_cfg_data_pin(main_sample_cfg_data_pin),
        .main_sample_cfg_trigger_enable(main_sample_cfg_trigger_enable),
        .main_sample_cfg_trigger_pin(main_sample_cfg_trigger_pin),
        .main_sample_cfg_trigger_rising(main_sample_cfg_trigger_rising),
        .main_sample_cfg_trigger_qual_enable(main_sample_cfg_trigger_qual_enable),
        .main_sample_cfg_trigger_qual_pin(main_sample_cfg_trigger_qual_pin),
        .main_sample_cfg_trigger_qual_level(main_sample_cfg_trigger_qual_level),
        .main_sample_cfg_stop_enable(main_sample_cfg_stop_enable),
        .main_sample_cfg_stop_pin(main_sample_cfg_stop_pin),
        .main_sample_cfg_stop_rising(main_sample_cfg_stop_rising),
        .main_sample_cfg_stop_qual_enable(main_sample_cfg_stop_qual_enable),
        .main_sample_cfg_stop_qual_pin(main_sample_cfg_stop_qual_pin),
        .main_sample_cfg_stop_qual_level(main_sample_cfg_stop_qual_level),
        .main_sample_cfg_external_clock(main_sample_cfg_external_clock),
        .main_sample_cfg_clock_pin(main_sample_cfg_clock_pin),
        .main_sample_cfg_clock_rising(main_sample_cfg_clock_rising),
        .main_sample_cfg_first_delay(main_sample_cfg_first_delay),
        .main_sample_cfg_period(main_sample_cfg_period),
        .main_sample_cfg_count(main_sample_cfg_count),
        .main_sample_cfg_word_width(main_sample_cfg_word_width),
        .main_sample_cfg_msb_first(main_sample_cfg_msb_first),
        .main_sample_start_req(main_sample_start_req),
        .main_sample_start_ready(main_sample_start_ready),
        .main_sample_start_accept(main_sample_start_accept),
        .main_sample_stop_req(main_sample_stop_req),
        .main_sample_stop_ready(main_sample_stop_ready),
        .main_sample_stop_accept(main_sample_stop_accept),
        .main_sample_busy(main_sample_busy), .main_sample_done(main_sample_done),
        .main_sample_overflow(main_sample_overflow), .main_sample_error(main_sample_error),
        .main_sample_rx_valid(main_sample_rx_valid),
        .main_sample_rx_ready(main_sample_rx_ready),
        .main_sample_rx_data(main_sample_rx_data),
        .main_sample_rx_bits(main_sample_rx_bits),
        .main_sample_rx_level(main_sample_rx_level)
    );

    // ============================================================
    // Helper execution stage
    // ============================================================
    execution_stage_helper HELPER_EX (
        .clk(clk), .reset(reset),
        .ex_valid(helper_ex_valid),
        .unit_sel(helper_unit_sel), .alu_op(helper_alu_op),
        .branch_op(helper_branch_op), .branch_uses_reg(helper_branch_uses_reg),
        .pin_op(helper_pin_op), .pin_mask(helper_pin_mask),
        .pin_open_drain(helper_pin_open_drain),
        .timing_op(helper_timing_op_in), .pin_index(helper_pin_index),
        .wait_cond(helper_wait_cond),
        .wave_write(helper_wave_write), .wave_commit(helper_wave_commit_in),
        .sample_opcode(helper_sample_opcode), .sample_rd(helper_sample_rd),
        .sample_pc(helper_sample_pc),
        .operand_a(helper_operand_a), .operand_b(helper_operand_b), .imm8(helper_imm8),
        .pin_sampled(pin_sampled),
        .ex_allow_advance(helper_ex_allow_advance),
        .ex_complete(helper_ex_complete),
        .ex_result_valid(helper_ex_result_valid),
        .ex_result_data(helper_ex_result_data),
        .ex_pin_read_data(helper_ex_pin_read_data),
        .timing_busy(helper_timing_busy),
        .timing_active(helper_timing_active),
        .timing_timeout(helper_timing_timeout_status),
        .timing_error(helper_timing_error),
        .wave_busy(helper_wave_busy), .wave_done(helper_wave_done),
        .branch_taken(helper_branch_taken), .branch_target(helper_branch_target),

        .helper_gpio_req(helper_gpio_req), .helper_gpio_op(helper_gpio_op),
        .helper_gpio_mask(helper_gpio_mask), .helper_gpio_wdata(helper_gpio_wdata),
        .helper_gpio_open_drain(helper_gpio_open_drain),
        .helper_gpio_ready(helper_gpio_ready), .helper_gpio_accept(helper_gpio_accept),
        .helper_gpio_rdata(helper_gpio_rdata),

        .helper_timing_req(helper_timing_req), .helper_timing_op(helper_timing_op),
        .helper_timing_delay(helper_timing_delay),
        .helper_timing_pin_value(helper_timing_pin_value),
        .helper_timing_pin_index(helper_timing_pin_index),
        .helper_timing_wait_cond(helper_timing_wait_cond),
        .helper_timing_timeout(helper_timing_timeout),
        .helper_timing_ready(helper_timing_ready), .helper_timing_accept(helper_timing_accept),
        .helper_timing_busy(helper_timing_busy_i), .helper_timing_done(helper_timing_done_i),
        .helper_timing_timeout_status(helper_timing_timeout_i),
        .helper_timing_error(helper_timing_error_i),

        .helper_wave_gen_req(helper_wave_gen_req), .helper_wave_gen_grant(helper_wave_gen_grant),
        .helper_wave_wr_valid(helper_wave_wr_valid), .helper_wave_wr_ready(helper_wave_wr_ready),
        .helper_wave_wr_data(helper_wave_wr_data), .helper_wave_commit(helper_wave_commit),
        .helper_wave_commit_ready(helper_wave_commit_ready),
        .helper_wave_busy(helper_wave_busy), .helper_wave_done(helper_wave_done),
        .helper_wave_level(wave_level),

        .helper_sample_cfg_valid(helper_sample_cfg_valid),
        .helper_sample_cfg_ready(helper_sample_cfg_ready),
        .helper_sample_cfg_raw_mode(helper_sample_cfg_raw_mode),
        .helper_sample_cfg_capture_mask(helper_sample_cfg_capture_mask),
        .helper_sample_cfg_data_pin(helper_sample_cfg_data_pin),
        .helper_sample_cfg_trigger_enable(helper_sample_cfg_trigger_enable),
        .helper_sample_cfg_trigger_pin(helper_sample_cfg_trigger_pin),
        .helper_sample_cfg_trigger_rising(helper_sample_cfg_trigger_rising),
        .helper_sample_cfg_trigger_qual_enable(helper_sample_cfg_trigger_qual_enable),
        .helper_sample_cfg_trigger_qual_pin(helper_sample_cfg_trigger_qual_pin),
        .helper_sample_cfg_trigger_qual_level(helper_sample_cfg_trigger_qual_level),
        .helper_sample_cfg_stop_enable(helper_sample_cfg_stop_enable),
        .helper_sample_cfg_stop_pin(helper_sample_cfg_stop_pin),
        .helper_sample_cfg_stop_rising(helper_sample_cfg_stop_rising),
        .helper_sample_cfg_stop_qual_enable(helper_sample_cfg_stop_qual_enable),
        .helper_sample_cfg_stop_qual_pin(helper_sample_cfg_stop_qual_pin),
        .helper_sample_cfg_stop_qual_level(helper_sample_cfg_stop_qual_level),
        .helper_sample_cfg_external_clock(helper_sample_cfg_external_clock),
        .helper_sample_cfg_clock_pin(helper_sample_cfg_clock_pin),
        .helper_sample_cfg_clock_rising(helper_sample_cfg_clock_rising),
        .helper_sample_cfg_first_delay(helper_sample_cfg_first_delay),
        .helper_sample_cfg_period(helper_sample_cfg_period),
        .helper_sample_cfg_count(helper_sample_cfg_count),
        .helper_sample_cfg_word_width(helper_sample_cfg_word_width),
        .helper_sample_cfg_msb_first(helper_sample_cfg_msb_first),
        .helper_sample_start_req(helper_sample_start_req),
        .helper_sample_start_ready(helper_sample_start_ready),
        .helper_sample_start_accept(helper_sample_start_accept),
        .helper_sample_stop_req(helper_sample_stop_req),
        .helper_sample_stop_ready(helper_sample_stop_ready),
        .helper_sample_stop_accept(helper_sample_stop_accept),
        .helper_sample_busy(helper_sample_busy), .helper_sample_done(helper_sample_done),
        .helper_sample_overflow(helper_sample_overflow), .helper_sample_error(helper_sample_error),
        .helper_sample_rx_valid(helper_sample_rx_valid),
        .helper_sample_rx_ready(helper_sample_rx_ready),
        .helper_sample_rx_data(helper_sample_rx_data),
        .helper_sample_rx_bits(helper_sample_rx_bits),
        .helper_sample_rx_level(helper_sample_rx_level)
    );

    // The physical pin_controller is intentionally instantiated inside
    // gpio_arbiter. Its read_data is routed back to the owning EX stage as
    // main_gpio_rdata/helper_gpio_rdata, then exposed above as
    // main_ex_pin_read_data/helper_ex_pin_read_data for ex_wb_reg.
    // ============================================================
    // GPIO arbiter
    // ============================================================
    gpio_arbiter GPIO_ARB (
        .clk(clk), .reset(reset),
        .main_gpio_req(main_gpio_req), .main_gpio_ready(main_gpio_ready),
        .main_gpio_accept(main_gpio_accept), .main_gpio_op(main_gpio_op),
        .main_gpio_mask(main_gpio_mask), .main_gpio_wdata(main_gpio_wdata),
        .main_gpio_rdata(main_gpio_rdata),
        .helper_gpio_req(helper_gpio_req), .helper_gpio_ready(helper_gpio_ready),
        .helper_gpio_accept(helper_gpio_accept), .helper_gpio_op(helper_gpio_op),
        .helper_gpio_mask(helper_gpio_mask), .helper_gpio_wdata(helper_gpio_wdata),
        .helper_gpio_rdata(helper_gpio_rdata),
        .pin_in(pin_in), .pin_open_drain(pin_open_drain),
        .pin_sampled(pin_sampled), .pin_out(pin_out), .pin_oe(pin_oe),
        .pin_drive(pin_drive), .pin_drive_enable(pin_drive_enable),
        .wave_gpio_write(wave_gpio_write), .wave_gpio_mask(wave_gpio_mask),
        .wave_gpio_value(wave_gpio_value)
    );

    // ============================================================
    // Timing arbiter
    // ============================================================
    timing_arbiter TIMING_ARB (
        .clk(clk), .reset(reset),
        .main_timing_req(main_timing_req), .main_timing_ready(main_timing_ready),
        .main_timing_accept(main_timing_accept), .main_timing_op(main_timing_op),
        .main_delay_value(main_timing_delay), .main_pin_value(main_timing_pin_value),
        .main_pin_index(main_timing_pin_index), .main_wait_cond(main_timing_wait_cond),
        .main_timeout_value(main_timing_timeout),
        .main_busy(main_timing_busy_i), .main_done(main_timing_done_i),
        .main_timeout(main_timing_timeout_i), .main_error(main_timing_error_i),
        .helper_timing_req(helper_timing_req), .helper_timing_ready(helper_timing_ready),
        .helper_timing_accept(helper_timing_accept), .helper_timing_op(helper_timing_op),
        .helper_delay_value(helper_timing_delay), .helper_pin_value(helper_timing_pin_value),
        .helper_pin_index(helper_timing_pin_index), .helper_wait_cond(helper_timing_wait_cond),
        .helper_timeout_value(helper_timing_timeout),
        .helper_busy(helper_timing_busy_i), .helper_done(helper_timing_done_i),
        .helper_timeout(helper_timing_timeout_i), .helper_error(helper_timing_error_i)
    );

    // ============================================================
    // Waveform arbiter
    // ============================================================
    waveform_arbiter WAVE_ARB (
        .clk(clk), .reset(reset),
        .main_wave_gen_req(main_wave_gen_req),
        .main_wave_gen_ready(main_wave_gen_ready),
        .main_wave_gen_accept(main_wave_gen_accept),
        .main_wave_gen_buffer_id(main_wave_gen_buffer_id),
        .main_wave_wr_valid(main_wave_wr_valid), .main_wave_wr_ready(main_wave_wr_ready),
        .main_wave_wr_data(main_wave_wr_data), .main_wave_commit(main_wave_commit),
        .main_wave_commit_ready(main_wave_commit_ready),
        .helper_wave_gen_req(helper_wave_gen_req),
        .helper_wave_gen_ready(helper_wave_gen_ready),
        .helper_wave_gen_accept(helper_wave_gen_accept),
        .helper_wave_gen_buffer_id(helper_wave_gen_buffer_id),
        .helper_wave_wr_valid(helper_wave_wr_valid), .helper_wave_wr_ready(helper_wave_wr_ready),
        .helper_wave_wr_data(helper_wave_wr_data), .helper_wave_commit(helper_wave_commit),
        .helper_wave_commit_ready(helper_wave_commit_ready),
        .wave_busy(wave_busy_i), .wave_done(wave_done_i), .wave_level(wave_level),
        .wave_gpio_write(wave_gpio_write), .wave_gpio_mask(wave_gpio_mask),
        .wave_gpio_value(wave_gpio_value), .wave_gpio_owned(wave_gpio_owned)
    );

    // ============================================================
    // Sampling arbiter
    // ============================================================
    sampling_arbiter SAMPLE_ARB (
        .clk(clk), .reset(reset), .pin_sampled(pin_sampled),

        .main_sample_req(main_sample_start_req),
        .main_sample_ready(main_sample_ready),
        .main_sample_accept(main_sample_accept),
        .main_sample_stop(main_sample_stop_req),
        .main_cfg_raw_mode(main_sample_cfg_raw_mode),
        .main_cfg_capture_mask(main_sample_cfg_capture_mask),
        .main_cfg_data_pin(main_sample_cfg_data_pin),
        .main_cfg_trigger_enable(main_sample_cfg_trigger_enable),
        .main_cfg_trigger_pin(main_sample_cfg_trigger_pin),
        .main_cfg_trigger_rising(main_sample_cfg_trigger_rising),
        .main_cfg_trigger_qual_enable(main_sample_cfg_trigger_qual_enable),
        .main_cfg_trigger_qual_pin(main_sample_cfg_trigger_qual_pin),
        .main_cfg_trigger_qual_level(main_sample_cfg_trigger_qual_level),
        .main_cfg_stop_enable(main_sample_cfg_stop_enable),
        .main_cfg_stop_pin(main_sample_cfg_stop_pin),
        .main_cfg_stop_rising(main_sample_cfg_stop_rising),
        .main_cfg_stop_qual_enable(main_sample_cfg_stop_qual_enable),
        .main_cfg_stop_qual_pin(main_sample_cfg_stop_qual_pin),
        .main_cfg_stop_qual_level(main_sample_cfg_stop_qual_level),
        .main_cfg_external_clock(main_sample_cfg_external_clock),
        .main_cfg_clock_pin(main_sample_cfg_clock_pin),
        .main_cfg_clock_rising(main_sample_cfg_clock_rising),
        .main_cfg_first_delay(main_sample_cfg_first_delay),
        .main_cfg_sample_period(main_sample_cfg_period),
        .main_cfg_sample_count(main_sample_cfg_count),
        .main_cfg_word_width(main_sample_cfg_word_width),
        .main_cfg_msb_first(main_sample_cfg_msb_first),
        .main_sample_busy(main_sample_busy), .main_sample_done(main_sample_done),
        .main_sample_overflow(main_sample_overflow), .main_sample_error(main_sample_error),
        .main_rx_valid(main_sample_rx_valid), .main_rx_ready(main_sample_rx_ready),
        .main_rx_data(main_sample_rx_data), .main_rx_bits(main_sample_rx_bits),
        .main_rx_level(main_sample_rx_level),

        .helper_sample_req(helper_sample_start_req),
        .helper_sample_ready(helper_sample_ready),
        .helper_sample_accept(helper_sample_accept),
        .helper_sample_stop(helper_sample_stop_req),
        .helper_cfg_raw_mode(helper_sample_cfg_raw_mode),
        .helper_cfg_capture_mask(helper_sample_cfg_capture_mask),
        .helper_cfg_data_pin(helper_sample_cfg_data_pin),
        .helper_cfg_trigger_enable(helper_sample_cfg_trigger_enable),
        .helper_cfg_trigger_pin(helper_sample_cfg_trigger_pin),
        .helper_cfg_trigger_rising(helper_sample_cfg_trigger_rising),
        .helper_cfg_trigger_qual_enable(helper_sample_cfg_trigger_qual_enable),
        .helper_cfg_trigger_qual_pin(helper_sample_cfg_trigger_qual_pin),
        .helper_cfg_trigger_qual_level(helper_sample_cfg_trigger_qual_level),
        .helper_cfg_stop_enable(helper_sample_cfg_stop_enable),
        .helper_cfg_stop_pin(helper_sample_cfg_stop_pin),
        .helper_cfg_stop_rising(helper_sample_cfg_stop_rising),
        .helper_cfg_stop_qual_enable(helper_sample_cfg_stop_qual_enable),
        .helper_cfg_stop_qual_pin(helper_sample_cfg_stop_qual_pin),
        .helper_cfg_stop_qual_level(helper_sample_cfg_stop_qual_level),
        .helper_cfg_external_clock(helper_sample_cfg_external_clock),
        .helper_cfg_clock_pin(helper_sample_cfg_clock_pin),
        .helper_cfg_clock_rising(helper_sample_cfg_clock_rising),
        .helper_cfg_first_delay(helper_sample_cfg_first_delay),
        .helper_cfg_sample_period(helper_sample_cfg_period),
        .helper_cfg_sample_count(helper_sample_cfg_count),
        .helper_cfg_word_width(helper_sample_cfg_word_width),
        .helper_cfg_msb_first(helper_sample_cfg_msb_first),
        .helper_sample_busy(helper_sample_busy), .helper_sample_done(helper_sample_done),
        .helper_sample_overflow(helper_sample_overflow), .helper_sample_error(helper_sample_error),
        .helper_rx_valid(helper_sample_rx_valid), .helper_rx_ready(helper_sample_rx_ready),
        .helper_rx_data(helper_sample_rx_data), .helper_rx_bits(helper_sample_rx_bits),
        .helper_rx_level(helper_sample_rx_level)
    );

endmodule