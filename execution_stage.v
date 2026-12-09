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

    localparam TIM_NOP = 2'b00;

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
        16'd0;

endmodule
