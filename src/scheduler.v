
`default_nettype none

module scheduler (
    input  wire        clk,
    input  wire        reset,

    // ========================================================
    // ENQUEUE: SPI programmer -> Scheduler
    // ========================================================

    input  wire        task_valid,
    output wire        task_ready,

    input  wire [31:0] task_deadline,
    input  wire [7:0]  task_id,
    input wire [31:0] task_start_time,

    input  wire [7:0]  task_start_addr,
    input  wire [8:0]  task_program_length,

    // ========================================================
    // HEAD: Scheduler -> Dispatcher
    // ========================================================

    output wire        head_valid,
    input  wire        head_ready,

    output wire [31:0] head_deadline,
    output wire [7:0]  head_task_id,
    output wire [31:0] head_start_time,

    output wire [7:0]  head_start_addr,
    output wire [8:0]  head_program_length,

    // ========================================================
    // STATUS
    // ========================================================

    output wire        full,
    output wire        empty,
    output wire [3:0]  occupancy
);

    localparam integer DEPTH = 8;

    // ========================================================
    // QUEUE STORAGE
    // Entry 0 always contains the earliest deadline.
    // ========================================================

    reg [31:0] deadline_mem [0:DEPTH-1];
    reg [31:0] start_time_mem [0:DEPTH-1];
    reg [7:0]  task_id_mem [0:DEPTH-1];
    reg [7:0]  start_addr_mem [0:DEPTH-1];
    reg [8:0]  program_length_mem [0:DEPTH-1];

    reg [3:0] count;

    // ========================================================
    // STATUS AND HEAD OUTPUTS
    // ========================================================

    assign empty     = (count == 0);
    assign full      = (count == DEPTH);
    assign occupancy = count;

    assign head_valid = !empty;

    assign head_deadline       = deadline_mem[0];
    assign head_start_time = start_time_mem[0];
    assign head_task_id        = task_id_mem[0];
    assign head_start_addr     = start_addr_mem[0];
    assign head_program_length = program_length_mem[0];

    // ========================================================
    // HANDSHAKE
    // ========================================================

    wire pop_fire;
    wire push_fire;

    assign pop_fire = head_valid && head_ready;

    // A simultaneous dequeue makes room in a full queue.
    assign task_ready = !full || pop_fire;

    assign push_fire = task_valid && task_ready;

    // Number of entries remaining after a possible dequeue.
    wire [3:0] count_after_pop;

    assign count_after_pop =
        count - (pop_fire ? 4'd1 : 4'd0);

    // ========================================================
    // DEADLINE COMPARATOR
    // Supports timestamp wraparound if compared deadlines
    // differ by less than 2^31 cycles.
    // ========================================================

    function deadline_before;
        input [31:0] a;
        input [31:0] b;
        begin
            deadline_before = ($signed(a - b) < 0);
        end
    endfunction

    // ========================================================
    // PARALLEL DEADLINE COMPARISON
    // ========================================================

    wire [DEPTH-1:0] compare_mask;

    genvar g;

    generate

        for (g = 0; g < DEPTH-1; g = g + 1) begin : GEN_CMP

            assign compare_mask[g] =
                pop_fire
                ? ((g < count_after_pop) &&
                   deadline_before(task_deadline,
                                   deadline_mem[g+1]))

                : ((g < count) &&
                   deadline_before(task_deadline,
                                   deadline_mem[g]));

        end

        // Last comparator: no next entry exists during dequeue.
        assign compare_mask[DEPTH-1] =
            !pop_fire &&
            ((DEPTH-1) < count) &&
            deadline_before(task_deadline,
                            deadline_mem[DEPTH-1]);

    endgenerate

    // ========================================================
    // PRIORITY ENCODER
    // ========================================================

    reg [3:0] insert_pos;

    always @(*) begin

        insert_pos = count_after_pop;

        casex (compare_mask)

            8'bxxxxxxx1: insert_pos = 0;
            8'bxxxxxx10: insert_pos = 1;
            8'bxxxxx100: insert_pos = 2;
            8'bxxxx1000: insert_pos = 3;
            8'bxxx10000: insert_pos = 4;
            8'bxx100000: insert_pos = 5;
            8'bx1000000: insert_pos = 6;
            8'b10000000: insert_pos = 7;

            default:    insert_pos = count_after_pop;

        endcase

    end

    // ========================================================
    // SEQUENTIAL QUEUE UPDATE
    // ========================================================

    integer r;

    always @(posedge clk or posedge reset) begin

        if (reset) begin

            count <= 4'd0;

            for (r = 0; r < DEPTH; r = r + 1) begin

                deadline_mem[r]       <= 32'd0;
                start_time_mem[r] <= 32'd0;
                task_id_mem[r]        <= 8'd0;
                start_addr_mem[r]     <= 8'd0;
                program_length_mem[r] <= 9'd0;

            end

        end
        else begin

            case ({push_fire, pop_fire})

                // ============================================
                // BOTH ENQUEUE AND DEQUEUE
                // ============================================

                2'b11: begin

                    // Logical queue after dequeue:
                    // old entries [1 ... count-1].
                    //
                    // Insert incoming task at insert_pos.

                    for (r = 0; r < DEPTH; r = r + 1) begin

                        if (r < insert_pos) begin

                            deadline_mem[r] <= deadline_mem[r+1];
                            start_time_mem[r] <= start_time_mem[r+1];
                            task_id_mem[r] <= task_id_mem[r+1];
                            start_addr_mem[r] <= start_addr_mem[r+1];
                            program_length_mem[r] <= program_length_mem[r+1];

                        end
                        else if (r == insert_pos) begin

                            deadline_mem[r] <= task_deadline;
                            start_time_mem[r] <= task_start_time;
                            task_id_mem[r] <= task_id;
                            start_addr_mem[r] <= task_start_addr;
                            program_length_mem[r] <= task_program_length;

                        end
                        else if (r < count) begin

                            // Entries after insertion point
                            // retain their original positions.

                            deadline_mem[r] <= deadline_mem[r];
                            start_time_mem[r] <= start_time_mem[r];
                            task_id_mem[r] <= task_id_mem[r];
                            start_addr_mem[r] <= start_addr_mem[r];
                            program_length_mem[r] <= program_length_mem[r];

                        end
                        else begin

                            deadline_mem[r] <= 32'd0;
                            start_time_mem[r] <= 32'd0;
                            task_id_mem[r] <= 8'd0;
                            start_addr_mem[r] <= 8'd0;
                            program_length_mem[r] <= 9'd0;

                        end

                    end

                    // One task removed, one task inserted.
                    count <= count;

                end

                // ============================================
                // ENQUEUE ONLY
                // ============================================

                2'b10: begin

                    for (r = 0; r < DEPTH; r = r + 1) begin

                        if (r < insert_pos) begin

                            deadline_mem[r] <= deadline_mem[r];
                            start_time_mem[r] <= start_time_mem[r];
                            task_id_mem[r] <= task_id_mem[r];
                            start_addr_mem[r] <= start_addr_mem[r];
                            program_length_mem[r] <= program_length_mem[r];

                        end
                        else if (r == insert_pos) begin

                            deadline_mem[r] <= task_deadline;
                            start_time_mem[r] <= task_start_time;
                            task_id_mem[r] <= task_id;
                            start_addr_mem[r] <= task_start_addr;
                            program_length_mem[r] <= task_program_length;

                        end
                        else if (r <= count) begin

                            deadline_mem[r] <= deadline_mem[r-1];
                            start_time_mem[r] <= start_time_mem[r-1];
                            task_id_mem[r] <= task_id_mem[r-1];
                            start_addr_mem[r] <= start_addr_mem[r-1];
                            program_length_mem[r] <= program_length_mem[r-1];

                        end
                        else begin

                            deadline_mem[r] <= 32'd0;
                            start_time_mem[r] <= 32'd0;
                            task_id_mem[r] <= 8'd0;
                            start_addr_mem[r] <= 8'd0;
                            program_length_mem[r] <= 9'd0;

                        end

                    end

                    count <= count + 1'b1;

                end

                // ============================================
                // DEQUEUE ONLY
                // ============================================

                2'b01: begin

                    for (r = 0; r < DEPTH; r = r + 1) begin

                        if (r < count - 1'b1) begin

                            deadline_mem[r] <= deadline_mem[r+1];
                            start_time_mem[r] <= start_time_mem[r+1];
                            task_id_mem[r] <= task_id_mem[r+1];
                            start_addr_mem[r] <= start_addr_mem[r+1];
                            program_length_mem[r] <= program_length_mem[r+1];

                        end
                        else begin

                            deadline_mem[r] <= 32'd0;
                            task_id_mem[r] <= 8'd0;
                            start_addr_mem[r] <= 8'd0;
                            program_length_mem[r] <= 9'd0;

                        end

                    end

                    count <= count - 1'b1;

                end

                // ============================================
                // NO OPERATION
                // ============================================

                default: begin
                    count <= count;
                end

            endcase

        end
    end

endmodule

`default_nettype wire