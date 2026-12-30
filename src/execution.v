`include "defines.vh"
`default_nettype none

module execution (
    input  wire        clk,
    input  wire        reset,
    input  wire        task_start,
    input  wire        pin_reset,

    // Current instruction held in the ID/EX pipeline register.
    input  wire        ex_valid,
    input  wire [2:0]  unit_sel,
    input  wire [3:0]  alu_op,
    input  wire [1:0]  branch_op,
    input  wire        branch_uses_reg,
    input  wire [1:0]  pin_op,
    input  wire [7:0]  pin_mask,
    input  wire [1:0]  timing_op,
    input  wire [2:0]  pin_index,
    input  wire [1:0]  wait_cond,
    input  wire        wave_write,
    input  wire        wave_commit,
    input  wire [4:0]  sample_opcode,
    input  wire [2:0]  sample_rd,
    input  wire [7:0]  ex_pc,
    input  wire [7:0]  ex_task_id,
    input  wire [15:0] operand_a,
    input  wire [15:0] operand_b,
    input  wire [15:0] operand_c,
    input  wire [7:0]  imm8,

    // Physical GPIO interface.
    input  wire [7:0]  pin_in,
    output wire [7:0]  pin_drive,
    output wire [7:0]  pin_drive_enable,
    input  wire [7:0]  pin_open_drain,

    // GPIOs currently reserved by active waveform players.
    input  wire [7:0]  gpio_busy_mask,

    // Waveform-player GPIO writes (from waveform_player).
    input  wire        wave_gpio_write,
    input  wire [7:0]  wave_gpio_mask,
    input  wire [7:0]  wave_gpio_value,

    // Waveform FIFO interface. DATA and COMMIT are both 41-bit
    // in-band FIFO entries; there is no separate commit FIFO.
    output wire        wave_fifo_valid,
    input  wire        wave_fifo_ready,
    output wire [40:0] wave_fifo_data,

    // OR of all GPIO pins used by the currently executing task.
    output wire [7:0] task_pin_mask,

    // Retained for top-level compatibility. In-band COMMIT markers
    // make the old external commit channel obsolete; these are tied low.
    output wire        wave_commit_req,
    output wire [7:0]  wave_commit_task_id,
    output wire        wave_writer_empty,
    input  wire        wave_player_busy,
    input  wire        wave_player_done,

    // EX result/status.
    output wire        ex_complete,
    output wire        ex_result_valid,
    output wire [15:0] ex_result_data,
    output wire [15:0] ex_pin_read_data,

    output wire        timing_busy,
    output wire        timing_active,
    output wire        timing_timeout,
    output wire        timing_error,

    output wire        wave_busy,
    output wire        wave_done,

    output wire        sample_busy,
    output wire        sample_done,
    output wire        sample_overflow,
    output wire        sample_error,

    output wire        branch_taken,
    output wire [7:0]  branch_target,

    // Sampling RX FIFO interface.
    output wire        sample_rx_ready,
    output wire        sample_rx_valid,
    output wire [15:0] sample_rx_data,
    output wire [4:0]  sample_rx_bits,
    output wire [4:0]  sample_rx_level,

    // Hazard/control-unit interface.
    input  wire        id_valid,
    input  wire [2:0]  id_rs1,
    input  wire [2:0]  id_rs2,
    input  wire [2:0]  id_rs3,
    input  wire        id_uses_rs1,
    input  wire        id_uses_rs2,
    input  wire        id_uses_rs3,

    input  wire [2:0]  ex_rs1,
    input  wire [2:0]  ex_rs2,
    input  wire [2:0]  ex_rs3,
    input  wire        ex_uses_rs3,
    input  wire [2:0]  ex_rd,
    input  wire        ex_reg_write,

    input  wire        wb_valid,
    input  wire [2:0]  wb_rd,
    input  wire        wb_reg_write,
    input  wire        wb_halt,

    output wire        pc_stall,
    output wire        if_id_stall,
    output wire        id_ex_stall,
    output wire        ex_wb_stall,

    output wire        if_id_flush,
    output wire        id_ex_flush,
    output wire        ex_wb_flush,

    output wire        fetch_enable,
    output wire        halted,

    output wire [1:0]  forward_a,
    output wire [1:0]  forward_b,
    output wire [1:0]  forward_c,

    // Downstream EX/WB acceptance.
    input  wire        mem_ready
);

    // ------------------------------------------------------------
    // Execution-unit selection.
    // ------------------------------------------------------------
    localparam [2:0] UNIT_NONE   = 3'b000;
    localparam [2:0] UNIT_ALU    = 3'b001;
    localparam [2:0] UNIT_PIN    = 3'b010;
    localparam [2:0] UNIT_TIMING = 3'b011;
    localparam [2:0] UNIT_BRANCH = 3'b100;
    localparam [2:0] UNIT_WAVE   = 3'b101;
    localparam [2:0] UNIT_SAMPLE = 3'b110;

    localparam [1:0] TIM_NOP = 2'b00;

    wire ex_ready;
    wire ex_accept;
    wire ex_stall;
    wire ex_fire;

    wire timing_stall;
    wire wave_stall;
    wire sampling_stall;
    wire cpu_pin_stall;

    // Player reservations have priority over direct CPU GPIO mutations.
    // Reads are non-mutating and remain legal while a player owns a pin.
    assign cpu_pin_stall =
        ex_valid &&
        (unit_sel == UNIT_PIN) &&
        ((pin_op == `PIN_WRITE) || (pin_op == `PIN_SET_OE)) &&
        (|(pin_mask & gpio_busy_mask));

    assign ex_stall = ex_valid &&
        (timing_stall || wave_stall || sampling_stall ||
         cpu_pin_stall || !mem_ready);

    assign ex_ready  = !ex_valid || ex_fire; //ex empty or ready to move out on next clk cycle

    assign ex_accept = ex_valid && ex_ready;

    
    assign ex_fire = ex_valid && !ex_stall && mem_ready; //no ongoing ops (!ex_stall) and downstream ready

    // ------------------------------------------------------------
    // ALU.
    // Combinational unit: no busy/ready/accept handshake required.
    // ------------------------------------------------------------
    wire [15:0] alu_result;
    wire        alu_zero;

    alu U_ALU (
        .alu_op    (alu_op),
        .operand_a (operand_a),
        .operand_b (operand_b),
        .result    (alu_result),
        .zero      (alu_zero)
    );

    // ------------------------------------------------------------
    // Branch unit.
    // Branch is resolved combinationally and taken only when the
    // current branch instruction actually leaves EX.
    // ------------------------------------------------------------
    wire       branch_condition;
    wire [7:0] branch_target_internal;

    branch_unit U_BRANCH (
        .branch_op       (branch_op),
        .branch_uses_reg (branch_uses_reg),
        .branch_data     (operand_a),
        .branch_address  (imm8),
        .branch_taken    (branch_condition),
        .branch_target   (branch_target_internal)
    );

    assign branch_taken =
        ex_valid &&
        (unit_sel == UNIT_BRANCH) &&
        branch_condition &&
        ex_accept;

    assign branch_target = branch_target_internal;


    // ------------------------------------------------------------
    // GPIO / PIN controller interface.
    //
    // PIN side effects occur exactly on ex_accept. The pin controller
    // samples gpio_pin_op on that same clock edge.
    // ------------------------------------------------------------
    wire [7:0] pin_sampled;
    wire [7:0] pin_read_data;
    wire [1:0] gpio_pin_op;

    assign gpio_pin_op =
        (ex_valid && (unit_sel == UNIT_PIN) && ex_accept)
            ? pin_op : `PIN_NOP;

    pin_controller U_PIN_CONTROLLER (
        .clk              (clk),
        .reset            (pin_reset),
        .pin_in           (pin_in),
        .pin_op           (gpio_pin_op),
        .pin_mask         (pin_mask),
        .gpio_busy_mask   (gpio_busy_mask),
        .write_data       (operand_a[7:0]),
        .wave_gpio_write  (wave_gpio_write),
        .wave_gpio_mask   (wave_gpio_mask),
        .wave_gpio_value  (wave_gpio_value),
        .pin_open_drain   (pin_open_drain),
        .pin_sampled      (pin_sampled),
        .read_data        (pin_read_data),
        .pin_out          (),
        .pin_oe           (),
        .pin_drive        (pin_drive),
        .pin_drive_enable (pin_drive_enable)
    );

    assign ex_pin_read_data = {8'd0, pin_read_data};

    // ------------------------------------------------------------
    // TIMING ENGINE.
    //
    // A timing instruction is launched once. EX remains blocked until
    // the engine's done pulse has been recorded for this instruction.
    // ------------------------------------------------------------
    wire timing_req;
    wire timing_ready;
    wire timing_accept;
    wire timing_done;
    wire timing_timeout_i;
    wire timing_error_i;

    wire ex_is_timing;
    reg  timing_started;
    reg  timing_completed;

    assign ex_is_timing =
        ex_valid &&
        (unit_sel == UNIT_TIMING) &&
        (timing_op != TIM_NOP);

    assign timing_req =
        ex_is_timing &&
        !timing_started &&
        !timing_completed;

    timing_engine U_TIMING (
        .clk           (clk),
        .reset         (reset),
        .timing_op     (timing_op),
        .delay_value   (operand_a),
        .pin_value     (pin_sampled),
        .pin_index     (pin_index),
        .wait_cond     (wait_cond),
        .timeout_value (operand_a),
        .busy          (timing_busy),
        .done          (timing_done),
        .timeout       (timing_timeout_i),
        .error         (timing_error_i),
        .req           (timing_req),
        .ready         (timing_ready),
        .accept        (timing_accept)
    );

    assign timing_stall =
        ex_is_timing && !timing_completed;

    assign timing_active  = timing_busy || timing_req;
    assign timing_timeout = timing_timeout_i;
    assign timing_error   = timing_error_i;

    always @(posedge clk) begin
        if (reset) begin
            timing_started   <= 1'b0;
            timing_completed <= 1'b0;
        end
        else begin
            if (timing_accept)
                timing_started <= 1'b1;

            if (timing_done)
                timing_completed <= 1'b1;

            // Clear only when the timing instruction leaves EX.
            if (ex_fire && (unit_sel == UNIT_TIMING)) begin
                timing_started   <= 1'b0;
                timing_completed <= 1'b0;
            end
        end
    end


    // ------------------------------------------------------------
    // TASK-LEVEL GPIO MASK ACCUMULATOR.
    //
    // task_start is the explicit task-lifecycle event from the dispatcher.
    // reset handles system/module reset; task_start starts a fresh mask.
    // Only instructions that actually leave EX contribute to the mask.
    // ------------------------------------------------------------

    reg [7:0] task_pin_mask_reg;
    reg [7:0] instruction_pin_mask;

    always @(*) begin
        instruction_pin_mask = 8'h00;

        // Direct GPIO instructions use the decoder-provided mask.
        if (unit_sel == UNIT_PIN)
            instruction_pin_mask = pin_mask;

        // WAVE_WRITE carries its GPIO mask in source register 3.
        else if ((unit_sel == UNIT_WAVE) && wave_write)
            instruction_pin_mask = operand_c[7:0];

        // WAIT_PIN reserves the GPIO it observes.
        else if ((unit_sel == UNIT_TIMING) &&
                 (timing_op == `TIMING_WAIT_PIN))
            instruction_pin_mask = (8'b00000001 << pin_index);

        // Sampling configuration also claims the pins it samples.
        else if ((unit_sel == UNIT_SAMPLE) &&
                 (sample_opcode == `OP_SAMPLE_CFG)) begin
            case (imm8)
                `SAMPLE_CFG_CAPTURE:
                    instruction_pin_mask =
                        operand_a[7:0] |
                        (8'b00000001 << operand_a[10:8]);

                `SAMPLE_CFG_TRIGGER: begin
                    if (operand_a[15])
                        instruction_pin_mask =
                            instruction_pin_mask |
                            (8'b00000001 << operand_a[14:12]);
                    if (operand_a[10])
                        instruction_pin_mask =
                            instruction_pin_mask |
                            (8'b00000001 << operand_a[9:7]);
                end

                `SAMPLE_CFG_STOP: begin
                    if (operand_a[15])
                        instruction_pin_mask =
                            instruction_pin_mask |
                            (8'b00000001 << operand_a[14:12]);
                    if (operand_a[10])
                        instruction_pin_mask =
                            instruction_pin_mask |
                            (8'b00000001 << operand_a[9:7]);
                end

                `SAMPLE_CFG_CLOCK:
                    if (operand_a[15])
                        instruction_pin_mask =
                            (8'b00000001 << operand_a[14:12]);

                default:
                    instruction_pin_mask = 8'h00;
            endcase
        end
    end

    always @(posedge clk) begin
        if (reset || task_start)
            task_pin_mask_reg <= 8'h00;
        else if (ex_fire)
            task_pin_mask_reg <= task_pin_mask_reg |
                                 instruction_pin_mask;
    end

    assign task_pin_mask = task_pin_mask_reg;

    // ------------------------------------------------------------
    // WAVEFORM WRITER.
    //
    // waveform_write creates:
    //   DATA   = {1'b0, task_id, duration, value, mask}
    //   COMMIT = {1'b1, task_id, 16'd0, 8'd0, 8'd0}
    //
    // Each request is accepted once. If mem_ready is low after the
    // writer accepts it, the sent flag prevents duplicate insertion.
    // ------------------------------------------------------------
    wire wave_write_inst;
    wire wave_commit_inst;

    wire wave_write_ready;
    wire wave_write_accept;
    wire wave_write_done;

    wire wave_commit_ready_i;
    wire wave_commit_accept_i;

    reg wave_write_sent;
    reg wave_commit_sent;

    wire wave_write_req;
    wire wave_commit_req_internal;

    assign wave_write_inst =
        ex_valid && (unit_sel == UNIT_WAVE) && wave_write;

    assign wave_commit_inst =
        ex_valid && (unit_sel == UNIT_WAVE) && wave_commit;

    assign wave_write_req =
        wave_write_inst && !wave_write_sent;

    assign wave_commit_req_internal =
        wave_commit_inst && !wave_commit_sent;

    waveform_write U_WAVE_WRITE (
        .clk            (clk),
        .reset          (reset),

        .write_req      (wave_write_req),
        .write_ready    (wave_write_ready),
        .write_task_id  (ex_task_id),
        .write_duration (operand_b),
        .write_value    (operand_a[7:0]),
        .write_mask     (operand_c[7:0]),

        .fifo_wr_valid  (wave_fifo_valid),
        .fifo_wr_ready  (wave_fifo_ready),
        .fifo_wr_data   (wave_fifo_data),

        .write_done     (wave_write_done),
        .writer_empty   (wave_writer_empty),

        .commit_req     (wave_commit_req_internal),
        .commit_ready   (wave_commit_ready_i),
        .commit_task_id (ex_task_id),
        .commit_accept  (wave_commit_accept_i)
    );

    assign wave_write_accept  = wave_write_req && wave_write_ready;
    // The writer's commit_accept is the actual in-band marker
    // acceptance handshake.
    assign wave_busy = wave_player_busy;
    assign wave_done = wave_player_done;

    // Legacy external commit channel is deliberately disabled:
    // COMMIT is inserted into wave_fifo_data by waveform_write.
    assign wave_commit_req      = 1'b0;
    assign wave_commit_task_id  = 8'd0;

    always @(posedge clk) begin
        if (reset) begin
            wave_write_sent  <= 1'b0;
            wave_commit_sent <= 1'b0;
        end
        else begin
            if (wave_write_accept)
                wave_write_sent <= 1'b1;

            if (wave_commit_accept_i)
                wave_commit_sent <= 1'b1;

            if (ex_fire && (unit_sel == UNIT_WAVE)) begin
                wave_write_sent  <= 1'b0;
                wave_commit_sent <= 1'b0;
            end
        end
    end

    assign wave_stall =
        (wave_write_inst &&
         !wave_write_sent &&
         !wave_write_accept)
        ||
        (wave_commit_inst &&
         !wave_commit_sent &&
         !wave_commit_accept_i);

    // ------------------------------------------------------------
    // SAMPLING ENGINE: instruction decode and shadow configuration.
    //
    // SAMPLE_CFG updates one selected shadow register, then transfers
    // the complete configuration atomically to sampling_engine.
    // SAMPLE_START and SAMPLE_STOP are one-shot commands.
    // SAMPLE_READ consumes one RX FIFO entry.
    // SAMPLE_STATUS is a combinational status read.
    // ------------------------------------------------------------
    wire sample_inst;
    wire sample_is_cfg;
    wire sample_is_start;
    wire sample_is_stop;
    wire sample_is_status;
    wire sample_is_read;

    assign sample_inst      = ex_valid && (unit_sel == UNIT_SAMPLE);
    assign sample_is_cfg    = (sample_opcode == `OP_SAMPLE_CFG);
    assign sample_is_start  = (sample_opcode == `OP_SAMPLE_START);
    assign sample_is_stop   = (sample_opcode == `OP_SAMPLE_STOP);
    assign sample_is_status = (sample_opcode == `OP_SAMPLE_STATUS);
    assign sample_is_read   = (sample_opcode == `OP_SAMPLE_READ);

    // Shadow configuration bank.
    reg        sample_raw_mode;
    reg [7:0]  sample_capture_mask;
    reg [2:0]  sample_data_pin;

    reg        sample_trigger_enable;
    reg [2:0]  sample_trigger_pin;
    reg        sample_trigger_rising;
    reg        sample_trigger_qual_enable;
    reg [2:0]  sample_trigger_qual_pin;
    reg        sample_trigger_qual_level;

    reg        sample_stop_enable;
    reg [2:0]  sample_stop_pin;
    reg        sample_stop_rising;
    reg        sample_stop_qual_enable;
    reg [2:0]  sample_stop_qual_pin;
    reg        sample_stop_qual_level;

    reg        sample_external_clock;
    reg [2:0]  sample_clock_pin;
    reg        sample_clock_rising;

    reg [15:0] sample_first_delay;
    reg [15:0] sample_period;
    reg [15:0] sample_count;
    reg [4:0]  sample_word_width;
    reg        sample_msb_first;

    // Per-instruction one-shot state.
    reg sample_cfg_loaded;
    reg sample_cfg_pending;
    reg sample_cfg_sent;
    reg sample_start_sent;
    reg sample_stop_sent;

    wire sample_cfg_ready;
    wire sample_cfg_valid;
    wire sample_cfg_accept;

    wire sample_start_req;
    wire sample_start_ready;
    wire sample_start_accept;

    wire sample_stop_req;
    wire sample_stop_accept;

    wire sample_engine_busy;
    wire sample_engine_done;
    wire sample_engine_overflow;
    wire sample_engine_error;

    wire sample_rx_valid_i;
    wire [15:0] sample_rx_data_i;
    wire [4:0]  sample_rx_bits_i;
    wire [4:0]  sample_rx_level_i;

    assign sample_cfg_valid  = sample_cfg_pending && !sample_cfg_sent;
    assign sample_cfg_accept = sample_cfg_valid && sample_cfg_ready;

    assign sample_start_req =
        sample_inst &&
        sample_is_start &&
        !sample_start_sent;

    assign sample_stop_req =
        sample_inst &&
        sample_is_stop &&
        !sample_stop_sent &&
        sample_engine_busy;

    assign sample_stop_accept = sample_stop_req;

    sampling_engine #(
        .FIFO_DEPTH  (16),
        .PTR_WIDTH   (4),
        .COUNT_WIDTH (5)
    ) U_SAMPLING (
        .clk                       (clk),
        .reset                     (reset),
        .pin_sampled               (pin_sampled),

        .cfg_valid                 (sample_cfg_valid),
        .cfg_ready                 (sample_cfg_ready),
        .cfg_raw_mode              (sample_raw_mode),
        .cfg_capture_mask          (sample_capture_mask),
        .cfg_data_pin              (sample_data_pin),

        .cfg_trigger_enable        (sample_trigger_enable),
        .cfg_trigger_pin           (sample_trigger_pin),
        .cfg_trigger_rising        (sample_trigger_rising),
        .cfg_trigger_qual_enable   (sample_trigger_qual_enable),
        .cfg_trigger_qual_pin      (sample_trigger_qual_pin),
        .cfg_trigger_qual_level    (sample_trigger_qual_level),

        .cfg_stop_enable           (sample_stop_enable),
        .cfg_stop_pin              (sample_stop_pin),
        .cfg_stop_rising           (sample_stop_rising),
        .cfg_stop_qual_enable      (sample_stop_qual_enable),
        .cfg_stop_qual_pin         (sample_stop_qual_pin),
        .cfg_stop_qual_level       (sample_stop_qual_level),

        .cfg_external_clock        (sample_external_clock),
        .cfg_clock_pin             (sample_clock_pin),
        .cfg_clock_rising          (sample_clock_rising),

        .cfg_first_delay           (sample_first_delay),
        .cfg_sample_period         (sample_period),
        .cfg_sample_count          (sample_count),
        .cfg_word_width            (sample_word_width),
        .cfg_msb_first             (sample_msb_first),

        .start                     (sample_start_req),
        .stop                      (sample_stop_req),
        .start_ready               (sample_start_ready),
        .start_accept              (sample_start_accept),

        .busy                      (sample_engine_busy),
        .done                      (sample_engine_done),
        .overflow                  (sample_engine_overflow),
        .error                     (sample_engine_error),

        .rx_valid                  (sample_rx_valid_i),
        .rx_ready                  (sample_rx_ready),
        .rx_data                   (sample_rx_data_i),
        .rx_bits                   (sample_rx_bits_i),
        .rx_level                  (sample_rx_level_i)
    );

    // Load each SAMPLE_CFG instruction exactly once while it is held
    // in EX. The engine sees the newly updated shadow bank next cycle.
    always @(posedge clk) begin
        if (reset) begin
            sample_raw_mode            <= 1'b0;
            sample_capture_mask        <= 8'hFF;
            sample_data_pin            <= 3'd0;

            sample_trigger_enable      <= 1'b0;
            sample_trigger_pin         <= 3'd0;
            sample_trigger_rising      <= 1'b0;
            sample_trigger_qual_enable <= 1'b0;
            sample_trigger_qual_pin    <= 3'd0;
            sample_trigger_qual_level  <= 1'b0;

            sample_stop_enable         <= 1'b0;
            sample_stop_pin            <= 3'd0;
            sample_stop_rising         <= 1'b0;
            sample_stop_qual_enable    <= 1'b0;
            sample_stop_qual_pin       <= 3'd0;
            sample_stop_qual_level     <= 1'b0;

            sample_external_clock      <= 1'b0;
            sample_clock_pin           <= 3'd0;
            sample_clock_rising        <= 1'b0;

            sample_first_delay         <= 16'd0;
            sample_period              <= 16'd1;
            sample_count               <= 16'd0;
            sample_word_width          <= 5'd8;
            sample_msb_first            <= 1'b0;

            sample_cfg_loaded          <= 1'b0;
            sample_cfg_pending         <= 1'b0;
            sample_cfg_sent            <= 1'b0;
            sample_start_sent          <= 1'b0;
            sample_stop_sent           <= 1'b0;
        end
        else begin
            if (!sample_inst) begin
                sample_cfg_loaded  <= 1'b0;
                sample_cfg_pending <= 1'b0;
                sample_cfg_sent    <= 1'b0;
                sample_start_sent  <= 1'b0;
                sample_stop_sent   <= 1'b0;
            end
            else begin
                if (sample_is_cfg && !sample_cfg_loaded) begin
                    sample_cfg_loaded <= 1'b1;
                    sample_cfg_pending <= 1'b1;
                    sample_cfg_sent <= 1'b0;

                    case (imm8)
                        `SAMPLE_CFG_CAPTURE: begin
                            sample_raw_mode     <= operand_a[15];
                            sample_data_pin     <= operand_a[10:8];
                            sample_capture_mask <= operand_a[7:0];
                        end

                        `SAMPLE_CFG_TRIGGER: begin
                            sample_trigger_enable      <= operand_a[15];
                            sample_trigger_pin         <= operand_a[14:12];
                            sample_trigger_rising      <= operand_a[11];
                            sample_trigger_qual_enable <= operand_a[10];
                            sample_trigger_qual_pin    <= operand_a[9:7];
                            sample_trigger_qual_level  <= operand_a[6];
                        end

                        `SAMPLE_CFG_STOP: begin
                            sample_stop_enable      <= operand_a[15];
                            sample_stop_pin         <= operand_a[14:12];
                            sample_stop_rising      <= operand_a[11];
                            sample_stop_qual_enable <= operand_a[10];
                            sample_stop_qual_pin    <= operand_a[9:7];
                            sample_stop_qual_level  <= operand_a[6];
                        end

                        `SAMPLE_CFG_CLOCK: begin
                            sample_external_clock <= operand_a[15];
                            sample_clock_pin      <= operand_a[14:12];
                            sample_clock_rising   <= operand_a[11];
                        end

                        `SAMPLE_CFG_FIRST:
                            sample_first_delay <= operand_a;

                        `SAMPLE_CFG_PERIOD:
                            sample_period <= operand_a;

                        `SAMPLE_CFG_COUNT:
                            sample_count <= operand_a;

                        `SAMPLE_CFG_WORD: begin
                            sample_word_width <= operand_a[4:0];
                            sample_msb_first  <= operand_a[5];
                        end

                        default: begin
                            // Unknown configuration index: preserve
                            // the existing shadow configuration.
                        end
                    endcase
                end

                if (sample_cfg_accept)
                    sample_cfg_sent <= 1'b1;

                if (sample_start_accept)
                    sample_start_sent <= 1'b1;

                if (sample_stop_accept)
                    sample_stop_sent <= 1'b1;

                // Clear one-shot state only when this instruction
                // actually leaves the blocking EX stage.
                if (ex_fire) begin
                    sample_cfg_loaded  <= 1'b0;
                    sample_cfg_pending <= 1'b0;
                    sample_cfg_sent    <= 1'b0;
                    sample_start_sent  <= 1'b0;
                    sample_stop_sent   <= 1'b0;
                end
            end
        end
    end

    // RX FIFO read is performed on the same edge that consumes
    // SAMPLE_READ from EX. No pop occurs while EX is stalled.
    assign sample_rx_ready =
        sample_inst &&
        sample_is_read &&
        sample_rx_valid_i &&
        ex_accept;

    assign sample_rx_valid = sample_rx_valid_i;
    assign sample_rx_data  = sample_rx_data_i;
    assign sample_rx_bits  = sample_rx_bits_i;
    assign sample_rx_level = sample_rx_level_i;

    assign sample_busy     = sample_engine_busy;
    assign sample_done     = sample_engine_done;
    assign sample_overflow = sample_engine_overflow;
    assign sample_error    = sample_engine_error;

    // ------------------------------------------------------------
    // Per-unit completion and stall generation.
    // ------------------------------------------------------------
    wire unit_complete;

    assign unit_complete =
        (unit_sel == UNIT_ALU)    ? 1'b1 :
        (unit_sel == UNIT_PIN)    ? 1'b1 :
        (unit_sel == UNIT_BRANCH) ? 1'b1 :

        (unit_sel == UNIT_TIMING) ?
            ((timing_op == TIM_NOP) || timing_completed) :

        (unit_sel == UNIT_WAVE) ?
            (wave_write
                ? (wave_write_sent || wave_write_accept)
                : wave_commit
                    ? (wave_commit_sent || wave_commit_accept_i)
                    : 1'b1) :

        (unit_sel == UNIT_SAMPLE) ?
            (sample_is_cfg
                ? (sample_cfg_sent || sample_cfg_accept)
                : sample_is_start
                    ? (sample_start_sent || sample_start_accept)
                    : sample_is_stop
                        ? (sample_stop_sent ||
                           sample_stop_accept ||
                           !sample_engine_busy)
                        : sample_is_read
                            ? sample_rx_valid_i
                            : 1'b1) :
        1'b1;

    assign sampling_stall =
        sample_inst &&
        !(
            sample_is_cfg
                ? (sample_cfg_sent || sample_cfg_accept)
                : sample_is_start
                    ? (sample_start_sent || sample_start_accept)
                    : sample_is_stop
                        ? (sample_stop_sent ||
                           sample_stop_accept ||
                           !sample_engine_busy)
                        : sample_is_read
                            ? sample_rx_valid_i
                            : 1'b1
         );

    assign ex_complete = ex_valid && unit_complete;

    // ------------------------------------------------------------
    // EX result selection.
    // ------------------------------------------------------------
    assign ex_result_data =
        (unit_sel == UNIT_ALU)
            ? alu_result
        : (unit_sel == UNIT_PIN)
            ? ex_pin_read_data
        : (unit_sel == UNIT_SAMPLE && sample_is_read)
            ? sample_rx_data_i
        : (unit_sel == UNIT_SAMPLE && sample_is_status)
            ? {sample_engine_busy,
               sample_engine_done,
               sample_engine_overflow,
               sample_engine_error,
               sample_rx_level_i,
               7'b0}
        : 16'd0;

    assign ex_result_valid = ex_accept && unit_complete;

    // ------------------------------------------------------------
    // Combined pipeline hazard/control unit.
    //
    // execution_busy holds ID/IF while the current EX instruction
    // is blocked, including a downstream mem_ready stall.
    // ------------------------------------------------------------
    wire execution_busy;
    assign execution_busy = ex_valid && ex_stall;

    control_unit U_CONTROL (
        .clk          (clk),
        .reset        (reset),

        .id_valid     (id_valid),
        .ex_valid     (ex_valid),
        .wb_valid     (wb_valid),

        .id_rs1       (id_rs1),
        .id_rs2       (id_rs2),
        .id_rs3       (id_rs3),
        .id_uses_rs1  (id_uses_rs1),
        .id_uses_rs2  (id_uses_rs2),
        .id_uses_rs3  (id_uses_rs3),

        .ex_rs1       (ex_rs1),
        .ex_rs2       (ex_rs2),
        .ex_rs3       (ex_rs3),
        .ex_uses_rs3  (ex_uses_rs3),
        .ex_rd        (ex_rd),
        .ex_reg_write (ex_reg_write),
        .ex_busy      (execution_busy),

        .wb_rd        (wb_rd),
        .wb_reg_write (wb_reg_write),

        .branch_taken (branch_taken),
        .wb_halt      (wb_halt),
        .halted       (halted),

        .pc_stall     (pc_stall),
        .if_id_stall  (if_id_stall),
        .id_ex_stall  (id_ex_stall),
        .ex_wb_stall  (ex_wb_stall),

        .if_id_flush  (if_id_flush),
        .id_ex_flush  (id_ex_flush),
        .ex_wb_flush  (ex_wb_flush),

        .fetch_enable (fetch_enable),

        .forward_a    (forward_a),
        .forward_b    (forward_b),
        .forward_c    (forward_c)
    );

endmodule

`default_nettype wire
    

