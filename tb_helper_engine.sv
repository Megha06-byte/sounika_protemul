`timescale 1ns/1ps

// Workload sweep for the multi-active-task helper_engine.
// This is a scheduler-level benchmark: each dispatched task is represented
// by a countdown model. It measures scheduling/concurrency, not real SPI/UART RTL.

module tb_helper_engine;
    localparam integer RESOURCE_COUNT = 5;
    localparam integer TASK_WIDTH = 32;
    localparam integer TASK_ID_WIDTH = 8;
    localparam integer QUEUE_DEPTH = 4;
    localparam integer COUNT_WIDTH = 3;
    localparam integer ACTIVE_SLOTS = 2;
    localparam integer CLK_PERIOD_NS = 10;
    localparam integer MAX_TASKS = 4;

    reg clk = 0;
    reg reset = 1;
    reg task_valid = 0;
    reg [RESOURCE_COUNT-1:0] task_resource_req = 0;
    reg [TASK_WIDTH-1:0] task_data = 0;
    wire task_ready;
    wire task_start;
    wire [TASK_WIDTH-1:0] active_task_data;
    wire [TASK_ID_WIDTH-1:0] active_task_id;
    wire [RESOURCE_COUNT-1:0] resource_claim;
    reg task_done_valid = 0;
    reg [TASK_ID_WIDTH-1:0] task_done_id = 0;
    wire task_active;
    wire [RESOURCE_COUNT-1:0] active_resource_mask;
    wire [COUNT_WIDTH-1:0] active_task_count;
    wire queue_full, queue_empty;
    wire [COUNT_WIDTH-1:0] queue_level;

    integer cycle_count = 0;
    integer done_count = 0;
    integer dispatch_count = 0;
    integer first_dispatch_cycle = -1;
    integer last_completion_cycle = -1;
    integer overlap_cycles = 0;
    integer sequential_cycles = 0;
    integer helper_cycles = 0;
    integer saved_cycles = 0;
    real saving_percent = 0.0;

    reg model_busy [0:ACTIVE_SLOTS-1];
    reg [TASK_ID_WIDTH-1:0] model_id [0:ACTIVE_SLOTS-1];
    integer model_remaining [0:ACTIVE_SLOTS-1];
    integer model_task_index [0:ACTIVE_SLOTS-1];
    integer configured_duration [0:MAX_TASKS-1];
    integer configured_count = 0;
    integer finish_cycle [0:MAX_TASKS-1];
    integer dispatch_cycle [0:MAX_TASKS-1];

    integer i, k, free_slot;
    integer case_number = 0;

    always #(CLK_PERIOD_NS/2) clk = ~clk;

    helper_engine #(
        .RESOURCE_COUNT(RESOURCE_COUNT),
        .TASK_WIDTH(TASK_WIDTH),
        .TASK_ID_WIDTH(TASK_ID_WIDTH),
        .QUEUE_DEPTH(QUEUE_DEPTH),
        .COUNT_WIDTH(COUNT_WIDTH),
        .ACTIVE_SLOTS(ACTIVE_SLOTS)
    ) dut (
        .clk(clk), .reset(reset),
        .task_valid(task_valid), .task_ready(task_ready),
        .task_resource_req(task_resource_req), .task_data(task_data),
        .resource_available({RESOURCE_COUNT{1'b1}}),
        .task_start(task_start), .active_task_data(active_task_data),
        .active_task_id(active_task_id), .resource_claim(resource_claim),
        .task_done_valid(task_done_valid), .task_done_id(task_done_id),
        .task_active(task_active), .active_resource_mask(active_resource_mask),
        .active_task_count(active_task_count),
        .queue_full(queue_full), .queue_empty(queue_empty), .queue_level(queue_level)
    );

    // Task executor models. Completion is reported to the scheduler by ID.
    always @(posedge clk) begin
        if (reset) begin
            cycle_count <= 0;
            task_done_valid <= 0;
            task_done_id <= 0;
            done_count = 0;
            dispatch_count = 0;
            first_dispatch_cycle = -1;
            last_completion_cycle = -1;
            overlap_cycles = 0;
            for (i = 0; i < ACTIVE_SLOTS; i = i + 1) begin
                model_busy[i] = 0;
                model_id[i] = 0;
                model_remaining[i] = 0;
                model_task_index[i] = -1;
            end
            for (i = 0; i < MAX_TASKS; i = i + 1) begin
                finish_cycle[i] = -1;
                dispatch_cycle[i] = -1;
            end
        end else begin
            cycle_count <= cycle_count + 1;
            task_done_valid <= 0;

            if (model_busy[0] && model_busy[1])
                overlap_cycles = overlap_cycles + 1;

            for (i = 0; i < ACTIVE_SLOTS; i = i + 1) begin
                if (model_busy[i]) begin
                    if (model_remaining[i] <= 1) begin
                        model_busy[i] = 0;
                        model_remaining[i] = 0;
                        task_done_valid <= 1;
                        task_done_id <= model_id[i];
                        done_count = done_count + 1;
                        last_completion_cycle = cycle_count;
                        if (model_task_index[i] >= 0 && model_task_index[i] < MAX_TASKS)
                            finish_cycle[model_task_index[i]] = cycle_count;
                        $display("    task %0d completed at cycle %0d", model_task_index[i], cycle_count);
                    end else begin
                        model_remaining[i] = model_remaining[i] - 1;
                    end
                end
            end
        end
    end

    // Dispatch pulses are registered by the DUT; capture them on the falling edge.
    always @(negedge clk) begin
        if (!reset && task_start) begin
            free_slot = -1;
            for (k = 0; k < ACTIVE_SLOTS; k = k + 1)
                if (!model_busy[k] && free_slot == -1)
                    free_slot = k;

            if (free_slot == -1)
                $fatal(1, "Dispatch occurred with no free executor model slot");

            model_busy[free_slot] = 1;
            model_id[free_slot] = active_task_id;
            model_remaining[free_slot] = active_task_data[15:0];
            model_task_index[free_slot] = active_task_data[18:16];
            dispatch_count = dispatch_count + 1;
            if (first_dispatch_cycle < 0)
                first_dispatch_cycle = cycle_count;
            if (model_task_index[free_slot] >= 0 && model_task_index[free_slot] < MAX_TASKS)
                dispatch_cycle[model_task_index[free_slot]] = cycle_count;

            $display("    dispatch task %0d: duration=%0d, resource_mask=%b, slot=%0d, cycle=%0d",
                     model_task_index[free_slot], model_remaining[free_slot],
                     resource_claim, free_slot, cycle_count);
        end
    end

    task submit_one;
        input integer task_index;
        input integer duration;
        reg [RESOURCE_COUNT-1:0] mask;
        begin
            mask = ({{(RESOURCE_COUNT-1){1'b0}},1'b1} << task_index);
            @(negedge clk);
            while (!task_ready) @(negedge clk);
            task_resource_req = mask;
            task_data = {13'd0, task_index[2:0], duration[15:0]};
            task_valid = 1;
            @(negedge clk);
            task_valid = 0;
        end
    endtask

    task run_case;
        input [8*40-1:0] case_name;
        input integer number_of_tasks;
        input integer d0;
        input integer d1;
        input integer d2;
        input integer d3;
        integer idx;
        begin
            case_number = case_number + 1;
            configured_count = number_of_tasks;
            configured_duration[0] = d0;
            configured_duration[1] = d1;
            configured_duration[2] = d2;
            configured_duration[3] = d3;
            sequential_cycles = 0;
            for (idx = 0; idx < number_of_tasks; idx = idx + 1)
                sequential_cycles = sequential_cycles + configured_duration[idx];

            $display("\n============================================================");
            $display("CASE %0d: %0s", case_number, case_name);
            $display("Tasks=%0d, active slots=%0d", number_of_tasks, ACTIVE_SLOTS);
            $display("Sequential baseline (sum of task durations): %0d cycles", sequential_cycles);
            for (idx = 0; idx < number_of_tasks; idx = idx + 1)
                $display("    task %0d duration: %0d cycles", idx, configured_duration[idx]);

            reset = 1;
            task_valid = 0;
            repeat (4) @(negedge clk);
            reset = 0;

            // Single producer interface: enqueue descriptors one by one.
            for (idx = 0; idx < number_of_tasks; idx = idx + 1)
                submit_one(idx, configured_duration[idx]);

            wait (done_count == number_of_tasks);
            @(negedge clk);
            helper_cycles = last_completion_cycle - first_dispatch_cycle;
            saved_cycles = sequential_cycles - helper_cycles;
            if (sequential_cycles > 0)
                saving_percent = 100.0 * saved_cycles / sequential_cycles;
            else
                saving_percent = 0.0;

            $display("\n--------------- CASE %0d RESULTS ---------------", case_number);
            $display("Sequential baseline       : %0d cycles", sequential_cycles);
            $display("Helper-engine makespan    : %0d cycles", helper_cycles);
            $display("Measured overlap          : %0d cycles", overlap_cycles);
            $display("Cycles saved              : %0d cycles", saved_cycles);
            $display("Percentage saved          : %0.2f%%", saving_percent);
            $display("Dispatches / completions  : %0d / %0d", dispatch_count, done_count);
            for (idx = 0; idx < number_of_tasks; idx = idx + 1)
                $display("Task %0d: dispatch=%0d, completion=%0d", idx,
                         dispatch_cycle[idx], finish_cycle[idx]);

            if (dispatch_count != number_of_tasks || done_count != number_of_tasks)
                $fatal(1, "CASE %0d failed: task dispatch/completion mismatch", case_number);
            if (number_of_tasks > 1 && overlap_cycles == 0)
                $fatal(1, "CASE %0d failed: expected concurrent overlap", case_number);
            if (helper_cycles <= 0)
                $fatal(1, "CASE %0d failed: invalid makespan", case_number);
            $display("PASS: case %0d completed", case_number);
        end
    endtask

    initial begin
        // Original measured SPI/UART ratio: confirms the small-gain control case.
        run_case("Original SPI 8350 + UART 111", 2, 8350, 111, 0, 0);

        // Balanced pair: near-50% theoretical reduction with two active slots.
        run_case("Balanced pair 8350 + 8350", 2, 8350, 8350, 0, 0);

        // Medium balanced pair.
        run_case("Balanced pair 4000 + 4000", 2, 4000, 4000, 0, 0);

        // Four independent tasks, scheduled in two concurrent waves.
        run_case("Four tasks 8000 + 7000 + 6000 + 5000", 4,
                 8000, 7000, 6000, 5000);

        // Four balanced tasks: ideal makespan is approximately half the sum.
        run_case("Four balanced tasks, 4 x 5000", 4,
                 5000, 5000, 5000, 5000);

        $display("\nALL WORKLOAD-SWEEP CASES PASSED.");
        $finish;
    end

    initial begin
        #2000000;
        $fatal(1, "GLOBAL TIMEOUT: workload sweep did not finish");
    end
endmodule
