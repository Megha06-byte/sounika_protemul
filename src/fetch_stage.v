
`default_nettype none

module fetch_stage (
    input wire clk,
    input wire reset,
    input wire imem_reset,

    // IF/ID backpressure
    input wire stall,

    // Branch redirect
    input wire branch_taken,
    input wire [7:0] branch_target,

    // Task interface
    input wire       task_start_valid,
    input wire [7:0] task_start_id,
    input wire [7:0] task_start_addr,
    input wire [8:0] task_program_length,
    input wire       task_done,

    output reg [7:0] fetch_task_id,

    // Instruction memory programming interface
    input wire        prog_we,
    input wire [7:0]  prog_addr,
    input wire [15:0] prog_data,
    input wire        prog_clear,

    // Fetch output
    output reg  [7:0]  fetch_pc,
    output wire [15:0] fetch_instruction,
    output wire        fetch_valid,

    // Task-level readiness for dispatcher
    output wire fetch_ready
);

    // 9-bit PC: can represent address 256 without wrapping.
    reg [8:0] pc;

    // Task address range: [task_start_pc, task_end_pc).
    reg [8:0]  task_start_pc;
    reg [9:0]  task_end_pc;

    reg task_active;
    reg read_expected;

    // Existing valid-path tracking
    reg is_instr_valid;

    // Fetch response buffer
    reg        response_valid;
    reg [7:0]  pending_pc;
    reg [15:0] response_instruction;

    wire [15:0] instr_out;
    wire        imem_valid;

    // Task-level readiness, independent of IF/ID readiness.
    assign fetch_ready = !task_active || task_done;

    // Check that the next sequential PC belongs to this task
    // and is a valid physical instruction-memory address.
    wire pc_in_task =
        ({1'b0, pc} >= {1'b0, task_start_pc}) &&
        ({1'b0, pc} < task_end_pc) &&
        (pc < 9'd256);

    // Branch targets must also remain inside the task.
    wire branch_target_in_task =
        ({2'b00, branch_target} >= {1'b0, task_start_pc}) &&
        ({2'b00, branch_target} < task_end_pc);

    // Fetch-to-IF/ID handshake.
    wire fetch_fire = fetch_valid && !stall;

    // Issue a new read only when the previous read has returned
    // and the current response can be consumed or the buffer is empty.
    wire imem_read_en =
    task_active &&
    pc_in_task &&
    !stall &&
    !read_expected &&
    !prog_we &&
    (!response_valid || fetch_fire);

    instruction_memory IMEM (
        .clk               (clk),
        .reset             (imem_reset),
        .read_addr         (pc[7:0]),
        .read_enable       (imem_read_en),
        .instruction       (instr_out),
        .instruction_valid (imem_valid),
        .prog_we           (prog_we),
        .prog_addr         (prog_addr),
        .prog_data         (prog_data),
        .prog_clear        (prog_clear)
    );

    // Present the buffered response until IF/ID accepts it.
    assign fetch_valid =
        task_active &&
        response_valid &&
        is_instr_valid &&
        !(branch_taken && task_active);

    assign fetch_instruction =
        fetch_valid ? response_instruction : 16'h0000;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            pc                    <= 9'd0;
            task_start_pc         <= 9'd0;
            task_end_pc           <= 10'd0;
            fetch_pc              <= 8'd0;
            fetch_task_id         <= 8'd0;
            task_active           <= 1'b0;
            is_instr_valid        <= 1'b0;
            read_expected         <= 1'b0;
            response_valid        <= 1'b0;
            pending_pc            <= 8'd0;
            response_instruction  <= 16'd0;
        end

        // Synchronous program-clear handling.
        else if (prog_clear) begin
            pc                    <= 9'd0;
            task_start_pc         <= 9'd0;
            task_end_pc           <= 10'd0;
            fetch_pc              <= 8'd0;
            fetch_task_id         <= 8'd0;
            task_active           <= 1'b0;
            is_instr_valid        <= 1'b0;
            read_expected         <= 1'b0;
            response_valid        <= 1'b0;
            pending_pc            <= 8'd0;
            response_instruction  <= 16'd0;
        end

        else begin

            // Start a new task.
            if (task_start_valid) begin
                read_expected        <= 1'b0;
                response_valid       <= 1'b0;

                pc                   <= {1'b0, task_start_addr};
                task_start_pc        <= {1'b0, task_start_addr};
                task_end_pc          <=
                    {2'b00, task_start_addr} + {1'b0, task_program_length};

                fetch_task_id        <= task_start_id;
                task_active          <= 1'b1;
                is_instr_valid       <= 1'b0;
            end

            // Current CPU task completed.
            else if (task_done) begin
                read_expected   <= 1'b0;
                response_valid  <= 1'b0;
                task_active     <= 1'b0;
                is_instr_valid  <= 1'b0;
            end

            // Branch taken: discard the sequential-path fetch.
            else if (branch_taken && task_active) begin
                read_expected   <= 1'b0;
                response_valid  <= 1'b0;
                is_instr_valid  <= 1'b0;

                if (branch_target_in_task)
                    pc <= {1'b0, branch_target};
                else
                    pc <= task_end_pc[8:0];
            end

            else begin
                // Track whether a memory response is expected.
                read_expected <= imem_read_en;

                // Consume the buffered instruction only when
                // IF/ID accepts it.
                if (fetch_fire)
                    response_valid <= 1'b0;

                // Capture the response to the previous read.
                if (read_expected && imem_valid) begin
                    response_valid       <= 1'b1;
                    response_instruction <= instr_out;
                    fetch_pc             <= pending_pc;
                end

                // Issue a new instruction read.
                if (imem_read_en) begin
                    pending_pc     <= pc[7:0];
                    pc             <= pc + 1'b1;
                    is_instr_valid <= 1'b1;
                end
            end
        end
    end

endmodule

`default_nettype wire
