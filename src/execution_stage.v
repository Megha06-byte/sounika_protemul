module execution_stage (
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

    // Waveform instruction controls
    input wire        wave_write,
    input wire        wave_commit,

    // Sampling instruction identity and destination.
    input wire [4:0]  sample_opcode,
    input wire [2:0]  sample_rd,
    input wire [7:0]  sample_pc,

    input wire [15:0] operand_a,
    input wire [15:0] operand_b,
    input wire [7:0]  imm8,

    // External pin inputs
    input wire [7:0] pin_in,

    // Downstream readiness
    input wire ex_allow_advance,

    // EX result interface
    output wire        ex_complete,
    output wire        ex_result_valid,
    output wire [15:0] ex_result_data,
    output wire [15:0] ex_pin_read_data,

    // Branch interface
    output wire       branch_taken,
    output wire [7:0] branch_target,

    // Timing status
    output wire timing_busy,
    output wire timing_active,
    output wire timing_timeout,
    output wire timing_error,

    // Waveform status
    output wire wave_busy,
    output wire wave_done,

    // Pin outputs
    output wire [7:0] pin_out,
    output wire [7:0] pin_oe,
    output wire [7:0] pin_drive,
    output wire [7:0] pin_drive_enable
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

    wire [7:0] pin_sampled;
    wire [7:0] pin_read_data;

    wire timing_done;
    wire timing_start;
    wire branch_taken_internal;

    reg timing_started;

    // Waveform subsystem signals.
    wire wave_wr_valid;
    wire wave_wr_ready;
    wire wave_commit_ready;
    wire wave_gpio_write;
    wire [7:0] wave_gpio_mask;
    wire [7:0] wave_gpio_value;
    wire wave_gpio_owned;
    wire [4:0] wave_fifo_level;

    // WAVE_COMMIT is a submission handshake, not a wait-for-playback
    // operation. Once the subsystem accepts the non-empty FILLING buffer,
    // that buffer becomes READY and the instruction may retire. Playback
    // continues independently while subsequent instructions can fill the
    // other buffer.
    wire wave_commit_valid;

    assign wave_commit_valid =
        ex_valid &&
        (unit_sel == UNIT_WAVE) &&
        wave_commit &&
        ex_allow_advance;

    // ==========================================
    // ALU
    // ==========================================

    alu ALU (
        .alu_op     (alu_op),
        .operand_a  (operand_a),
        .operand_b  (operand_b),
        .result     (alu_result),
        .zero       (alu_zero)
    );

    // ==========================================
    // BRANCH UNIT
    // ==========================================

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

    // ==========================================
    // WAVEFORM FIFO + PLAYER
    // ==========================================

    // FIFO entry: {duration[15:0], value[7:0], mask[7:0]}.
    // WAVE_WRITE uses operand_a[7:0] as value and operand_b as duration.
    assign wave_wr_valid =
        ex_valid &&
        (unit_sel == UNIT_WAVE) &&
        wave_write &&
        ex_allow_advance;

    waveform_subsystem #(
        .FIFO_DEPTH       (16),
        .FIFO_PTR_WIDTH   (4),
        .FIFO_COUNT_WIDTH (5)
    ) WAVE_SUBSYSTEM (
        .clk               (clk),
        .reset             (reset),

        .wave_wr_valid     (wave_wr_valid),
        .wave_wr_ready     (wave_wr_ready),
        .wave_wr_data      ({operand_b, operand_a[7:0], 8'hFF}),

        .wave_commit       (wave_commit_valid),
        .wave_commit_ready (wave_commit_ready),

        .wave_busy         (wave_busy),
        .wave_done         (wave_done),
        .wave_level        (wave_fifo_level),

        .wave_gpio_write   (wave_gpio_write),
        .wave_gpio_mask    (wave_gpio_mask),
        .wave_gpio_value   (wave_gpio_value),

        .wave_gpio_owned   (wave_gpio_owned)
    );

    // ==========================================
    // PIN CONTROLLER
    // ==========================================

    wire [1:0] active_pin_op;

    assign active_pin_op =
        (ex_valid && unit_sel == UNIT_PIN && ex_allow_advance)
        ? pin_op : 2'b00;

    pin_controller PIN_CTRL (
        .clk              (clk),
        .reset            (reset),
        .pin_in           (pin_in),

        .pin_op           (active_pin_op),
        .pin_mask         (pin_mask),
        .write_data       (operand_a[7:0]),

        .wave_gpio_write  (wave_gpio_write),
        .wave_gpio_mask   (wave_gpio_mask),
        .wave_gpio_value  (wave_gpio_value),

        .pin_open_drain   (pin_open_drain),

        .pin_sampled      (pin_sampled),
        .read_data        (pin_read_data),

        .pin_out          (pin_out),
        .pin_oe           (pin_oe),
        .pin_drive        (pin_drive),
        .pin_drive_enable (pin_drive_enable)
    );

    assign ex_pin_read_data = {8'd0, pin_read_data};

    // ==========================================
    // TIMING ENGINE
    // ==========================================

    assign timing_start =
        ex_valid &&
        (unit_sel == UNIT_TIMING) &&
        (timing_op != TIM_NOP) &&
        !timing_started &&
        !timing_busy;

    assign timing_active = timing_busy || timing_start;

    timing_engine TIMER (
        .clk            (clk),
        .reset          (reset),

        .start          (timing_start),
        .timing_op      (timing_op),

        .delay_value    (operand_a),
        .pin_value      (pin_sampled),
        .pin_index      (pin_index),
        .wait_cond      (wait_cond),
        .timeout_value  (operand_a),

        .busy           (timing_busy),
        .done           (timing_done),
        .timeout        (timing_timeout),
        .error          (timing_error)
    );

    always @(posedge clk) begin
        if (reset) begin
            timing_started <= 1'b0;
        end
        else if (!ex_valid || timing_done) begin
            timing_started <= 1'b0;
        end
        else if (timing_start) begin
            timing_started <= 1'b1;
        end
    end

    // ==========================================
    // HARDWARE SAMPLING ENGINE (PSU RX)
    // ==========================================
    // SAMPLE_CFG value layouts (operand_a is RS1):
    // CAPTURE: [15]=raw mode, [10:8]=serial data pin, [7:0]=raw mask.
    // TRIGGER/STOP: [15]=enable, [14:12]=edge pin, [11]=rising,
    //   [10]=qualifier enable, [9:7]=qualifier pin, [6]=qualifier level.
    // CLOCK: [15]=external clock, [14:12]=clock pin, [11]=rising.
    // FIRST/PERIOD/COUNT: full 16-bit value.
    // WORD: [4:0]=word width, [5]=MSB first.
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
    wire sampler_cfg_ready;
    wire sampler_busy, sampler_done, sampler_overflow, sampler_error;
    wire sampler_rx_valid;
    wire [15:0] sampler_rx_data;
    wire [4:0] sampler_rx_bits;
    wire [4:0] sampler_rx_level;
    wire sampler_rx_ready;
    wire sample_is_cfg = (sample_opcode == `OP_SAMPLE_CFG);
    wire sample_is_start = (sample_opcode == `OP_SAMPLE_START);
    wire sample_is_stop = (sample_opcode == `OP_SAMPLE_STOP);
    wire sample_is_status = (sample_opcode == `OP_SAMPLE_STATUS);
    wire sample_is_read = (sample_opcode == `OP_SAMPLE_READ);
    wire sample_cfg_valid = ex_valid && (unit_sel == UNIT_SAMPLE) &&
                            sample_is_cfg && sample_same_instruction && sample_cfg_queued && !sample_cfg_sent;
    wire sample_start = ex_valid && (unit_sel == UNIT_SAMPLE) &&
                        sample_is_start && sample_same_instruction && !sample_start_sent && sampler_cfg_ready;
    wire sample_stop = ex_valid && (unit_sel == UNIT_SAMPLE) &&
                       sample_is_stop && sample_same_instruction && !sample_stop_sent;

    assign sampler_rx_ready = ex_valid && (unit_sel == UNIT_SAMPLE) &&
                              sample_is_read && sampler_rx_valid && ex_allow_advance;

    sampling_engine #(.FIFO_DEPTH(16), .PTR_WIDTH(4), .COUNT_WIDTH(5)) SAMPLE_RX (
        .clk(clk), .reset(reset), .pin_sampled(pin_sampled),
        .cfg_valid(sample_cfg_valid), .cfg_ready(sampler_cfg_ready),
        .cfg_raw_mode(sample_raw_mode), .cfg_capture_mask(sample_capture_mask),
        .cfg_data_pin(sample_data_pin),
        .cfg_trigger_enable(sample_trigger_enable), .cfg_trigger_pin(sample_trigger_pin),
        .cfg_trigger_rising(sample_trigger_rising),
        .cfg_trigger_qual_enable(sample_trigger_qual_enable),
        .cfg_trigger_qual_pin(sample_trigger_qual_pin),
        .cfg_trigger_qual_level(sample_trigger_qual_level),
        .cfg_stop_enable(sample_stop_enable), .cfg_stop_pin(sample_stop_pin),
        .cfg_stop_rising(sample_stop_rising),
        .cfg_stop_qual_enable(sample_stop_qual_enable),
        .cfg_stop_qual_pin(sample_stop_qual_pin), .cfg_stop_qual_level(sample_stop_qual_level),
        .cfg_external_clock(sample_external_clock), .cfg_clock_pin(sample_clock_pin),
        .cfg_clock_rising(sample_clock_rising), .cfg_first_delay(sample_first_delay),
        .cfg_sample_period(sample_period), .cfg_sample_count(sample_count),
        .cfg_word_width(sample_word_width), .cfg_msb_first(sample_msb_first),
        .start(sample_start), .stop(sample_stop), .busy(sampler_busy),
        .done(sampler_done), .overflow(sampler_overflow), .error(sampler_error),
        .rx_valid(sampler_rx_valid), .rx_ready(sampler_rx_ready),
        .rx_data(sampler_rx_data), .rx_bits(sampler_rx_bits), .rx_level(sampler_rx_level)
    );

    // Config writes update the shadow configuration on the first EX cycle.
    // The sampler transaction is deliberately issued on the following cycle,
    // so it sees the newly updated complete configuration bundle.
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
                if (sample_is_cfg && (!sample_same_instruction || (!sample_cfg_queued && !sample_cfg_sent))) begin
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
                        `SAMPLE_CFG_FIRST: sample_first_delay <= operand_a;
                        `SAMPLE_CFG_PERIOD: sample_period <= operand_a;
                        `SAMPLE_CFG_COUNT: sample_count <= operand_a;
                        `SAMPLE_CFG_WORD: begin
                            sample_word_width <= operand_a[4:0];
                            sample_msb_first <= operand_a[5];
                        end
                        default: begin end
                    endcase
                    sample_cfg_queued <= 1'b1;
                end
                if (sample_cfg_valid && sampler_cfg_ready)
                    sample_cfg_sent <= 1'b1;
                if (sample_start)
                    sample_start_sent <= 1'b1;
                if (sample_stop)
                    sample_stop_sent <= 1'b1;
            end
        end
    end

    // ==========================================
    // COMPLETION CONTROL
    // ==========================================

    // WAVE_WRITE completes when its entry is accepted by the selected FIFO.
    // WAVE_COMMIT completes when the subsystem accepts the buffer for playback;
    // it does not wait for wave_done. This lets EX proceed to generate the
    // next waveform while the player transmits the previous one.
    assign ex_complete =
        (unit_sel == UNIT_TIMING) ?
            ((timing_op == TIM_NOP) || timing_done) :

        (unit_sel == UNIT_WAVE) ?
            (wave_write ? wave_wr_ready :
             wave_commit ? wave_commit_ready :
             1'b1) :

        (unit_sel == UNIT_SAMPLE) ?
            (sample_is_cfg ? (sample_same_instruction && sample_cfg_sent) :
             sample_is_start ? (sample_same_instruction && sample_start_sent) :
             sample_is_stop ? (sample_same_instruction && sample_stop_sent) :
             sample_is_read ? sampler_rx_valid :
             sample_is_status ? 1'b1 : 1'b1) :

        1'b1;

    assign ex_result_valid =
        ex_valid &&
        ex_complete &&
        ex_allow_advance;

    // ==========================================
    // RESULT SELECTION
    // ==========================================

    assign ex_result_data =
        (unit_sel == UNIT_ALU) ? alu_result :
        (unit_sel == UNIT_SAMPLE && sample_is_read) ? sampler_rx_data :
        (unit_sel == UNIT_SAMPLE && sample_is_status) ?
            {7'd0, sampler_rx_level, sampler_error, sampler_overflow,
             sampler_done, sampler_busy} :
        16'd0;

endmodule
