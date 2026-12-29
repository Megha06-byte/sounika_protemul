`default_nettype none

module sampling_engine #(
    parameter FIFO_DEPTH  = 16,
    parameter PTR_WIDTH   = 4,
    parameter COUNT_WIDTH = 5
) (
    // ========================================================
    // 1. CLOCK AND INPUTS
    // ========================================================
    input  wire        clk,
    input  wire        reset,
    input  wire [7:0]  pin_sampled,


    // ========================================================
    // 2. CONFIGURATION INTERFACE
    // ========================================================
    input  wire        cfg_valid,
    output wire        cfg_ready,

    input  wire        cfg_raw_mode,
    input  wire [7:0]  cfg_capture_mask,
    input  wire [2:0]  cfg_data_pin,

    input  wire        cfg_trigger_enable,
    input  wire [2:0]  cfg_trigger_pin,
    input  wire        cfg_trigger_rising,
    input  wire        cfg_trigger_qual_enable,
    input  wire [2:0]  cfg_trigger_qual_pin,
    input  wire        cfg_trigger_qual_level,

    input  wire        cfg_stop_enable,
    input  wire [2:0]  cfg_stop_pin,
    input  wire        cfg_stop_rising,
    input  wire        cfg_stop_qual_enable,
    input  wire [2:0]  cfg_stop_qual_pin,
    input  wire        cfg_stop_qual_level,

    input  wire        cfg_external_clock,
    input  wire [2:0]  cfg_clock_pin,
    input  wire        cfg_clock_rising,

    input  wire [15:0] cfg_first_delay,
    input  wire [15:0] cfg_sample_period,
    input  wire [15:0] cfg_sample_count,

    input  wire [4:0]  cfg_word_width,
    input  wire        cfg_msb_first,

    // ========================================================
    // 3. CONTROL INTERFACE
    // ========================================================
    input  wire        start,
    input  wire        stop,

    output wire        start_ready,
    output wire        start_accept,

    // ========================================================
    // 4. STATUS
    // ========================================================
    output reg         busy,
    output reg         done,
    output reg         overflow,
    output reg         error,

    // ========================================================
    // 5. RX FIFO INTERFACE
    // ========================================================
    output wire        rx_valid,
    input  wire        rx_ready,

    output wire [15:0] rx_data,
    output wire [4:0]  rx_bits,

    output wire [COUNT_WIDTH-1:0] rx_level
);

 // ========================================================
    // SECTION 1: STATE MACHINE
    // ========================================================

    localparam [2:0] ST_IDLE        = 3'd0;
    localparam [2:0] ST_WAIT_TRIG   = 3'd1;
    localparam [2:0] ST_FIRST_DELAY = 3'd2;
    localparam [2:0] ST_FIRST       = 3'd3;
    localparam [2:0] ST_CAPTURE     = 3'd4;

    reg [2:0] state;

    assign cfg_ready = (state == ST_IDLE) && !busy;

    // Do not start in the same cycle as configuration.
    // Configuration registers update at the clock edge.
    assign start_ready  = cfg_ready && !cfg_valid;
    assign start_accept = start && start_ready;


    // ========================================================
    // SECTION 2: CONFIGURATION REGISTERS
    // ========================================================

    reg        raw_mode_r;
    reg [7:0]  capture_mask_r;
    reg [2:0]  data_pin_r;

    reg        trigger_enable_r;
    reg [2:0]  trigger_pin_r;
    reg        trigger_rising_r;
    reg        trigger_qual_enable_r;
    reg [2:0]  trigger_qual_pin_r;
    reg        trigger_qual_level_r;

    reg        stop_enable_r;
    reg [2:0]  stop_pin_r;
    reg        stop_rising_r;
    reg        stop_qual_enable_r;
    reg [2:0]  stop_qual_pin_r;
    reg        stop_qual_level_r;

    reg        external_clock_r;
    reg [2:0]  clock_pin_r;
    reg        clock_rising_r;

    reg [15:0] first_delay_r;
    reg [15:0] sample_period_r;
    reg [15:0] sample_count_r;

    reg [4:0]  word_width_r;
    reg        msb_first_r;


    // ========================================================
    // SECTION 3: GPIO EDGE DETECTION
    // ========================================================

    reg [7:0] pin_previous;
    reg       pin_history_valid;

    wire trigger_edge;
    wire stop_edge;
    wire sample_clock_edge;

    wire trigger_event;
    wire stop_event;
    wire external_sample_event;

    assign trigger_edge =
        pin_history_valid &&
        (trigger_rising_r
            ? (~pin_previous[trigger_pin_r] &
                pin_sampled[trigger_pin_r])
            : ( pin_previous[trigger_pin_r] &
               ~pin_sampled[trigger_pin_r]));

    assign stop_edge =
        pin_history_valid &&
        (stop_rising_r
            ? (~pin_previous[stop_pin_r] &
                pin_sampled[stop_pin_r])
            : ( pin_previous[stop_pin_r] &
               ~pin_sampled[stop_pin_r]));

    assign sample_clock_edge =
        pin_history_valid &&
        (clock_rising_r
            ? (~pin_previous[clock_pin_r] &
                pin_sampled[clock_pin_r])
            : ( pin_previous[clock_pin_r] &
               ~pin_sampled[clock_pin_r]));

    assign trigger_event =
        trigger_enable_r &&
        trigger_edge &&
        (!trigger_qual_enable_r ||
         (pin_sampled[trigger_qual_pin_r] ==
          trigger_qual_level_r));

    assign stop_event =
        stop_enable_r &&
        stop_edge &&
        (!stop_qual_enable_r ||
         (pin_sampled[stop_qual_pin_r] ==
          stop_qual_level_r));

    assign external_sample_event =
        external_clock_r && sample_clock_edge;

    // Maintain previous GPIO values for edge detection.
    always @(posedge clk) begin
        if (reset) begin
            pin_previous     <= 8'd0;
            pin_history_valid <= 1'b0;
        end
        else begin
            pin_previous      <= pin_sampled;
            pin_history_valid <= 1'b1;
        end
    end


    // ========================================================
    // SECTION 4: RX FIFO STORAGE
    //
    // Entry format:
    // {valid_bits[4:0], data[15:0]}
    //
    // Default capacity:
    // 16 entries x 21 bits = 336 bits
    // ========================================================

    reg [20:0] fifo_mem [0:FIFO_DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;

    reg [COUNT_WIDTH-1:0] fifo_count;

    wire fifo_push;
    wire fifo_pop;
    wire fifo_space;

    wire [20:0] fifo_push_entry;

    localparam [PTR_WIDTH-1:0] FIFO_LAST_PTR =
        FIFO_DEPTH - 1;

    // Advance pointer and wrap at FIFO_DEPTH - 1.
    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == FIFO_LAST_PTR)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = ptr + 1'b1;
        end
    endfunction

    // FIFO consumer interface.
    assign rx_valid = (fifo_count != 0);

    assign rx_data = fifo_mem[rd_ptr][15:0];
    assign rx_bits = fifo_mem[rd_ptr][20:16];

    assign rx_level = fifo_count;

    assign fifo_pop = rx_valid && rx_ready;

    // A full FIFO can still accept a write if a read
    // happens during the same clock cycle.
    assign fifo_space =
        (fifo_count < FIFO_DEPTH) || fifo_pop;


    // ========================================================
    // SECTION 5: SAMPLING DATAPATH
    // ========================================================

    reg [15:0] shift_reg;
    reg [4:0]  bit_count;

    reg [15:0] samples_remaining;
    reg [15:0] timer_count;

    wire sample_event;
    wire final_sample;

    wire [15:0] sample_value;
    wire [15:0] next_shift_value;

    wire word_complete;
    wire capture_needs_fifo;

    wire [4:0] captured_bits;

    // Sampling occurs only in the capture states.
    assign sample_event =
        busy &&
        ((state == ST_FIRST) || (state == ST_CAPTURE)) &&
        (external_clock_r
            ? external_sample_event
            : (timer_count <= 16'd1));

    // A sample_count of zero means unlimited capture.
    assign final_sample =
        (samples_remaining != 0) &&
        (samples_remaining <= 16'd1);

    // Select raw GPIO snapshot or serial data bit.
    assign sample_value =
        raw_mode_r
            ? {8'd0, (pin_sampled & capture_mask_r)}
            : {15'd0, pin_sampled[data_pin_r]};

    // Assemble serial data.
    assign next_shift_value =
        msb_first_r
            ? {shift_reg[14:0], sample_value[0]}
            : shift_reg | (sample_value[0]
                ? (16'h0001 << bit_count[3:0])
                : 16'h0000);

    // Check whether this sample completes a serial word.
    assign word_complete =
        (bit_count >= (word_width_r - 1'b1));

    // A FIFO entry is needed for:
    // 1. Every raw-mode sample.
    // 2. Every completed serial word.
    // 3. A final partial serial word.
    assign capture_needs_fifo =
        raw_mode_r || word_complete || final_sample;

    // Number of valid bits in the entry being captured.
    assign captured_bits =
        raw_mode_r
            ? 5'd8
            : (word_complete
                ? word_width_r
                : (bit_count + 1'b1));


    // ========================================================
    // SECTION 6: FIFO WRITE HANDSHAKE
    //
    // IMPORTANT:
    // fifo_push is combinational.
    // The FIFO writes on the SAME clock edge as the capture.
    // There is no extra registered push cycle.
    // ========================================================

    assign fifo_push =
        sample_event &&
        capture_needs_fifo &&
        fifo_space &&
        !stop_event;

    assign fifo_push_entry =
        {captured_bits,
         raw_mode_r ? sample_value : next_shift_value};

    // This detects an attempted capture when the FIFO cannot
    // accept the completed sample/word.
    wire fifo_overflow_event;

    assign fifo_overflow_event =
        sample_event &&
        capture_needs_fifo &&
        !fifo_space &&
        !stop_event;


    // ========================================================
    // SECTION 7: CONFIGURATION VALIDATION
    // ========================================================

    wire cfg_invalid;

    assign cfg_invalid =
        (!cfg_raw_mode &&
         ((cfg_word_width == 0) ||
          (cfg_word_width > 16))) ||

        (!cfg_external_clock &&
         (cfg_sample_period == 0));


    // ========================================================
    // SECTION 8: MAIN CONTROL FSM
    // ========================================================

    integer i;

    always @(posedge clk) begin

        if (reset) begin

            // ------------------------------------------------
            // FSM AND STATUS
            // ------------------------------------------------

            state    <= ST_IDLE;
            busy     <= 1'b0;
            done     <= 1'b0;
            overflow <= 1'b0;
            error    <= 1'b0;

            // ------------------------------------------------
            // CONFIGURATION
            // ------------------------------------------------

            raw_mode_r       <= 1'b0;
            capture_mask_r   <= 8'd0;
            data_pin_r       <= 3'd0;

            trigger_enable_r     <= 1'b0;
            trigger_pin_r        <= 3'd0;
            trigger_rising_r     <= 1'b0;
            trigger_qual_enable_r <= 1'b0;
            trigger_qual_pin_r   <= 3'd0;
            trigger_qual_level_r <= 1'b0;

            stop_enable_r      <= 1'b0;
            stop_pin_r         <= 3'd0;
            stop_rising_r      <= 1'b0;
            stop_qual_enable_r <= 1'b0;
            stop_qual_pin_r    <= 3'd0;
            stop_qual_level_r  <= 1'b0;

            external_clock_r <= 1'b0;
            clock_pin_r      <= 3'd0;
            clock_rising_r   <= 1'b0;

            first_delay_r  <= 16'd0;
            sample_period_r <= 16'd1;
            sample_count_r <= 16'd0;

            word_width_r <= 5'd8;
            msb_first_r  <= 1'b0;

            // ------------------------------------------------
            // SAMPLING DATAPATH
            // ------------------------------------------------

            shift_reg        <= 16'd0;
            bit_count        <= 5'd0;
            samples_remaining <= 16'd0;
            timer_count      <= 16'd0;

            // ------------------------------------------------
            // FIFO
            // ------------------------------------------------

            wr_ptr     <= {PTR_WIDTH{1'b0}};
            rd_ptr     <= {PTR_WIDTH{1'b0}};
            fifo_count <= {COUNT_WIDTH{1'b0}};

            for (i = 0; i < FIFO_DEPTH; i = i + 1)
                fifo_mem[i] <= 21'd0;

        end

        else begin

            // =================================================
            // 8A. DEFAULT PULSE SIGNALS
            // =================================================

            done <= 1'b0;


            // =================================================
            // 8B. FIFO READ OPERATION
            // =================================================

            if (fifo_pop)
                rd_ptr <= ptr_next(rd_ptr);


            // =================================================
            // 8C. FIFO WRITE OPERATION
            // =================================================

            if (fifo_push) begin
                fifo_mem[wr_ptr] <= fifo_push_entry;
                wr_ptr <= ptr_next(wr_ptr);
            end


            // =================================================
            // 8D. FIFO OCCUPANCY UPDATE
            //
            // Handles simultaneous read and write correctly.
            // =================================================

            case ({fifo_push, fifo_pop})

                2'b10:
                    fifo_count <= fifo_count + 1'b1;

                2'b01:
                    fifo_count <= fifo_count - 1'b1;

                default:
                    fifo_count <= fifo_count;

            endcase


            // =================================================
            // 8E. CONFIGURATION ACCEPTANCE
            // =================================================

            if (cfg_valid && cfg_ready) begin

                if (cfg_invalid) begin

                    error <= 1'b1;

                end

                else begin

                    error <= 1'b0;

                    raw_mode_r     <= cfg_raw_mode;
                    capture_mask_r <= cfg_capture_mask;
                    data_pin_r     <= cfg_data_pin;

                    trigger_enable_r      <= cfg_trigger_enable;
                    trigger_pin_r         <= cfg_trigger_pin;
                    trigger_rising_r      <= cfg_trigger_rising;
                    trigger_qual_enable_r <= cfg_trigger_qual_enable;
                    trigger_qual_pin_r   <= cfg_trigger_qual_pin;
                    trigger_qual_level_r <= cfg_trigger_qual_level;

                    stop_enable_r      <= cfg_stop_enable;
                    stop_pin_r         <= cfg_stop_pin;
                    stop_rising_r      <= cfg_stop_rising;
                    stop_qual_enable_r <= cfg_stop_qual_enable;
                    stop_qual_pin_r    <= cfg_stop_qual_pin;
                    stop_qual_level_r  <= cfg_stop_qual_level;

                    external_clock_r <= cfg_external_clock;
                    clock_pin_r      <= cfg_clock_pin;
                    clock_rising_r   <= cfg_clock_rising;

                    first_delay_r   <= cfg_first_delay;
                    sample_period_r <= cfg_sample_period;
                    sample_count_r  <= cfg_sample_count;

                    word_width_r <= cfg_word_width;
                    msb_first_r  <= cfg_msb_first;

                end
            end


            // =================================================
            // 8F. START CAPTURE
            // =================================================

            if (start_accept) begin

                if (error) begin

                    // Configuration error must be corrected
                    // before another capture can begin.
                    error <= 1'b1;
                    done  <= 1'b1;

                end

                else begin

                    busy     <= 1'b1;
                    done     <= 1'b0;
                    overflow <= 1'b0;

                    shift_reg <= 16'd0;
                    bit_count <= 5'd0;

                    samples_remaining <= sample_count_r;
                    timer_count       <= first_delay_r;

                    if (trigger_enable_r)
                        state <= ST_WAIT_TRIG;

                    else if (first_delay_r != 0)
                        state <= ST_FIRST_DELAY;

                    else
                        state <= ST_FIRST;

                end
            end


            // =================================================
            // 8G. EXPLICIT STOP
            // =================================================

            else if (stop && busy) begin

                busy  <= 1'b0;
                state <= ST_IDLE;
                done  <= 1'b1;

            end


            // =================================================
            // 8H. CAPTURE OPERATION
            // =================================================

            else if (busy) begin

                // Configured stop event has highest priority.
                if (stop_event) begin

                    busy  <= 1'b0;
                    state <= ST_IDLE;
                    done  <= 1'b1;

                end

                // -------------------------------------------------
                // FIFO OVERFLOW
                // -------------------------------------------------

                else if (fifo_overflow_event) begin

                    overflow <= 1'b1;
                    busy     <= 1'b0;
                    state    <= ST_IDLE;
                    done     <= 1'b1;

                end

                else begin

                    case (state)

                        // -----------------------------------------
                        // WAIT FOR TRIGGER
                        // -----------------------------------------

                        ST_WAIT_TRIG: begin

                            if (trigger_event) begin

                                timer_count <= first_delay_r;

                                if (first_delay_r != 0)
                                    state <= ST_FIRST_DELAY;

                                else
                                    state <= ST_FIRST;

                            end

                        end


                        // -----------------------------------------
                        // INITIAL DELAY
                        // -----------------------------------------

                        ST_FIRST_DELAY: begin

                            if (timer_count <= 16'd1) begin

                                timer_count <= 16'd0;
                                state <= ST_FIRST;

                            end

                            else begin

                                timer_count <= timer_count - 1'b1;

                            end

                        end


                        // -----------------------------------------
                        // FIRST SAMPLE / CONTINUOUS CAPTURE
                        // -----------------------------------------

                        ST_FIRST, ST_CAPTURE: begin

                            // Internal-clock countdown.
                            if (!external_clock_r &&
                                !sample_event) begin

                                if (timer_count > 16'd1)
                                    timer_count <= timer_count - 1'b1;

                            end


                            // -------------------------------------
                            // SAMPLE EVENT
                            // -------------------------------------

                            if (sample_event) begin

                                // ---------------------------------
                                // RAW MODE
                                // ---------------------------------

                                if (raw_mode_r) begin

                                    // FIFO entry is written directly
                                    // through fifo_push.
                                    shift_reg <= 16'd0;
                                    bit_count <= 5'd0;

                                end

                                // ---------------------------------
                                // SERIAL MODE
                                // ---------------------------------

                                else begin

                                    if (word_complete || final_sample) begin

                                        // Complete or partial word has
                                        // been pushed into the FIFO.
                                        shift_reg <= 16'd0;
                                        bit_count <= 5'd0;

                                    end

                                    else begin

                                        shift_reg <= next_shift_value;
                                        bit_count <= bit_count + 1'b1;

                                    end

                                end


                                // ---------------------------------
                                // RELOAD INTERNAL SAMPLE TIMER
                                // ---------------------------------

                                if (!external_clock_r)
                                    timer_count <= sample_period_r;


                                // ---------------------------------
                                // SAMPLE COUNT
                                //
                                // Zero = unlimited capture.
                                // Nonzero = number of sample events.
                                // ---------------------------------

                                if (final_sample) begin

                                    samples_remaining <= 16'd0;
                                    busy  <= 1'b0;
                                    state <= ST_IDLE;
                                    done  <= 1'b1;

                                end

                                else begin

                                    if (samples_remaining != 0)
                                        samples_remaining <=
                                            samples_remaining - 1'b1;

                                    state <= ST_CAPTURE;

                                end

                            end

                        end


                        // -----------------------------------------
                        // INVALID STATE RECOVERY
                        // -----------------------------------------

                        default: begin

                            busy  <= 1'b0;
                            state <= ST_IDLE;
                            error <= 1'b1;
                            done  <= 1'b1;

                        end

                    endcase

                end

            end

        end

    end

endmodule

`default_nettype wire


