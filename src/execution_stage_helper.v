module execution_stage_helper (
    input wire clk,
    input wire reset,

    // Instruction and operands from ID/EX
    input wire        ex_valid,
    input wire [2:0]  unit_sel,
    input wire [3:0]  alu_op,
    input wire [1:0]  branch_op,
    input wire        branch_uses_reg,
    input wire [1:0]  pin_op,
    input wire [7:0]  pin_mask,
    input wire [7:0]  pin_open_drain,
    input wire [1:0]  timing_op,
    input wire [2:0]  pin_index,
    input wire [1:0]  wait_cond,
    input wire        wave_write,
    input wire        wave_commit,
    input wire [4:0]  sample_opcode,
    input wire [2:0]  sample_rd,
    input wire [7:0]  sample_pc,
    input wire [15:0] operand_a,
    input wire [15:0] operand_b,
    input wire [7:0]  imm8,

    // Shared pin state supplied by the top-level GPIO resource path
    input wire [7:0]  pin_sampled,

    // Downstream pipeline permission
    input wire ex_allow_advance,

    // EX result interface
    output wire        ex_complete,
    output wire        ex_result_valid,
    output wire [15:0] ex_result_data,
    output wire [15:0] ex_pin_read_data,

    // Resource status retained for processor-level control/diagnostics
    output wire timing_busy,
    output wire timing_active,
    output wire timing_timeout,
    output wire timing_error,
    output wire wave_busy,
    output wire wave_done,

    // Branch interface (local to the processor)
    output wire       branch_taken,
    output wire [7:0] branch_target,

    // ------------------------------------------------------------
    // Helper processor -> GPIO arbiter
    // ------------------------------------------------------------
    output wire       helper_gpio_req,
    output wire [1:0] helper_gpio_op,
    output wire [7:0] helper_gpio_mask,
    output wire [7:0] helper_gpio_wdata,
    output wire [7:0] helper_gpio_open_drain,
    input  wire       helper_gpio_ready,
    input  wire       helper_gpio_accept,
    input  wire [7:0] helper_gpio_rdata,

    // ------------------------------------------------------------
    // Helper processor -> timing arbiter
    // ------------------------------------------------------------
    output wire        helper_timing_req,
    output wire [1:0]  helper_timing_op,
    output wire [15:0] helper_timing_delay,
    output wire [7:0]  helper_timing_pin_value,
    output wire [2:0]  helper_timing_pin_index,
    output wire [1:0]  helper_timing_wait_cond,
    output wire [15:0] helper_timing_timeout,
    input  wire        helper_timing_ready,
    input  wire        helper_timing_accept,
    input  wire        helper_timing_busy,
    input  wire        helper_timing_done,
    input  wire        helper_timing_timeout_status,
    input  wire        helper_timing_error,

    // ------------------------------------------------------------
    // Helper processor -> waveform arbiter
    // ------------------------------------------------------------
    output wire        helper_wave_gen_req,
    input  wire        helper_wave_gen_grant,
    output wire        helper_wave_wr_valid,
    input  wire        helper_wave_wr_ready,
    output wire [31:0] helper_wave_wr_data,
    output wire        helper_wave_commit,
    input  wire        helper_wave_commit_ready,
    input  wire        helper_wave_busy,
    input  wire        helper_wave_done,
    input  wire [4:0]  helper_wave_level,

    // ------------------------------------------------------------
    // Helper processor -> sampling arbiter / sampling engine
    // ------------------------------------------------------------
    output wire        helper_sample_cfg_valid,
    input  wire        helper_sample_cfg_ready,
    output wire        helper_sample_cfg_raw_mode,
    output wire [7:0]  helper_sample_cfg_capture_mask,
    output wire [2:0]  helper_sample_cfg_data_pin,
    output wire        helper_sample_cfg_trigger_enable,
    output wire [2:0]  helper_sample_cfg_trigger_pin,
    output wire        helper_sample_cfg_trigger_rising,
    output wire        helper_sample_cfg_trigger_qual_enable,
    output wire [2:0]  helper_sample_cfg_trigger_qual_pin,
    output wire        helper_sample_cfg_trigger_qual_level,
    output wire        helper_sample_cfg_stop_enable,
    output wire [2:0]  helper_sample_cfg_stop_pin,
    output wire        helper_sample_cfg_stop_rising,
    output wire        helper_sample_cfg_stop_qual_enable,
    output wire [2:0]  helper_sample_cfg_stop_qual_pin,
    output wire        helper_sample_cfg_stop_qual_level,
    output wire        helper_sample_cfg_external_clock,
    output wire [2:0]  helper_sample_cfg_clock_pin,
    output wire        helper_sample_cfg_clock_rising,
    output wire [15:0] helper_sample_cfg_first_delay,
    output wire [15:0] helper_sample_cfg_period,
    output wire [15:0] helper_sample_cfg_count,
    output wire [4:0]  helper_sample_cfg_word_width,
    output wire        helper_sample_cfg_msb_first,
    output wire        helper_sample_start_req,
    input  wire        helper_sample_start_ready,
    input  wire        helper_sample_start_accept,
    output wire        helper_sample_stop_req,
    input  wire        helper_sample_stop_ready,
    input  wire        helper_sample_stop_accept,
    input  wire        helper_sample_busy,
    input  wire        helper_sample_done,
    input  wire        helper_sample_overflow,
    input  wire        helper_sample_error,
    input  wire        helper_sample_rx_valid,
    output wire        helper_sample_rx_ready,
    input  wire [15:0] helper_sample_rx_data,
    input  wire [4:0]  helper_sample_rx_bits,
    input  wire [4:0]  helper_sample_rx_level
);

    localparam UNIT_NONE   = 3'b000;
    localparam UNIT_ALU    = 3'b001;
    localparam UNIT_PIN    = 3'b010;
    localparam UNIT_TIMING = 3'b011;
    localparam UNIT_BRANCH = 3'b100;
    localparam UNIT_WAVE   = 3'b101;
    localparam UNIT_SAMPLE = 3'b110;

    localparam TIM_NOP = 2'b00;

    `include "defines.vh"

    wire [15:0] alu_result;
    wire alu_zero;
    wire branch_taken_internal;

    // Local ALU
    alu ALU (
        .alu_op    (alu_op),
        .operand_a (operand_a),
        .operand_b (operand_b),
        .result    (alu_result),
        .zero      (alu_zero)
    );

    // Local branch decision logic
    branch_unit BRANCH (
        .branch_op       (branch_op),
        .branch_uses_reg (branch_uses_reg),
        .branch_data     (operand_a),
        .branch_address  (imm8),
        .branch_taken    (branch_taken_internal),
        .branch_target   (branch_target)
    );

    assign branch_taken =
        ex_valid &&
        (unit_sel == UNIT_BRANCH) &&
        branch_taken_internal &&
        ex_allow_advance;

    // GPIO request and payload. The arbiter owns the shared pin controller.
    assign helper_gpio_req =
        ex_valid && (unit_sel == UNIT_PIN) && (pin_op != 2'b00);
    assign helper_gpio_op          = pin_op;
    assign helper_gpio_mask        = pin_mask;
    assign helper_gpio_wdata       = operand_a[7:0];
    assign helper_gpio_open_drain  = pin_open_drain;
    assign ex_pin_read_data      = {8'd0, helper_gpio_rdata};

    // Timing request and payload. The arbiter owns the shared timing engine.
    reg timing_started;

    assign helper_timing_req =
        ex_valid &&
        (unit_sel == UNIT_TIMING) &&
        (timing_op != TIM_NOP) &&
        !timing_started;

    assign helper_timing_op         = timing_op;
    assign helper_timing_delay      = operand_a;
    assign helper_timing_pin_value  = pin_sampled;
    assign helper_timing_pin_index  = pin_index;
    assign helper_timing_wait_cond  = wait_cond;
    assign helper_timing_timeout    = operand_a;
    assign timing_busy            = helper_timing_busy;
    assign timing_active          = helper_timing_busy || helper_timing_req;
    assign timing_timeout         = helper_timing_timeout_status;
    assign timing_error           = helper_timing_error;

    always @(posedge clk) begin
        if (reset)
            timing_started <= 1'b0;
        else if (!ex_valid || (unit_sel != UNIT_TIMING) || helper_timing_done)
            timing_started <= 1'b0;
        else if (helper_timing_accept)
            timing_started <= 1'b1;
    end

    // Waveform request and payload. The arbiter allocates/holds the producer
    // grant; writes and commit are only presented while this processor owns it.
    assign helper_wave_gen_req =
        ex_valid &&
        (unit_sel == UNIT_WAVE) &&
        (wave_write || wave_commit) &&
        !helper_wave_gen_grant;

    assign helper_wave_wr_valid =
        ex_valid &&
        (unit_sel == UNIT_WAVE) &&
        wave_write &&
        helper_wave_gen_grant &&
        ex_allow_advance;

    // FIFO word: {duration[15:0], value[7:0], mask[7:0]}.
    assign helper_wave_wr_data = {operand_b, operand_a[7:0], 8'hFF};

    assign helper_wave_commit =
        ex_valid &&
        (unit_sel == UNIT_WAVE) &&
        wave_commit &&
        helper_wave_gen_grant &&
        ex_allow_advance;

    assign wave_busy = helper_wave_busy;
    assign wave_done = helper_wave_done;

    // Sampling configuration shadow registers. SAMPLE_CFG writes one field
    // per instruction; the full stable bundle is sent through the arbiter.
    reg sample_raw_mode;
    reg [7:0] sample_capture_mask;
    reg [2:0] sample_data_pin;
    reg sample_trigger_enable, sample_trigger_rising;
    reg [2:0] sample_trigger_pin, sample_trigger_qual_pin;
    reg sample_trigger_qual_enable, sample_trigger_qual_level;
    reg sample_stop_enable, sample_stop_rising;
    reg [2:0] sample_stop_pin, sample_stop_qual_pin;
    reg sample_stop_qual_enable, sample_stop_qual_level;
    reg sample_external_clock, sample_clock_rising;
    reg [2:0] sample_clock_pin;
    reg [15:0] sample_first_delay, sample_period, sample_count;
    reg [4:0] sample_word_width;
    reg sample_msb_first;

    reg sample_cfg_queued;
    reg sample_cfg_sent;
    reg sample_start_sent;
    reg sample_stop_sent;
    reg sample_pc_valid;
    reg [7:0] sample_pc_tag;

    wire sample_same_instruction = sample_pc_valid && (sample_pc_tag == sample_pc);
    wire sample_is_cfg    = (sample_opcode == `OP_SAMPLE_CFG);
    wire sample_is_start  = (sample_opcode == `OP_SAMPLE_START);
    wire sample_is_stop   = (sample_opcode == `OP_SAMPLE_STOP);
    wire sample_is_status = (sample_opcode == `OP_SAMPLE_STATUS);
    wire sample_is_read   = (sample_opcode == `OP_SAMPLE_READ);

    assign helper_sample_cfg_valid =
        ex_valid && (unit_sel == UNIT_SAMPLE) &&
        sample_is_cfg && sample_same_instruction &&
        sample_cfg_queued && !sample_cfg_sent;

    assign helper_sample_cfg_raw_mode             = sample_raw_mode;
    assign helper_sample_cfg_capture_mask         = sample_capture_mask;
    assign helper_sample_cfg_data_pin             = sample_data_pin;
    assign helper_sample_cfg_trigger_enable       = sample_trigger_enable;
    assign helper_sample_cfg_trigger_pin          = sample_trigger_pin;
    assign helper_sample_cfg_trigger_rising       = sample_trigger_rising;
    assign helper_sample_cfg_trigger_qual_enable  = sample_trigger_qual_enable;
    assign helper_sample_cfg_trigger_qual_pin     = sample_trigger_qual_pin;
    assign helper_sample_cfg_trigger_qual_level   = sample_trigger_qual_level;
    assign helper_sample_cfg_stop_enable          = sample_stop_enable;
    assign helper_sample_cfg_stop_pin             = sample_stop_pin;
    assign helper_sample_cfg_stop_rising          = sample_stop_rising;
    assign helper_sample_cfg_stop_qual_enable     = sample_stop_qual_enable;
    assign helper_sample_cfg_stop_qual_pin        = sample_stop_qual_pin;
    assign helper_sample_cfg_stop_qual_level      = sample_stop_qual_level;
    assign helper_sample_cfg_external_clock       = sample_external_clock;
    assign helper_sample_cfg_clock_pin            = sample_clock_pin;
    assign helper_sample_cfg_clock_rising         = sample_clock_rising;
    assign helper_sample_cfg_first_delay          = sample_first_delay;
    assign helper_sample_cfg_period                = sample_period;
    assign helper_sample_cfg_count                 = sample_count;
    assign helper_sample_cfg_word_width            = sample_word_width;
    assign helper_sample_cfg_msb_first             = sample_msb_first;

    assign helper_sample_start_req =
        ex_valid && (unit_sel == UNIT_SAMPLE) &&
        sample_is_start && sample_same_instruction &&
        !sample_start_sent;

    assign helper_sample_stop_req =
        ex_valid && (unit_sel == UNIT_SAMPLE) &&
        sample_is_stop && sample_same_instruction &&
        !sample_stop_sent;

    assign helper_sample_rx_ready =
        ex_valid && (unit_sel == UNIT_SAMPLE) &&
        sample_is_read && helper_sample_rx_valid && ex_allow_advance;

    always @(posedge clk) begin
        if (reset) begin
            sample_raw_mode <= 1'b0;
            sample_capture_mask <= 8'hFF;
            sample_data_pin <= 3'd0;
            sample_trigger_enable <= 1'b0;
            sample_trigger_pin <= 3'd0;
            sample_trigger_rising <= 1'b0;
            sample_trigger_qual_enable <= 1'b0;
            sample_trigger_qual_pin <= 3'd0;
            sample_trigger_qual_level <= 1'b0;
            sample_stop_enable <= 1'b0;
            sample_stop_pin <= 3'd0;
            sample_stop_rising <= 1'b0;
            sample_stop_qual_enable <= 1'b0;
            sample_stop_qual_pin <= 3'd0;
            sample_stop_qual_level <= 1'b0;
            sample_external_clock <= 1'b0;
            sample_clock_pin <= 3'd0;
            sample_clock_rising <= 1'b0;
            sample_first_delay <= 16'd0;
            sample_period <= 16'd1;
            sample_count <= 16'd0;
            sample_word_width <= 5'd8;
            sample_msb_first <= 1'b0;
            sample_cfg_queued <= 1'b0;
            sample_cfg_sent <= 1'b0;
            sample_start_sent <= 1'b0;
            sample_stop_sent <= 1'b0;
            sample_pc_valid <= 1'b0;
            sample_pc_tag <= 8'd0;
        end else begin
            if (!ex_valid || (unit_sel != UNIT_SAMPLE)) begin
                sample_cfg_queued <= 1'b0;
                sample_cfg_sent <= 1'b0;
                sample_start_sent <= 1'b0;
                sample_stop_sent <= 1'b0;
                sample_pc_valid <= 1'b0;
            end else begin
                if (!sample_same_instruction) begin
                    sample_pc_valid <= 1'b1;
                    sample_pc_tag <= sample_pc;
                    sample_cfg_queued <= 1'b0;
                    sample_cfg_sent <= 1'b0;
                    sample_start_sent <= 1'b0;
                    sample_stop_sent <= 1'b0;
                end

                if (sample_is_cfg &&
                    (!sample_same_instruction || (!sample_cfg_queued && !sample_cfg_sent))) begin
                    case (imm8)
                        `SAMPLE_CFG_CAPTURE: begin
                            sample_raw_mode <= operand_a[15];
                            sample_data_pin <= operand_a[10:8];
                            sample_capture_mask <= operand_a[7:0];
                        end
                        `SAMPLE_CFG_TRIGGER: begin
                            sample_trigger_enable <= operand_a[15];
                            sample_trigger_pin <= operand_a[14:12];
                            sample_trigger_rising <= operand_a[11];
                            sample_trigger_qual_enable <= operand_a[10];
                            sample_trigger_qual_pin <= operand_a[9:7];
                            sample_trigger_qual_level <= operand_a[6];
                        end
                        `SAMPLE_CFG_STOP: begin
                            sample_stop_enable <= operand_a[15];
                            sample_stop_pin <= operand_a[14:12];
                            sample_stop_rising <= operand_a[11];
                            sample_stop_qual_enable <= operand_a[10];
                            sample_stop_qual_pin <= operand_a[9:7];
                            sample_stop_qual_level <= operand_a[6];
                        end
                        `SAMPLE_CFG_CLOCK: begin
                            sample_external_clock <= operand_a[15];
                            sample_clock_pin <= operand_a[14:12];
                            sample_clock_rising <= operand_a[11];
                        end
                        `SAMPLE_CFG_FIRST:  sample_first_delay <= operand_a;
                        `SAMPLE_CFG_PERIOD: sample_period <= operand_a;
                        `SAMPLE_CFG_COUNT:  sample_count <= operand_a;
                        `SAMPLE_CFG_WORD: begin
                            sample_word_width <= operand_a[4:0];
                            sample_msb_first <= operand_a[5];
                        end
                        default: begin end
                    endcase
                    sample_cfg_queued <= 1'b1;
                end

                if (helper_sample_cfg_valid && helper_sample_cfg_ready)
                    sample_cfg_sent <= 1'b1;
                if (helper_sample_start_req && helper_sample_start_ready && helper_sample_start_accept)
                    sample_start_sent <= 1'b1;
                if (helper_sample_stop_req && helper_sample_stop_ready && helper_sample_stop_accept)
                    sample_stop_sent <= 1'b1;
            end
        end
    end

    // EX waits for the relevant arbiter handshake/completion. Sampling READ
    // waits until the arbiter presents a valid FIFO word.
    assign ex_complete =
        (unit_sel == UNIT_PIN) ?
            ((pin_op == 2'b00) ||
             (helper_gpio_req && helper_gpio_ready && helper_gpio_accept)) :

        (unit_sel == UNIT_TIMING) ?
            ((timing_op == TIM_NOP) || helper_timing_done) :

        (unit_sel == UNIT_WAVE) ?
            (wave_write ? (helper_wave_wr_valid && helper_wave_wr_ready) :
             wave_commit ? (helper_wave_commit && helper_wave_commit_ready) :
             1'b1) :

        (unit_sel == UNIT_SAMPLE) ?
            (sample_is_cfg ? (sample_same_instruction && sample_cfg_sent) :
             sample_is_start ? (sample_same_instruction && sample_start_sent) :
             sample_is_stop ? (sample_same_instruction && sample_stop_sent) :
             sample_is_read ? helper_sample_rx_valid :
             sample_is_status ? 1'b1 : 1'b1) :

        1'b1;

    assign ex_result_valid =
        ex_valid && ex_complete && ex_allow_advance;

    assign ex_result_data =
        (unit_sel == UNIT_ALU) ? alu_result :
        (unit_sel == UNIT_SAMPLE && sample_is_read) ? helper_sample_rx_data :
        (unit_sel == UNIT_SAMPLE && sample_is_status) ?
            {7'd0, helper_sample_rx_level, helper_sample_error,
             helper_sample_overflow, helper_sample_done, helper_sample_busy} :
        16'd0;

endmodule