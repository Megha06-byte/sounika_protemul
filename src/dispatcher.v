
`default_nettype none

module dispatcher (

    input  wire        clk,
    input  wire        reset,

    // ---------------------------------------------------------
    // Scheduler -> Dispatcher
    // ---------------------------------------------------------

    input  wire        head_valid,
    output wire        head_ready,

    input  wire [31:0] head_deadline,
    input wire [31:0] head_start_time,
    input  wire [7:0]  head_task_id,
    input  wire [7:0]  head_start_addr,
    input  wire [8:0]  head_program_length,

    // ---------------------------------------------------------
    // Processor availability
    // ---------------------------------------------------------

    input  wire        cpu_ready,

    // ---------------------------------------------------------
    // Dispatcher -> Processor
    // ---------------------------------------------------------

    output wire        start_valid,
    output wire [31:0] start_deadline,
    output wire [7:0]  start_task_id,
    output wire [31:0] start_start_time,
    output wire [7:0]  start_pc,
    output wire [8:0]  start_program_length

);

    // ---------------------------------------------------------
    // Dispatch handshake
    // ---------------------------------------------------------

    assign head_ready = cpu_ready && head_valid;

    // The same handshake both pops the scheduler head
    // and launches the task in the processor.
    assign start_valid = head_ready;

    // Forward the selected task descriptor.
    assign start_deadline       = head_deadline;
    assign start_start_time = head_start_time;
    assign start_task_id        = head_task_id;
    assign start_pc             = head_start_addr;
    assign start_program_length = head_program_length;

endmodule

`default_nettype wire

