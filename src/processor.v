`include "defines.vh"
`default_nettype none

// ============================================================================
// Protocol-emulator processor system.
//
// CPU task execution is serialized:
//   Task A: IF -> ID -> EX -> EX/WB -> WB
//   Task A waveform entries + COMMIT are enqueued in the shared FIFO.
//   The complete task is transferred into a player FIFO.
//   Only then may Task B begin executing on the CPU.
//
// Each player runs independently of core_reset, so previously dispatched
// tasks can play while the CPU prepares a later task.
// ============================================================================
module processor #(
    parameter [7:0] GPIO_OPEN_DRAIN_MASK = 8'h00,
    parameter integer WAVE_FIFO_DEPTH = 256,
    parameter integer WAVE_COMMIT_DEPTH = 8,
    parameter integer PLAYER_FIFO_DEPTH = 256
) (
    input  wire       clk,
    input  wire       reset,

    // SPI programmer (Mode 0, MSB first)
    input  wire       spi_cs_n,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    output wire       spi_miso,

    // Physical GPIO
    input  wire [7:0] pin_in,
    output wire [7:0] pin_out,
    output wire [7:0] pin_oe,
    output wire [7:0] pin_drive,
    output wire [7:0] pin_drive_enable,

    // Status
    output wire       processor_busy,
    output wire       processor_halted,
    output wire       descriptor_error,
    output wire       timing_busy,
    output wire       timing_timeout,
    output wire       timing_error,
    output wire       sampling_busy,
    output wire       sampling_done,
    output wire       sampling_overflow,
    output wire       sampling_error,
    output wire       waveform_busy,
    output wire       waveform_done,
    output wire [9:0] waveform_level,
    output wire [7:0] waveform_active_task_id,
    output wire [3:0] task_queue_occupancy
);

    // ------------------------------------------------------------------------
    // SPI programmer and global timestamp
    // ------------------------------------------------------------------------
    wire        prog_we;
    wire [7:0]  prog_addr;
    wire [15:0] prog_data;
    wire        prog_clear;

    wire        task_valid;
    wire        task_ready;
    wire [31:0] task_deadline;
    wire [31:0] task_start_time;
    wire [7:0]  task_id;
    wire [7:0]  task_start_addr;
    wire [8:0]  task_program_length;
    wire        cpu_reset;

    reg [31:0] timestamp;
    always @(posedge clk or posedge reset) begin
        if (reset)
            timestamp <= 32'd0;
        else
            timestamp <= timestamp + 1'b1;
    end

    spi_programmer u_spi_programmer (
        .clk                 (clk),
        .reset               (reset),
        .spi_cs_n            (spi_cs_n),
        .spi_sck             (spi_sck),
        .spi_mosi            (spi_mosi),
        .spi_miso            (spi_miso),
        .prog_we             (prog_we),
        .prog_addr           (prog_addr),
        .prog_data           (prog_data),
        .prog_clear          (prog_clear),
        .task_ready          (task_ready),
        .task_valid          (task_valid),
        .task_deadline       (task_deadline),
        .task_start_time     (task_start_time),
        .task_id             (task_id),
        .task_start_addr     (task_start_addr),
        .task_program_length (task_program_length),
        .current_timestamp   (timestamp),
        .descriptor_error    (descriptor_error),
        .cpu_reset           (cpu_reset)
    );

    wire system_reset = reset | cpu_reset;

    // ------------------------------------------------------------------------
    // EDF scheduler and dispatcher
    // ------------------------------------------------------------------------
    wire        sched_head_valid;
    wire        sched_head_ready;
    wire [31:0] sched_head_deadline;
    wire [31:0] sched_head_start_time;
    wire [7:0]  sched_head_task_id;
    wire [7:0]  sched_head_start_addr;
    wire [8:0]  sched_head_program_length;
    wire        sched_full;
    wire        sched_empty;

    scheduler u_scheduler (
        .clk                 (clk),
        .reset               (system_reset),
        .task_valid          (task_valid),
        .task_ready          (task_ready),
        .task_deadline       (task_deadline),
        .task_id             (task_id),
        .task_start_time     (task_start_time),
        .task_start_addr     (task_start_addr),
        .task_program_length (task_program_length),
        .head_valid          (sched_head_valid),
        .head_ready          (sched_head_ready),
        .head_deadline       (sched_head_deadline),
        .head_task_id        (sched_head_task_id),
        .head_start_time     (sched_head_start_time),
        .head_start_addr     (sched_head_start_addr),
        .head_program_length (sched_head_program_length),
        .full                (sched_full),
        .empty               (sched_empty),
        .occupancy           (task_queue_occupancy)
    );

    reg        core_running;
    reg        task_start_d;
    reg [7:0]  task_start_id_d;
    reg [7:0]  task_start_pc_d;
    reg [8:0]  task_start_length_d;
    reg [7:0]  current_task_id;
    reg [31:0] current_task_start_time;

    wire       dispatch_start_valid;
    wire [31:0] dispatch_deadline;
    wire [31:0] dispatch_start_time;
    wire [7:0]  dispatch_task_id;
    wire [7:0]  dispatch_pc;
    wire [8:0]  dispatch_program_length;

    wire core_halted;
    reg  task_commit_queued;
    reg  task_dispatch_complete;
    wire task_finished;
    wire cpu_ready = !core_running;

    dispatcher u_dispatcher (
        .clk                 (clk),
        .reset               (system_reset),
        .head_valid          (sched_head_valid),
        .head_ready          (sched_head_ready),
        .head_deadline       (sched_head_deadline),
        .head_task_id        (sched_head_task_id),
        .head_start_time     (sched_head_start_time),
        .head_start_addr     (sched_head_start_addr),
        .head_program_length (sched_head_program_length),
        .cpu_ready           (cpu_ready),
        .start_valid         (dispatch_start_valid),
        .start_deadline      (dispatch_deadline),
        .start_start_time    (dispatch_start_time),
        .start_task_id       (dispatch_task_id),
        .start_pc            (dispatch_pc),
        .start_program_length(dispatch_program_length)
    );

    // A dispatch pulse resets only the CPU-side pipeline and starts a new
    // program on the following cycle. The waveform subsystem is NOT reset.
    wire core_reset = system_reset | dispatch_start_valid;

    always @(posedge clk or posedge system_reset) begin
        if (system_reset) begin
            core_running        <= 1'b0;
            task_start_d        <= 1'b0;
            task_start_id_d     <= 8'd0;
            task_start_pc_d     <= 8'd0;
            task_start_length_d <= 9'd0;
            current_task_id     <= 8'd0;
            current_task_start_time <= 32'd0;
        end else begin
            task_start_d <= dispatch_start_valid;

            if (dispatch_start_valid) begin
                core_running        <= 1'b1;
                task_start_id_d     <= dispatch_task_id;
                task_start_pc_d     <= dispatch_pc;
                task_start_length_d <= dispatch_program_length;
                current_task_id     <= dispatch_task_id;
                current_task_start_time <= dispatch_start_time;
            end else if (task_finished) begin
                core_running <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------------
    // CPU pipeline signals
    // ------------------------------------------------------------------------
    wire [7:0]  if_pc;
    wire [15:0] if_instruction;
    wire [7:0]  if_task_id;
    wire        if_valid;

    wire [7:0]  id_pc;
    wire [15:0] id_instruction;
    wire [7:0]  id_task_id;
    wire        id_valid;

    wire [4:0]  dec_opcode;
    wire [2:0]  dec_rd, dec_rs1, dec_rs2, dec_rs3;
    wire [7:0]  dec_imm8;
    wire        dec_valid, dec_illegal, dec_halt;
    wire        dec_uses_rs1, dec_uses_rs2, dec_uses_rs3, dec_reg_write;
    wire [2:0]  dec_unit_sel;
    wire [3:0]  dec_alu_op;
    wire [1:0]  dec_pin_op, dec_timing_op, dec_branch_op;
    wire [7:0]  dec_pin_mask;
    wire [2:0]  dec_pin_index;
    wire [1:0]  dec_wait_cond;
    wire        dec_branch_uses_reg;
    wire        dec_wave_write, dec_wave_commit, dec_wb_from_pin;
    wire        dec_call, dec_ret;
    wire [7:0]  decoded_task_id;

    wire [15:0] rf_read_a, rf_read_b, rf_read_c;
    wire        rf_we;
    wire [2:0]  rf_waddr;
    wire [15:0] rf_wdata;

    wire [7:0]  ex_pc;
    wire [15:0] ex_instruction;
    wire [7:0]  ex_task_id;
    wire [4:0]  ex_opcode;
    wire [2:0]  ex_rd, ex_rs1, ex_rs2, ex_rs3;
    wire [15:0] ex_operand_a_raw, ex_operand_b_raw, ex_operand_c_raw;
    wire [7:0]  ex_imm8;
    wire        ex_valid;
    wire        ex_uses_rs1, ex_uses_rs2, ex_uses_rs3, ex_reg_write;
    wire [2:0]  ex_unit_sel;
    wire [3:0]  ex_alu_op;
    wire [1:0]  ex_pin_op, ex_timing_op, ex_branch_op;
    wire [7:0]  ex_pin_mask;
    wire [2:0]  ex_pin_index;
    wire [1:0]  ex_wait_cond;
    wire        ex_branch_uses_reg;
    wire        ex_wave_write, ex_wave_commit;
    wire        ex_wb_from_pin, ex_halt;
    wire        ex_call, ex_ret;

    wire [1:0] forward_a, forward_b, forward_c;
    wire [15:0] ex_operand_a =
        (forward_a == 2'b10) ? rf_wdata : ex_operand_a_raw;
    wire [15:0] ex_operand_b =
        (forward_b == 2'b10) ? rf_wdata : ex_operand_b_raw;
    wire [15:0] ex_operand_c =
        (forward_c == 2'b10) ? rf_wdata : ex_operand_c_raw;

    wire wb_valid;
    wire [2:0] wb_rd;
    // Do not start the next CPU task until this task's complete waveform
    // stream has been moved out of the shared FIFO into a player FIFO. This
    // guarantees the shared FIFO only needs to hold one maximum-size task.
    assign task_finished = core_halted && !id_valid && !ex_valid &&
                           !wb_valid && task_commit_queued &&
                           task_dispatch_complete;
    wire wb_reg_write, wb_halt;
    wire [1:0] wb_result_sel;
    wire [15:0] wb_result_data, wb_pin_read_data, wb_ram_read_data;
    wire [7:0] wb_task_id;

    wire pc_stall, if_id_stall, id_ex_stall, ex_wb_stall;
    wire if_id_flush, id_ex_flush, ex_wb_flush;
    wire fetch_enable;
    wire halted_internal;

    wire branch_taken;
    wire [7:0] branch_target;

    fetch_stage u_fetch (
        .clk                 (clk),
        .reset               (core_reset),
        .imem_reset          (reset),
        .stall               (pc_stall),
        .branch_taken        (branch_taken),
        .branch_target       (branch_target),
        .task_start_valid    (task_start_d),
        .task_start_id       (task_start_id_d),
        .task_start_addr     (task_start_pc_d),
        .task_program_length (task_start_length_d),
        .task_done           (core_halted),
        .fetch_task_id       (if_task_id),
        .prog_we             (prog_we),
        .prog_addr           (prog_addr),
        .prog_data           (prog_data),
        .prog_clear          (prog_clear),
        .fetch_pc            (if_pc),
        .fetch_instruction   (if_instruction),
        .fetch_valid         (if_valid),
        .fetch_ready         ()
    );

    if_id_reg u_if_id (
        .clk              (clk),
        .reset            (core_reset),
        .stall            (if_id_stall),
        .flush            (if_id_flush),
        .if_pc            (if_pc),
        .if_instruction   (if_instruction),
        .if_task_id       (if_task_id),
        .if_valid         (if_valid),
        .id_pc            (id_pc),
        .id_instruction   (id_instruction),
        .id_task_id       (id_task_id),
        .id_valid         (id_valid)
    );

    instr_decode u_decode (
        .instr             (id_instruction),
        .task_id           (id_task_id),
        .instr_valid       (id_valid),
        .decoded_task_id   (decoded_task_id),
        .opcode            (dec_opcode),
        .rd                (dec_rd),
        .rs1               (dec_rs1),
        .rs2               (dec_rs2),
        .rs3               (dec_rs3),
        .imm8              (dec_imm8),
        .valid             (dec_valid),
        .illegal           (dec_illegal),
        .halt              (dec_halt),
        .uses_rs1          (dec_uses_rs1),
        .uses_rs2          (dec_uses_rs2),
        .uses_rs3          (dec_uses_rs3),
        .reg_write         (dec_reg_write),
        .unit_sel          (dec_unit_sel),
        .alu_op            (dec_alu_op),
        .pin_op            (dec_pin_op),
        .pin_mask          (dec_pin_mask),
        .timing_op         (dec_timing_op),
        .pin_index         (dec_pin_index),
        .wait_cond         (dec_wait_cond),
        .branch_op         (dec_branch_op),
        .branch_uses_reg   (dec_branch_uses_reg),
        .call              (dec_call),
        .ret               (dec_ret),
        .wave_write        (dec_wave_write),
        .wave_commit       (dec_wave_commit),
        .wb_from_pin       (dec_wb_from_pin)
    );

    reg_file u_reg_file (
        .clk        (clk),
        .reset      (core_reset),
        .rs1        (dec_rs1),
        .read_data1 (rf_read_a),
        .rs2        (dec_rs2),
        .read_data2 (rf_read_b),
        .rs3        (dec_rs3),
        .read_data3 (rf_read_c),
        .rd         (rf_waddr),
        .write_data (rf_wdata),
        .reg_write  (rf_we)
    );

    // WB-to-ID bypass for a producer retiring on the same edge that ID/EX
    // captures its operands.
    wire [15:0] dec_operand_a =
        (dec_opcode == `OP_LDI) ? {8'd0, dec_imm8} :
        ((rf_we && (rf_waddr == dec_rs1)) ? rf_wdata : rf_read_a);

    wire [15:0] dec_operand_b =
        (dec_opcode == `OP_LDIH) ? {dec_imm8, 8'd0} :
        ((rf_we && (rf_waddr == dec_rs2)) ? rf_wdata : rf_read_b);

    // Third-source WB-to-ID bypass for instructions such as WAVE_WRITE.
    wire [15:0] dec_operand_c =
        (rf_we && (rf_waddr == dec_rs3)) ? rf_wdata : rf_read_c;

    id_ex_reg u_id_ex (
        .clk                 (clk),
        .reset               (core_reset),
        .stall               (id_ex_stall),
        .flush               (id_ex_flush),
        .dec_valid           (dec_valid),
        .dec_pc              (id_pc),
        .dec_instruction     (id_instruction),
        .dec_task_id         (decoded_task_id),
        .dec_opcode          (dec_opcode),
        .dec_rd              (dec_rd),
        .dec_rs1             (dec_rs1),
        .dec_rs2             (dec_rs2),
        .dec_rs3             (dec_rs3),
        .dec_operand_a       (dec_operand_a),
        .dec_operand_b       (dec_operand_b),
        .dec_operand_c       (dec_operand_c),
        .dec_imm8            (dec_imm8),
        .dec_uses_rs1        (dec_uses_rs1),
        .dec_uses_rs2        (dec_uses_rs2),
        .dec_uses_rs3        (dec_uses_rs3),
        .dec_reg_write       (dec_reg_write),
        .dec_unit_sel        (dec_unit_sel),
        .dec_alu_op          (dec_alu_op),
        .dec_pin_op          (dec_pin_op),
        .dec_pin_mask        (dec_pin_mask),
        .dec_timing_op       (dec_timing_op),
        .dec_pin_index       (dec_pin_index),
        .dec_wait_cond       (dec_wait_cond),
        .dec_branch_op       (dec_branch_op),
        .dec_branch_uses_reg (dec_branch_uses_reg),
        .dec_call            (dec_call),
        .dec_ret             (dec_ret),
        .dec_wave_write      (dec_wave_write),
        .dec_wave_commit     (dec_wave_commit),
        .dec_wb_from_pin     (dec_wb_from_pin),
        .dec_halt            (dec_halt),
        .ex_valid            (ex_valid),
        .ex_pc               (ex_pc),
        .ex_instruction      (ex_instruction),
        .ex_task_id          (ex_task_id),
        .ex_opcode           (ex_opcode),
        .ex_rd               (ex_rd),
        .ex_rs1              (ex_rs1),
        .ex_rs2              (ex_rs2),
        .ex_rs3              (ex_rs3),
        .ex_operand_a        (ex_operand_a_raw),
        .ex_operand_b        (ex_operand_b_raw),
        .ex_operand_c        (ex_operand_c_raw),
        .ex_imm8             (ex_imm8),
        .ex_uses_rs1         (ex_uses_rs1),
        .ex_uses_rs2         (ex_uses_rs2),
        .ex_uses_rs3         (ex_uses_rs3),
        .ex_reg_write        (ex_reg_write),
        .ex_unit_sel         (ex_unit_sel),
        .ex_alu_op           (ex_alu_op),
        .ex_pin_op           (ex_pin_op),
        .ex_pin_mask         (ex_pin_mask),
        .ex_timing_op        (ex_timing_op),
        .ex_pin_index        (ex_pin_index),
        .ex_wait_cond        (ex_wait_cond),
        .ex_branch_op        (ex_branch_op),
        .ex_branch_uses_reg  (ex_branch_uses_reg),
        .ex_call             (ex_call),
        .ex_ret              (ex_ret),
        .ex_wave_write       (ex_wave_write),
        .ex_wave_commit      (ex_wave_commit),
        .ex_wb_from_pin      (ex_wb_from_pin),
        .ex_halt             (ex_halt)
    );

    // ------------------------------------------------------------------------
    // Execution unit, shared engines, and waveform FIFO
    // ------------------------------------------------------------------------
    wire wave_fifo_valid;
    wire wave_fifo_ready;
    wire [40:0] wave_fifo_data;
    wire [7:0] task_pin_mask;
    wire wave_writer_empty;
    wire wave_commit_req_unused;
    wire [7:0] wave_commit_task_id_unused;

    wire ex_complete;
    wire ex_result_valid;
    wire [15:0] ex_result_data;
    wire [15:0] ex_pin_read_data;

    wire sample_busy_i;
    wire sample_done_i;
    wire sample_overflow_i;
    wire sample_error_i;
    wire [4:0] sample_rx_bits;
    wire [4:0] sample_rx_level;
    wire sample_rx_valid;
    wire sample_rx_ready;
    wire [15:0] sample_rx_data;

    wire [7:0] wave_gpio_mask;
    wire [7:0] wave_gpio_value;
    wire wave_gpio_write;
    wire [7:0] gpio_busy_mask;

    wire [7:0] pin_drive_i;
    wire [7:0] pin_drive_enable_i;

    execution u_execution (
        .clk                 (clk),
        .reset               (core_reset),
        .task_start          (dispatch_start_valid),
        .pin_reset           (system_reset),
        .ex_valid            (ex_valid),
        .unit_sel            (ex_unit_sel),
        .alu_op              (ex_alu_op),
        .branch_op           (ex_branch_op),
        .branch_uses_reg     (ex_branch_uses_reg),
        .pin_op              (ex_pin_op),
        .pin_mask            (ex_pin_mask),
        .timing_op           (ex_timing_op),
        .pin_index           (ex_pin_index),
        .wait_cond           (ex_wait_cond),
        .wave_write          (ex_wave_write),
        .wave_commit         (ex_wave_commit),
        .sample_opcode       (ex_opcode),
        .sample_rd           (ex_rd),
        .ex_pc               (ex_pc),
        .ex_task_id          (ex_task_id),
        .operand_a           (ex_operand_a),
        .operand_b           (ex_operand_b),
        .operand_c           (ex_operand_c),
        .imm8                (ex_imm8),
        .pin_in              (pin_in),
        .pin_drive           (pin_drive_i),
        .pin_drive_enable    (pin_drive_enable_i),
        .pin_open_drain      (GPIO_OPEN_DRAIN_MASK),
        .gpio_busy_mask      (gpio_busy_mask),
        .wave_gpio_write     (wave_gpio_write),
        .wave_gpio_mask      (wave_gpio_mask),
        .wave_gpio_value     (wave_gpio_value),
        .wave_fifo_valid     (wave_fifo_valid),
        .wave_fifo_ready     (wave_fifo_ready),
        .wave_fifo_data      (wave_fifo_data),
        .task_pin_mask       (task_pin_mask),
        .wave_commit_req     (wave_commit_req_unused),
        .wave_commit_task_id (wave_commit_task_id_unused),
        .wave_writer_empty   (wave_writer_empty),
        .wave_player_busy    (waveform_busy),
        .wave_player_done    (waveform_done),
        .ex_complete         (ex_complete),
        .ex_result_valid     (ex_result_valid),
        .ex_result_data      (ex_result_data),
        .ex_pin_read_data    (ex_pin_read_data),
        .timing_busy         (timing_busy),
        .timing_active       (),
        .timing_timeout      (timing_timeout),
        .timing_error        (timing_error),
        .wave_busy           (),
        .wave_done           (),
        .sample_busy         (sample_busy_i),
        .sample_done         (sample_done_i),
        .sample_overflow     (sample_overflow_i),
        .sample_error        (sample_error_i),
        .branch_taken        (branch_taken),
        .branch_target       (branch_target),
        .sample_rx_ready     (sample_rx_ready),
        .sample_rx_valid     (sample_rx_valid),
        .sample_rx_data      (sample_rx_data),
        .sample_rx_bits      (sample_rx_bits),
        .sample_rx_level     (sample_rx_level),
        .id_valid            (id_valid),
        .id_rs1              (dec_rs1),
        .id_rs2              (dec_rs2),
        .id_rs3              (dec_rs3),
        .id_uses_rs1         (dec_uses_rs1),
        .id_uses_rs2         (dec_uses_rs2),
        .id_uses_rs3         (dec_uses_rs3),
        .ex_rs1              (ex_rs1),
        .ex_rs2              (ex_rs2),
        .ex_rs3              (ex_rs3),
        .ex_uses_rs3         (ex_uses_rs3),
        .ex_rd               (ex_rd),
        .ex_reg_write        (ex_reg_write),
        .wb_valid            (wb_valid),
        .wb_rd               (wb_rd),
        .wb_reg_write        (wb_reg_write),
        .wb_halt             (wb_halt),
        .pc_stall            (pc_stall),
        .if_id_stall         (if_id_stall),
        .id_ex_stall         (id_ex_stall),
        .ex_wb_stall         (ex_wb_stall),
        .if_id_flush         (if_id_flush),
        .id_ex_flush         (id_ex_flush),
        .ex_wb_flush         (ex_wb_flush),
        .fetch_enable        (fetch_enable),
        .halted              (halted_internal),
        .forward_a           (forward_a),
        .forward_b           (forward_b),
        .forward_c           (forward_c),
        .mem_ready           (1'b1)
    );

    // The execution block contains the pin controller. Keep the legacy
    // pin_out/pin_oe ports as aliases of the actual physical drive interface.
    assign pin_drive        = pin_drive_i;
    assign pin_drive_enable = pin_drive_enable_i;
    assign pin_out          = pin_drive_i;
    assign pin_oe           = pin_drive_enable_i;

    // ------------------------------------------------------------------------
    // EX/WB result metadata and writeback
    // ------------------------------------------------------------------------
    wire [1:0] ex_result_sel = ex_wb_from_pin ? 2'b01 : 2'b00;

    ex_wb_reg u_ex_wb (
        .clk                  (clk),
        .reset                (core_reset),
        .stall                (ex_wb_stall),
        .flush                (ex_wb_flush),
        .ex_result_valid      (ex_result_valid),
        .ex_result_rd         (ex_rd),
        .ex_result_reg_write  (ex_reg_write),
        .ex_result_sel        (ex_result_sel),
        .ex_result_data       (ex_result_data),
        .ex_pin_read_data     (ex_pin_read_data),
        .ex_ram_read_data     (16'd0),
        .ex_result_halt       (ex_halt),
        .ex_task_id           (ex_task_id),
        .wb_valid             (wb_valid),
        .wb_rd                (wb_rd),
        .wb_reg_write         (wb_reg_write),
        .wb_result_sel        (wb_result_sel),
        .wb_result_data       (wb_result_data),
        .wb_pin_read_data     (wb_pin_read_data),
        .wb_ram_read_data     (wb_ram_read_data),
        .wb_halt              (wb_halt),
        .wb_task_id           (wb_task_id)
    );

    writeback_stage u_writeback (
        .wb_valid       (wb_valid),
        .wb_reg_write   (wb_reg_write),
        .wb_rd          (wb_rd),
        .wb_result_sel  (wb_result_sel),
        .wb_exec_data   (wb_result_data),
        .wb_pin_data    (wb_pin_read_data),
        .wb_ram_data    (wb_ram_read_data),
        .rf_we          (rf_we),
        .rf_waddr       (rf_waddr),
        .rf_wdata       (rf_wdata)
    );

    // ------------------------------------------------------------------------
    // Shared waveform FIFO -> commit FIFO -> pin dispatcher -> four players.
    // Option B: one complete maximum-size task is buffered before dispatch.
    // ------------------------------------------------------------------------
    localparam integer WAVE_PTR_WIDTH = (WAVE_FIFO_DEPTH <= 2) ? 1 : $clog2(WAVE_FIFO_DEPTH);
    localparam integer WAVE_COUNT_WIDTH = $clog2(WAVE_FIFO_DEPTH + 1);
    localparam integer PLAYER_COUNT_WIDTH = $clog2(PLAYER_FIFO_DEPTH + 1);

    wire shared_wr_ready;
    wire shared_rd_valid;
    wire shared_rd_ready;
    wire [40:0] shared_rd_data;
    wire [WAVE_COUNT_WIDTH-1:0] shared_level;
    wire commit_full;
    wire commit_empty;
    wire [7:0] commit_head_task_id;
    wire [31:0] commit_head_start_time;
    wire [7:0] commit_head_pin_mask;
    wire commit_dispatch_done;

    // A COMMIT marker must have room in commit_fifo as well as waveform_fifo.
    // DATA entries are unaffected by commit_fifo fullness.
    assign wave_fifo_ready = shared_wr_ready &&
                             (!(wave_fifo_valid && wave_fifo_data[40]) || !commit_full);

    waveform_fifo #(
        .DATA_WIDTH(41),
        .DEPTH(WAVE_FIFO_DEPTH),
        .PTR_WIDTH(WAVE_PTR_WIDTH),
        .COUNT_WIDTH(WAVE_COUNT_WIDTH)
    ) u_shared_waveform_fifo (
        .clk(clk),
        .rst_n(~system_reset),
        .wr_valid(wave_fifo_valid),
        .wr_ready(shared_wr_ready),
        .wr_data(wave_fifo_data),
        .rd_valid(shared_rd_valid),
        .rd_ready(shared_rd_ready),
        .rd_data(shared_rd_data),
        .level(shared_level)
    );

    commit_fifo #(
        .TASK_ID_WIDTH(8),
        .DEPTH(WAVE_COMMIT_DEPTH)
    ) u_commit_fifo (
        .clk(clk),
        .rst(system_reset),
        .fifo_data(wave_fifo_data),
        .fifo_valid(wave_fifo_valid),
        .fifo_ready(wave_fifo_ready),
        .commit_start_time(current_task_start_time),
        .commit_pin_mask(task_pin_mask),
        .dispatch_done(commit_dispatch_done),
        .head_task_id(commit_head_task_id),
        .head_start_time(commit_head_start_time),
        .head_pin_mask(commit_head_pin_mask),
        .commit_full(commit_full),
        .commit_empty(commit_empty)
    );

    localparam integer NUM_PLAYERS = 2;

    wire [NUM_PLAYERS-1:0] player_task_start_valid;
    wire [7:0] player_task_id;
    wire [31:0] player_task_start_time;
    wire [7:0] player_task_pin_mask;
    wire [NUM_PLAYERS-1:0] player_fifo_wr_valid;
    wire [NUM_PLAYERS-1:0] player_fifo_wr_ready;
    wire [40:0] player_fifo_wr_data;
    wire [NUM_PLAYERS-1:0] player_available;
    wire [NUM_PLAYERS-1:0] player_busy;
    wire [NUM_PLAYERS-1:0] player_done;
    wire [NUM_PLAYERS-1:0] player_protocol_error;
    wire [NUM_PLAYERS*8-1:0] player_gpio_active;
    wire [NUM_PLAYERS*PLAYER_COUNT_WIDTH-1:0] player_fifo_level;
    wire [7:0] request_pin_mask;
    wire request_available;
    wire [7:0] gpio_free_mask;
    wire dispatcher_busy;
    wire dispatcher_error;
    wire [7:0] dispatcher_active_task_id;

    pin_dispatcher #(
        .NUM_PLAYERS(NUM_PLAYERS), .NUM_PINS(8), .TASK_ID_WIDTH(8), .DATA_WIDTH(41)
    ) u_pin_dispatcher (
        .clk(clk), .rst(system_reset),
        .commit_empty(commit_empty),
        .commit_head_task_id(commit_head_task_id),
        .commit_head_start_time(commit_head_start_time),
        .commit_head_pin_mask(commit_head_pin_mask),
        .commit_dispatch_done(commit_dispatch_done),
        .request_pin_mask(request_pin_mask),
        .request_available(request_available),
        .player_available(player_available),
        .waveform_rd_valid(shared_rd_valid),
        .waveform_rd_ready(shared_rd_ready),
        .waveform_rd_data(shared_rd_data),
        .player_fifo_wr_valid(player_fifo_wr_valid),
        .player_fifo_wr_ready(player_fifo_wr_ready),
        .player_fifo_wr_data(player_fifo_wr_data),
        .player_task_start_valid(player_task_start_valid),
        .player_task_id(player_task_id),
        .player_task_start_time(player_task_start_time),
        .player_task_pin_mask(player_task_pin_mask),
        .protocol_error(dispatcher_error),
        .busy(dispatcher_busy),
        .active_task_id_status(dispatcher_active_task_id)
    );

    wire [7:0] player_wave_gpio_mask;
    wire [7:0] player_wave_gpio_value;
    wire player_wave_gpio_write;
    wire player_subsystem_error;

    waveform_subsystem #(
        .NUM_PLAYERS(NUM_PLAYERS),
        .NUM_PINS(8),
        .TASK_ID_WIDTH(8),
        .DATA_WIDTH(41),
        .PLAYER_FIFO_DEPTH(PLAYER_FIFO_DEPTH)
    ) u_waveform_subsystem (
        .clk(clk), .rst(system_reset),
        .current_timestamp(timestamp),
        .player_task_start_valid(player_task_start_valid),
        .player_task_id(player_task_id),
        .player_task_start_time(player_task_start_time),
        .player_task_pin_mask(player_task_pin_mask),
        .player_fifo_wr_valid(player_fifo_wr_valid),
        .player_fifo_wr_ready(player_fifo_wr_ready),
        .player_fifo_wr_data(player_fifo_wr_data),
        .player_available(player_available),
        .player_busy(player_busy),
        .player_done(player_done),
        .player_protocol_error(player_protocol_error),
        .player_gpio_active(player_gpio_active),
        .player_fifo_level(player_fifo_level),
        .request_pin_mask(request_pin_mask),
        .request_available(request_available),
        .gpio_busy_mask(gpio_busy_mask),
        .gpio_free_mask(gpio_free_mask),
        .wave_gpio_write(player_wave_gpio_write),
        .wave_gpio_mask(player_wave_gpio_mask),
        .wave_gpio_value(player_wave_gpio_value),
        .subsystem_protocol_error(player_subsystem_error)
    );

    // Connect the four-player write combiner to the ONE pin_controller inside
    // execution.v. No second physical pin controller is instantiated.
    assign wave_gpio_write = player_wave_gpio_write;
    assign wave_gpio_mask  = player_wave_gpio_mask;
    assign wave_gpio_value = player_wave_gpio_value;

    // Commit metadata is captured on the actual shared FIFO write handshake.
    wire commit_fifo_fire = wave_fifo_valid && wave_fifo_ready && wave_fifo_data[40];
    always @(posedge clk or posedge system_reset) begin
        if (system_reset) begin
            task_commit_queued <= 1'b0;
            task_dispatch_complete <= 1'b0;
        end else begin
            if (dispatch_start_valid) begin
                task_commit_queued <= 1'b0;
                task_dispatch_complete <= 1'b0;
            end
            if (commit_fifo_fire)
                task_commit_queued <= 1'b1;
            if (commit_dispatch_done)
                task_dispatch_complete <= 1'b1;
        end
    end

    assign waveform_busy = dispatcher_busy | (shared_level != 0) | (|player_busy);
    assign waveform_done = |player_done;
    assign waveform_level = shared_level;
    assign waveform_active_task_id = dispatcher_active_task_id;

    // ------------------------------------------------------------------------
    // System status
    // ------------------------------------------------------------------------
    assign core_halted       = halted_internal;
    assign processor_busy    = core_running;
    assign processor_halted  = core_halted;

    assign sampling_busy     = sample_busy_i;
    assign sampling_done     = sample_done_i;
    assign sampling_overflow = sample_overflow_i;
    assign sampling_error    = sample_error_i;

endmodule

`default_nettype wire