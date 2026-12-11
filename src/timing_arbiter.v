
module timing_arbiter (
    input wire clk,
    input wire reset,

    // =================================================
    // MAIN PROCESSOR INTERFACE
    // =================================================

    input wire main_timing_req,
    output wire main_timing_ready,
    output wire main_timing_accept,

    input wire [1:0] main_timing_op,
    input wire [15:0] main_delay_value,
    input wire [7:0] main_pin_value,
    input wire [2:0] main_pin_index,
    input wire [1:0] main_wait_cond,
    input wire [15:0] main_timeout_value,

    output wire main_busy,
    output wire main_done,
    output wire main_timeout,
    output wire main_error,

    // =================================================
    // HELPER PROCESSOR INTERFACE
    // =================================================

    input wire helper_timing_req,
    output wire helper_timing_ready,
    output wire helper_timing_accept,

    input wire [1:0] helper_timing_op,
    input wire [15:0] helper_delay_value,
    input wire [7:0] helper_pin_value,
    input wire [2:0] helper_pin_index,
    input wire [1:0] helper_wait_cond,
    input wire [15:0] helper_timeout_value,

    output wire helper_busy,
    output wire helper_done,
    output wire helper_timeout,
    output wire helper_error
);

    // =================================================
    // TIMING ENGINE INTERFACE
    // =================================================

    reg engine_req;
    wire engine_ready;
    wire engine_accept;

    reg [1:0] engine_timing_op;
    reg [15:0] engine_delay_value;
    reg [7:0] engine_pin_value;
    reg [2:0] engine_pin_index;
    reg [1:0] engine_wait_cond;
    reg [15:0] engine_timeout_value;

    wire engine_busy;
    wire engine_done;
    wire engine_timeout;
    wire engine_error;

    // =================================================
    // OWNER ENCODING
    // =================================================

    localparam OWNER_NONE   = 2'b00;
    localparam OWNER_MAIN   = 2'b01;
    localparam OWNER_HELPER = 2'b10;

    reg [1:0] owner;
    reg owner_valid;

    // =================================================
    // ARBITRATION
    // Main processor has priority.
    // =================================================

    wire resource_available;

    assign resource_available =
        !owner_valid && engine_ready;

    assign main_timing_ready =
        resource_available;

    assign helper_timing_ready =
        resource_available && !main_timing_req;

    // Processor-side handshakes
    assign main_timing_accept =
        main_timing_req && main_timing_ready;

    assign helper_timing_accept =
        helper_timing_req && helper_timing_ready;

    // =================================================
    // REQUEST AND PAYLOAD MUX
    // =================================================

    always @(*) begin

        engine_req = 1'b0;

        engine_timing_op = 2'b00;
        engine_delay_value = 16'b0;
        engine_pin_value = 8'b0;
        engine_pin_index = 3'b0;
        engine_wait_cond = 2'b00;
        engine_timeout_value = 16'b0;

        if (main_timing_accept) begin

            engine_req = 1'b1;

            engine_timing_op = main_timing_op;
            engine_delay_value = main_delay_value;
            engine_pin_value = main_pin_value;
            engine_pin_index = main_pin_index;
            engine_wait_cond = main_wait_cond;
            engine_timeout_value = main_timeout_value;

        end

        else if (helper_timing_accept) begin

            engine_req = 1'b1;

            engine_timing_op = helper_timing_op;
            engine_delay_value = helper_delay_value;
            engine_pin_value = helper_pin_value;
            engine_pin_index = helper_pin_index;
            engine_wait_cond = helper_wait_cond;
            engine_timeout_value = helper_timeout_value;

        end

    end

    // =================================================
    // TIMING ENGINE
    // =================================================

    timing_engine u_timing_engine (
        .clk(clk),
        .reset(reset),

        .req(engine_req),
        .ready(engine_ready),
        .accept(engine_accept),

        .start(engine_accept),
        .timing_op(engine_timing_op),

        .delay_value(engine_delay_value),

        .pin_value(engine_pin_value),
        .pin_index(engine_pin_index),
        .wait_cond(engine_wait_cond),
        .timeout_value(engine_timeout_value),

        .busy(engine_busy),
        .done(engine_done),
        .timeout(engine_timeout),
        .error(engine_error)
    );

    // =================================================
    // OWNERSHIP MANAGEMENT
    // =================================================

    always @(posedge clk) begin

        if (reset) begin

            owner_valid <= 1'b0;
            owner <= OWNER_NONE;

        end

        else begin

            // Acquire ownership on engine acceptance.
            if (engine_accept) begin

                owner_valid <= 1'b1;

                if (main_timing_accept)
                    owner <= OWNER_MAIN;
                else
                    owner <= OWNER_HELPER;

            end

            // Release ownership after operation completion.
            else if (owner_valid && engine_done) begin

                owner_valid <= 1'b0;
                owner <= OWNER_NONE;

            end

        end

    end

    // =================================================
    // STATUS ROUTING
    // =================================================

    assign main_busy =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_busy;

    assign main_done =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_done;

    assign main_timeout =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_timeout;

    assign main_error =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_error;


    assign helper_busy =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_busy;

    assign helper_done =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_done;

    assign helper_timeout =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_timeout;

    assign helper_error =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_error;

endmodule
