// -----------------------------------------------------------------------------
// Resource-aware helper-engine task scheduler
//
// - Queues task descriptors containing a resource bitmask and opaque task data.
// - Dispatches one queued task per cycle when all its resources are available.
// - Supports multiple concurrent active tasks when their resource masks do not
//   conflict and an active slot is free.
// - Keeps resources claimed until the matching task ID completes.
// - Scans the queue for an eligible task, so a blocked task does not prevent a
//   later independent task from being dispatched.
//
// Verilog-2001 compatible.
// -----------------------------------------------------------------------------

module helper_engine #(
    parameter RESOURCE_COUNT = 5,
    parameter TASK_WIDTH     = 32,
    parameter TASK_ID_WIDTH  = 8,
    parameter QUEUE_DEPTH    = 4,
    parameter COUNT_WIDTH    = 3,
    parameter ACTIVE_SLOTS   = 2
) (
    input  wire                         clk,
    input  wire                         reset,

    // Task submission interface.
    input  wire                         task_valid,
    output wire                         task_ready,
    input  wire [RESOURCE_COUNT-1:0]    task_resource_req,
    input  wire [TASK_WIDTH-1:0]        task_data,

    // A 1 means the resource is free outside this scheduler.
    // The scheduler additionally masks out resources claimed by active tasks.
    input  wire [RESOURCE_COUNT-1:0]    resource_available,

    // Dispatch event. Metadata is valid when task_start is asserted.
    output reg                          task_start,
    output reg  [TASK_WIDTH-1:0]        active_task_data,
    output reg  [TASK_ID_WIDTH-1:0]     active_task_id,
    output reg  [RESOURCE_COUNT-1:0]    resource_claim,

    // Complete the active task identified by active_task_id.
    input  wire                         task_done_valid,
    input  wire [TASK_ID_WIDTH-1:0]     task_done_id,

    // Aggregate active-task/resource status.
    output wire                         task_active,
    output reg  [RESOURCE_COUNT-1:0]    active_resource_mask,
    output reg  [COUNT_WIDTH-1:0]       active_task_count,

    // Queue/status visibility.
    output wire                         queue_full,
    output wire                         queue_empty,
    output wire [COUNT_WIDTH-1:0]       queue_level
);

    reg [RESOURCE_COUNT-1:0] req_mem  [0:QUEUE_DEPTH-1];
    reg [TASK_WIDTH-1:0]     data_mem [0:QUEUE_DEPTH-1];
    reg [COUNT_WIDTH-1:0]    queue_count;

    reg [ACTIVE_SLOTS-1:0] active_valid;
    reg [RESOURCE_COUNT-1:0] active_req [0:ACTIVE_SLOTS-1];
    reg [TASK_ID_WIDTH-1:0] active_id [0:ACTIVE_SLOTS-1];

    reg [TASK_ID_WIDTH-1:0] next_task_id;

    reg [RESOURCE_COUNT-1:0] claimed_mask;
    reg [RESOURCE_COUNT-1:0] effective_available;
    reg [COUNT_WIDTH-1:0] selected_queue_index;
    reg [COUNT_WIDTH-1:0] free_slot_index;
    reg [COUNT_WIDTH-1:0] completion_slot_index;
    reg found_task;
    reg found_slot;
    reg found_completion;
    reg dispatch;

    integer i_claim;
    integer i_select;
    integer i_complete;
    integer i_reset;
    integer i_status;
    integer j;

    assign queue_full  = (queue_count == QUEUE_DEPTH);
    assign queue_empty = (queue_count == 0);
    assign queue_level = queue_count;
    assign task_ready  = !queue_full;
    assign task_active = |active_valid;

    // Build the aggregate resource claim from all currently active tasks.
    always @* begin
        claimed_mask = {RESOURCE_COUNT{1'b0}};
        for (i_claim = 0; i_claim < ACTIVE_SLOTS; i_claim = i_claim + 1) begin
            if (active_valid[i_claim])
                claimed_mask = claimed_mask | active_req[i_claim];
        end
        effective_available = resource_available & ~claimed_mask;
    end

    // Select the first eligible queued task and the first free active slot.
    // Queue order is preserved among tasks that are currently eligible.
    always @* begin
        selected_queue_index = {COUNT_WIDTH{1'b0}};
        free_slot_index       = {COUNT_WIDTH{1'b0}};
        found_task            = 1'b0;
        found_slot            = 1'b0;

        for (i_select = 0; i_select < QUEUE_DEPTH; i_select = i_select + 1) begin
            if ((i_select < queue_count) && !found_task &&
                ((req_mem[i_select] & effective_available) == req_mem[i_select])) begin
                selected_queue_index = i_select;
                found_task = 1'b1;
            end
        end

        for (i_select = 0; i_select < ACTIVE_SLOTS; i_select = i_select + 1) begin
            if (!active_valid[i_select] && !found_slot) begin
                free_slot_index = i_select;
                found_slot = 1'b1;
            end
        end
    end

    // Match completion by task ID. A completion frees its slot at the clock
    // edge; a newly dispatched task can use that slot on the following cycle.
    always @* begin
        completion_slot_index = {COUNT_WIDTH{1'b0}};
        found_completion = 1'b0;
        for (i_complete = 0; i_complete < ACTIVE_SLOTS; i_complete = i_complete + 1) begin
            if (active_valid[i_complete] && (active_id[i_complete] == task_done_id) &&
                !found_completion) begin
                completion_slot_index = i_complete;
                found_completion = 1'b1;
            end
        end
    end

    always @* begin
        dispatch = found_task && found_slot;
    end

    // Queue storage is compacted after an arbitrary eligible entry is removed.
    // A simultaneous enqueue is placed at the resulting queue tail.
    always @(posedge clk) begin
        if (reset) begin
            queue_count       <= {COUNT_WIDTH{1'b0}};
            active_valid      <= {ACTIVE_SLOTS{1'b0}};
            next_task_id      <= {TASK_ID_WIDTH{1'b0}};
            task_start        <= 1'b0;
            active_task_data  <= {TASK_WIDTH{1'b0}};
            active_task_id    <= {TASK_ID_WIDTH{1'b0}};
            resource_claim    <= {RESOURCE_COUNT{1'b0}};

            for (i_reset = 0; i_reset < QUEUE_DEPTH; i_reset = i_reset + 1) begin
                req_mem[i_reset]  <= {RESOURCE_COUNT{1'b0}};
                data_mem[i_reset] <= {TASK_WIDTH{1'b0}};
            end
            for (i_reset = 0; i_reset < ACTIVE_SLOTS; i_reset = i_reset + 1) begin
                active_req[i_reset] <= {RESOURCE_COUNT{1'b0}};
                active_id[i_reset]  <= {TASK_ID_WIDTH{1'b0}};
            end
        end else begin
            task_start <= 1'b0;

            // Retire the matching active task.
            if (task_done_valid && found_completion) begin
                active_valid[completion_slot_index] <= 1'b0;
                active_req[completion_slot_index]   <= {RESOURCE_COUNT{1'b0}};
            end

            // Dispatch one eligible task into a free active slot.
            if (dispatch) begin
                active_valid[free_slot_index] <= 1'b1;
                active_req[free_slot_index]   <= req_mem[selected_queue_index];
                active_id[free_slot_index]    <= next_task_id;

                active_task_data <= data_mem[selected_queue_index];
                active_task_id   <= next_task_id;
                resource_claim   <= req_mem[selected_queue_index];
                task_start       <= 1'b1;
                next_task_id     <= next_task_id + 1'b1;
            end

            // Remove the selected descriptor, preserving the relative order
            // of all other queued descriptors.
            if (dispatch) begin
                for (j = 0; j < QUEUE_DEPTH-1; j = j + 1) begin
                    if ((j >= selected_queue_index) && (j < queue_count-1)) begin
                        req_mem[j]  <= req_mem[j+1];
                        data_mem[j] <= data_mem[j+1];
                    end
                end
            end

            // Enqueue at the old tail, or at the vacated tail when dispatching.
            if (task_valid && task_ready) begin
                if (dispatch) begin
                    if (queue_count != 0) begin
                        req_mem[queue_count-1'b1]  <= task_resource_req;
                        data_mem[queue_count-1'b1] <= task_data;
                    end
                end else begin
                    req_mem[queue_count]  <= task_resource_req;
                    data_mem[queue_count] <= task_data;
                end
            end

            case ({(task_valid && task_ready), dispatch})
                2'b10: queue_count <= queue_count + 1'b1;
                2'b01: queue_count <= queue_count - 1'b1;
                default: queue_count <= queue_count;
            endcase

        end
    end

    // Combinational aggregate status reflects current active slots.
    always @* begin
        active_task_count = {COUNT_WIDTH{1'b0}};
        active_resource_mask = {RESOURCE_COUNT{1'b0}};
        for (i_status = 0; i_status < ACTIVE_SLOTS; i_status = i_status + 1) begin
            if (active_valid[i_status]) begin
                active_task_count = active_task_count + 1'b1;
                active_resource_mask = active_resource_mask | active_req[i_status];
            end
        end
    end

endmodule
