
module sampling_arbiter #(
    parameter FIFO_DEPTH  = 16,
    parameter PTR_WIDTH   = 4,
    parameter COUNT_WIDTH = 5
) (
    input wire clk,
    input wire reset,

    // =================================================
    // COMMON GPIO INPUT
    // =================================================

    input wire [7:0] pin_sampled,

    // =================================================
    // MAIN PROCESSOR REQUEST INTERFACE
    // =================================================

    input wire main_sample_req,
    output wire main_sample_ready,
    output wire main_sample_accept,

    input wire main_sample_stop,

    input wire main_cfg_raw_mode,
    input wire [7:0] main_cfg_capture_mask,
    input wire [2:0] main_cfg_data_pin,

    input wire main_cfg_trigger_enable,
    input wire [2:0] main_cfg_trigger_pin,
    input wire main_cfg_trigger_rising,
    input wire main_cfg_trigger_qual_enable,
    input wire [2:0] main_cfg_trigger_qual_pin,
    input wire main_cfg_trigger_qual_level,

    input wire main_cfg_stop_enable,
    input wire [2:0] main_cfg_stop_pin,
    input wire main_cfg_stop_rising,
    input wire main_cfg_stop_qual_enable,
    input wire [2:0] main_cfg_stop_qual_pin,
    input wire main_cfg_stop_qual_level,

    input wire main_cfg_external_clock,
    input wire [2:0] main_cfg_clock_pin,
    input wire main_cfg_clock_rising,

    input wire [15:0] main_cfg_first_delay,
    input wire [15:0] main_cfg_sample_period,
    input wire [15:0] main_cfg_sample_count,
    input wire [4:0] main_cfg_word_width,
    input wire main_cfg_msb_first,

    output wire main_sample_busy,
    output wire main_sample_done,
    output wire main_sample_overflow,
    output wire main_sample_error,

    output wire main_rx_valid,
    input wire main_rx_ready,
    output wire [15:0] main_rx_data,
    output wire [4:0] main_rx_bits,
    output wire [COUNT_WIDTH-1:0] main_rx_level,

    // =================================================
    // HELPER PROCESSOR REQUEST INTERFACE
    // =================================================

    input wire helper_sample_req,
    output wire helper_sample_ready,
    output wire helper_sample_accept,

    input wire helper_sample_stop,

    input wire helper_cfg_raw_mode,
    input wire [7:0] helper_cfg_capture_mask,
    input wire [2:0] helper_cfg_data_pin,

    input wire helper_cfg_trigger_enable,
    input wire [2:0] helper_cfg_trigger_pin,
    input wire helper_cfg_trigger_rising,
    input wire helper_cfg_trigger_qual_enable,
    input wire [2:0] helper_cfg_trigger_qual_pin,
    input wire helper_cfg_trigger_qual_level,

    input wire helper_cfg_stop_enable,
    input wire [2:0] helper_cfg_stop_pin,
    input wire helper_cfg_stop_rising,
    input wire helper_cfg_stop_qual_enable,
    input wire [2:0] helper_cfg_stop_qual_pin,
    input wire helper_cfg_stop_qual_level,

    input wire helper_cfg_external_clock,
    input wire [2:0] helper_cfg_clock_pin,
    input wire helper_cfg_clock_rising,

    input wire [15:0] helper_cfg_first_delay,
    input wire [15:0] helper_cfg_sample_period,
    input wire [15:0] helper_cfg_sample_count,
    input wire [4:0] helper_cfg_word_width,
    input wire helper_cfg_msb_first,

    output wire helper_sample_busy,
    output wire helper_sample_done,
    output wire helper_sample_overflow,
    output wire helper_sample_error,

    output wire helper_rx_valid,
    input wire helper_rx_ready,
    output wire [15:0] helper_rx_data,
    output wire [4:0] helper_rx_bits,
    output wire [COUNT_WIDTH-1:0] helper_rx_level
);

    // =================================================
    // OWNER ENCODING
    // =================================================

    localparam OWNER_NONE   = 2'b00;
    localparam OWNER_MAIN   = 2'b01;
    localparam OWNER_HELPER = 2'b10;

    reg [1:0] owner;
    reg owner_valid;

    // =================================================
    // ARBITER FSM
    // =================================================

    localparam ST_IDLE   = 3'd0;
    localparam ST_CONFIG = 3'd1;
    localparam ST_START  = 3'd2;
    localparam ST_ACTIVE = 3'd3;
    localparam ST_DRAIN  = 3'd4;

    reg [2:0] state;

    // Require two consecutive empty observations after done.
    // This accounts for the sampling engine's registered fifo_push.
    reg drain_empty_seen;

    // =================================================
    // ENGINE INTERFACE
    // =================================================

    reg engine_cfg_valid;
    wire engine_cfg_ready;

    reg engine_start;
    reg engine_stop;

    wire engine_busy;
    wire engine_done;
    wire engine_overflow;
    wire engine_error;

    wire engine_rx_valid;
    wire engine_rx_ready;
    wire [15:0] engine_rx_data;
    wire [4:0] engine_rx_bits;
    wire [COUNT_WIDTH-1:0] engine_rx_level;

    // =================================================
    // LATCHED CONFIGURATION
    // =================================================

    reg cfg_raw_mode_r;
    reg [7:0] cfg_capture_mask_r;
    reg [2:0] cfg_data_pin_r;

    reg cfg_trigger_enable_r;
    reg [2:0] cfg_trigger_pin_r;
    reg cfg_trigger_rising_r;
    reg cfg_trigger_qual_enable_r;
    reg [2:0] cfg_trigger_qual_pin_r;
    reg cfg_trigger_qual_level_r;

    reg cfg_stop_enable_r;
    reg [2:0] cfg_stop_pin_r;
    reg cfg_stop_rising_r;
    reg cfg_stop_qual_enable_r;
    reg [2:0] cfg_stop_qual_pin_r;
    reg cfg_stop_qual_level_r;

    reg cfg_external_clock_r;
    reg [2:0] cfg_clock_pin_r;
    reg cfg_clock_rising_r;

    reg [15:0] cfg_first_delay_r;
    reg [15:0] cfg_sample_period_r;
    reg [15:0] cfg_sample_count_r;
    reg [4:0] cfg_word_width_r;
    reg cfg_msb_first_r;

    // =================================================
    // PROCESSOR-SIDE REQUEST HANDSHAKES
    // =================================================

    wire resource_available;

    assign resource_available =
        (state == ST_IDLE) &&
        !owner_valid &&
        engine_cfg_ready &&
        (engine_rx_level == 0);

    // Main processor has priority.
    assign main_sample_ready = resource_available;

    assign helper_sample_ready =
        resource_available && !main_sample_req;

    assign main_sample_accept =
        main_sample_req && main_sample_ready;

    assign helper_sample_accept =
        helper_sample_req && helper_sample_ready;

    // =================================================
    // CONFIGURATION LATCHING
    // =================================================

    always @(posedge clk) begin
        if (reset) begin

            cfg_raw_mode_r <= 1'b0;
            cfg_capture_mask_r <= 8'b0;
            cfg_data_pin_r <= 3'b0;

            cfg_trigger_enable_r <= 1'b0;
            cfg_trigger_pin_r <= 3'b0;
            cfg_trigger_rising_r <= 1'b0;
            cfg_trigger_qual_enable_r <= 1'b0;
            cfg_trigger_qual_pin_r <= 3'b0;
            cfg_trigger_qual_level_r <= 1'b0;

            cfg_stop_enable_r <= 1'b0;
            cfg_stop_pin_r <= 3'b0;
            cfg_stop_rising_r <= 1'b0;
            cfg_stop_qual_enable_r <= 1'b0;
            cfg_stop_qual_pin_r <= 3'b0;
            cfg_stop_qual_level_r <= 1'b0;

            cfg_external_clock_r <= 1'b0;
            cfg_clock_pin_r <= 3'b0;
            cfg_clock_rising_r <= 1'b0;

            cfg_first_delay_r <= 16'b0;
            cfg_sample_period_r <= 16'd1;
            cfg_sample_count_r <= 16'b0;
            cfg_word_width_r <= 5'd8;
            cfg_msb_first_r <= 1'b0;

        end else begin

            if (main_sample_accept) begin

                cfg_raw_mode_r <= main_cfg_raw_mode;
                cfg_capture_mask_r <= main_cfg_capture_mask;
                cfg_data_pin_r <= main_cfg_data_pin;

                cfg_trigger_enable_r <= main_cfg_trigger_enable;
                cfg_trigger_pin_r <= main_cfg_trigger_pin;
                cfg_trigger_rising_r <= main_cfg_trigger_rising;
                cfg_trigger_qual_enable_r <= main_cfg_trigger_qual_enable;
                cfg_trigger_qual_pin_r <= main_cfg_trigger_qual_pin;
                cfg_trigger_qual_level_r <= main_cfg_trigger_qual_level;

                cfg_stop_enable_r <= main_cfg_stop_enable;
                cfg_stop_pin_r <= main_cfg_stop_pin;
                cfg_stop_rising_r <= main_cfg_stop_rising;
                cfg_stop_qual_enable_r <= main_cfg_stop_qual_enable;
                cfg_stop_qual_pin_r <= main_cfg_stop_qual_pin;
                cfg_stop_qual_level_r <= main_cfg_stop_qual_level;

                cfg_external_clock_r <= main_cfg_external_clock;
                cfg_clock_pin_r <= main_cfg_clock_pin;
                cfg_clock_rising_r <= main_cfg_clock_rising;

                cfg_first_delay_r <= main_cfg_first_delay;
                cfg_sample_period_r <= main_cfg_sample_period;
                cfg_sample_count_r <= main_cfg_sample_count;
                cfg_word_width_r <= main_cfg_word_width;
                cfg_msb_first_r <= main_cfg_msb_first;

            end else if (helper_sample_accept) begin

                cfg_raw_mode_r <= helper_cfg_raw_mode;
                cfg_capture_mask_r <= helper_cfg_capture_mask;
                cfg_data_pin_r <= helper_cfg_data_pin;

                cfg_trigger_enable_r <= helper_cfg_trigger_enable;
                cfg_trigger_pin_r <= helper_cfg_trigger_pin;
                cfg_trigger_rising_r <= helper_cfg_trigger_rising;
                cfg_trigger_qual_enable_r <= helper_cfg_trigger_qual_enable;
                cfg_trigger_qual_pin_r <= helper_cfg_trigger_qual_pin;
                cfg_trigger_qual_level_r <= helper_cfg_trigger_qual_level;

                cfg_stop_enable_r <= helper_cfg_stop_enable;
                cfg_stop_pin_r <= helper_cfg_stop_pin;
                cfg_stop_rising_r <= helper_cfg_stop_rising;
                cfg_stop_qual_enable_r <= helper_cfg_stop_qual_enable;
                cfg_stop_qual_pin_r <= helper_cfg_stop_qual_pin;
                cfg_stop_qual_level_r <= helper_cfg_stop_qual_level;

                cfg_external_clock_r <= helper_cfg_external_clock;
                cfg_clock_pin_r <= helper_cfg_clock_pin;
                cfg_clock_rising_r <= helper_cfg_clock_rising;

                cfg_first_delay_r <= helper_cfg_first_delay;
                cfg_sample_period_r <= helper_cfg_sample_period;
                cfg_sample_count_r <= helper_cfg_sample_count;
                cfg_word_width_r <= helper_cfg_word_width;
                cfg_msb_first_r <= helper_cfg_msb_first;

            end
        end
    end

    // =================================================
    // ENGINE CONTROL AND OWNERSHIP FSM
    // =================================================

    always @(*) begin
        engine_cfg_valid = 1'b0;
        engine_start = 1'b0;
        engine_stop = 1'b0;

        if (state == ST_CONFIG)
            engine_cfg_valid = 1'b1;

        if (state == ST_START)
            engine_start = 1'b1;

        if (owner_valid && owner == OWNER_MAIN)
            engine_stop = main_sample_stop;
        else if (owner_valid && owner == OWNER_HELPER)
            engine_stop = helper_sample_stop;
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= ST_IDLE;
            owner <= OWNER_NONE;
            owner_valid <= 1'b0;
            drain_empty_seen <= 1'b0;
        end else begin

            case (state)

                // -------------------------------------
                // IDLE: accept one processor request
                // -------------------------------------

                ST_IDLE: begin
                    drain_empty_seen <= 1'b0;

                    if (main_sample_accept) begin
                        owner <= OWNER_MAIN;
                        owner_valid <= 1'b1;
                        state <= ST_CONFIG;
                    end else if (helper_sample_accept) begin
                        owner <= OWNER_HELPER;
                        owner_valid <= 1'b1;
                        state <= ST_CONFIG;
                    end
                end

                // -------------------------------------
                // CONFIG: write engine configuration
                // -------------------------------------

                ST_CONFIG: begin
                    if (engine_cfg_valid && engine_cfg_ready)
                        state <= ST_START;
                end

                // -------------------------------------
                // START: pulse start after config latch
                // -------------------------------------

                ST_START: begin
                    state <= ST_ACTIVE;
                end

                // -------------------------------------
                // ACTIVE: wait for capture completion
                // -------------------------------------

                ST_ACTIVE: begin
                    if (engine_done) begin
                        state <= ST_DRAIN;
                        drain_empty_seen <= 1'b0;
                    end
                end

                // -------------------------------------
                // DRAIN: retain owner until FIFO empty
                // for two consecutive observations.
                // -------------------------------------

                ST_DRAIN: begin
                    if (engine_rx_level == 0) begin
                        if (drain_empty_seen) begin
                            state <= ST_IDLE;
                            owner <= OWNER_NONE;
                            owner_valid <= 1'b0;
                            drain_empty_seen <= 1'b0;
                        end else begin
                            drain_empty_seen <= 1'b1;
                        end
                    end else begin
                        drain_empty_seen <= 1'b0;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                    owner <= OWNER_NONE;
                    owner_valid <= 1'b0;
                    drain_empty_seen <= 1'b0;
                end

            endcase
        end
    end

    // =================================================
    // SAMPLING ENGINE
    // =================================================

    sampling_engine #(
        .FIFO_DEPTH(FIFO_DEPTH),
        .PTR_WIDTH(PTR_WIDTH),
        .COUNT_WIDTH(COUNT_WIDTH)
    ) u_sampling_engine (
        .clk(clk),
        .reset(reset),

        .pin_sampled(pin_sampled),

        .cfg_valid(engine_cfg_valid),
        .cfg_ready(engine_cfg_ready),

        .cfg_raw_mode(cfg_raw_mode_r),
        .cfg_capture_mask(cfg_capture_mask_r),
        .cfg_data_pin(cfg_data_pin_r),

        .cfg_trigger_enable(cfg_trigger_enable_r),
        .cfg_trigger_pin(cfg_trigger_pin_r),
        .cfg_trigger_rising(cfg_trigger_rising_r),
        .cfg_trigger_qual_enable(cfg_trigger_qual_enable_r),
        .cfg_trigger_qual_pin(cfg_trigger_qual_pin_r),
        .cfg_trigger_qual_level(cfg_trigger_qual_level_r),

        .cfg_stop_enable(cfg_stop_enable_r),
        .cfg_stop_pin(cfg_stop_pin_r),
        .cfg_stop_rising(cfg_stop_rising_r),
        .cfg_stop_qual_enable(cfg_stop_qual_enable_r),
        .cfg_stop_qual_pin(cfg_stop_qual_pin_r),
        .cfg_stop_qual_level(cfg_stop_qual_level_r),

        .cfg_external_clock(cfg_external_clock_r),
        .cfg_clock_pin(cfg_clock_pin_r),
        .cfg_clock_rising(cfg_clock_rising_r),

        .cfg_first_delay(cfg_first_delay_r),
        .cfg_sample_period(cfg_sample_period_r),
        .cfg_sample_count(cfg_sample_count_r),
        .cfg_word_width(cfg_word_width_r),
        .cfg_msb_first(cfg_msb_first_r),

        .start(engine_start),
        .stop(engine_stop),

        .busy(engine_busy),
        .done(engine_done),
        .overflow(engine_overflow),
        .error(engine_error),

        .rx_valid(engine_rx_valid),
        .rx_ready(engine_rx_ready),
        .rx_data(engine_rx_data),
        .rx_bits(engine_rx_bits),
        .rx_level(engine_rx_level)
    );

    // =================================================
    // RX FIFO ROUTING
    // Only the current owner can see or consume data.
    // =================================================

    assign main_rx_valid =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_rx_valid;

    assign main_rx_data =
        (owner_valid && owner == OWNER_MAIN)
        ? engine_rx_data : 16'b0;

    assign main_rx_bits =
        (owner_valid && owner == OWNER_MAIN)
        ? engine_rx_bits : 5'b0;

    assign main_rx_level =
        (owner_valid && owner == OWNER_MAIN)
        ? engine_rx_level : {COUNT_WIDTH{1'b0}};


    assign helper_rx_valid =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_rx_valid;

    assign helper_rx_data =
        (owner_valid && owner == OWNER_HELPER)
        ? engine_rx_data : 16'b0;

    assign helper_rx_bits =
        (owner_valid && owner == OWNER_HELPER)
        ? engine_rx_bits : 5'b0;

    assign helper_rx_level =
        (owner_valid && owner == OWNER_HELPER)
        ? engine_rx_level : {COUNT_WIDTH{1'b0}};

    assign engine_rx_ready =
        (owner_valid && owner == OWNER_MAIN)
        ? main_rx_ready :
        (owner_valid && owner == OWNER_HELPER)
        ? helper_rx_ready :
        1'b0;

    // =================================================
    // STATUS ROUTING
    // =================================================

    assign main_sample_busy =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_busy;

    assign main_sample_done =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_done;

    assign main_sample_overflow =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_overflow;

    assign main_sample_error =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        engine_error;


    assign helper_sample_busy =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_busy;

    assign helper_sample_done =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_done;

    assign helper_sample_overflow =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_overflow;

    assign helper_sample_error =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        engine_error;

endmodule
