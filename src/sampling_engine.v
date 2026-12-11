// -----------------------------------------------------------------------------
// Programmable, protocol-agnostic GPIO sampling engine
//
// Intended use:
//   UART RX : trigger on RX falling edge; internal timer; first_delay = half
//             bit period; sample_count = 10; word_width = 10; LSB first.
//             The returned word contains start, 8 data, and stop samples.
//   SPI RX  : trigger on CS assertion; external SCLK edge; sample_count = 8
//             (or 0 for continuous); word_width = 8; stop on CS deassertion.
//   I2C RX  : trigger on SDA falling while SCL is high; external SCL rising
//             edge; sample_count = 0; word_width = 9 to retain each 8-bit byte
//             plus its ninth ACK/NACK bit; stop on SDA rising while SCL high.
//
// IMPORTANT:
//   pin_sampled MUST be the already-synchronised GPIO vector from pin_controller.
//   This module deliberately does not add a second synchroniser and does not
//   use external pins as clocks. All state is clocked by clk.
//
// Configuration is written through cfg_valid/cfg_ready. start arms a capture.
// FIFO output is a standard ready/valid interface. A FIFO word is either a
// packed serial word (1..16 bits) or one raw 8-bit GPIO sample.
// Verilog-2001 compatible.
// -----------------------------------------------------------------------------
module sampling_engine #(
    parameter FIFO_DEPTH  = 16,
    parameter PTR_WIDTH   = 4,
    parameter COUNT_WIDTH = 5
) (
    input  wire        clk,
    input  wire        reset,

    // Already synchronised pin vector from pin_controller.
    input  wire [7:0]  pin_sampled,

    // Configuration handshake. Configuration is accepted only while idle.
    input  wire        cfg_valid,
    output wire        cfg_ready,
    input  wire        cfg_raw_mode,          // 0: serial bit capture; 1: raw vector capture
    input  wire [7:0]  cfg_capture_mask,      // raw mode: selected pin vector
    input  wire [2:0]  cfg_data_pin,          // serial mode: selected input bit

    // Generic start trigger: selected edge, optionally qualified by a pin level.
    input  wire        cfg_trigger_enable,
    input  wire [2:0]  cfg_trigger_pin,
    input  wire        cfg_trigger_rising,    // 1: rising, 0: falling
    input  wire        cfg_trigger_qual_enable,
    input  wire [2:0]  cfg_trigger_qual_pin,
    input  wire        cfg_trigger_qual_level,

    // Generic stop trigger. Can be used for CS deassertion or I2C STOP.
    input  wire        cfg_stop_enable,
    input  wire [2:0]  cfg_stop_pin,
    input  wire        cfg_stop_rising,
    input  wire        cfg_stop_qual_enable,
    input  wire [2:0]  cfg_stop_qual_pin,
    input  wire        cfg_stop_qual_level,

    // Sampling event source: 0 = internal timer, 1 = external pin edge.
    input  wire        cfg_external_clock,
    input  wire [2:0]  cfg_clock_pin,
    input  wire        cfg_clock_rising,

    // Internal timer parameters, in clk cycles.
    // first_delay is measured from the accepted trigger to sample #1.
    // sample_period is the interval between subsequent samples.
    input  wire [15:0] cfg_first_delay,
    input  wire [15:0] cfg_sample_period,

    // Capture parameters.
    // sample_count=0 means continuous until stop or explicit SAMPLE_STOP.
    input  wire [15:0] cfg_sample_count,
    input  wire [4:0]  cfg_word_width,         // serial mode: 1..16
    input  wire        cfg_msb_first,

    // Control interface.
    input  wire        start,
    input  wire        stop,

    // Status.
    output reg         busy,
    output reg         done,                  // sticky completion flag; cleared on next start
    output reg         overflow,              // sticky until next start/reset
    output reg         error,                 // sticky until next start/reset

    // RX FIFO consumer interface.
    output wire        rx_valid,
    input  wire        rx_ready,
    output wire [15:0] rx_data,
    output wire [4:0]  rx_bits,
    output wire [COUNT_WIDTH-1:0] rx_level
);

    localparam ST_IDLE       = 2'd0;
    localparam ST_WAIT_TRIG  = 2'd1;
    localparam ST_FIRST      = 2'd2;
    localparam ST_CAPTURE    = 2'd3;

    reg [1:0] state;

    // Latched configuration.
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

    reg [7:0] pin_previous;
    wire trigger_edge;
    wire stop_edge;
    wire sample_clock_edge;
    wire trigger_event;
    wire stop_event;
    wire external_sample_event;

    assign trigger_edge = trigger_rising_r
                        ? (~pin_previous[trigger_pin_r] & pin_sampled[trigger_pin_r])
                        : ( pin_previous[trigger_pin_r] & ~pin_sampled[trigger_pin_r]);

    assign stop_edge = stop_rising_r
                     ? (~pin_previous[stop_pin_r] & pin_sampled[stop_pin_r])
                     : ( pin_previous[stop_pin_r] & ~pin_sampled[stop_pin_r]);

    assign sample_clock_edge = clock_rising_r
                             ? (~pin_previous[clock_pin_r] & pin_sampled[clock_pin_r])
                             : ( pin_previous[clock_pin_r] & ~pin_sampled[clock_pin_r]);

    assign trigger_event = trigger_enable_r && trigger_edge &&
        (!trigger_qual_enable_r ||
         (pin_sampled[trigger_qual_pin_r] == trigger_qual_level_r));

    assign stop_event = stop_enable_r && stop_edge &&
        (!stop_qual_enable_r ||
         (pin_sampled[stop_qual_pin_r] == stop_qual_level_r));

    assign external_sample_event = external_clock_r && sample_clock_edge;

    // FIFO stores {valid_bits[4:0], data[15:0]}.
    reg [20:0] fifo_mem [0:FIFO_DEPTH-1];
    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] fifo_count;
    wire fifo_pop;
    reg fifo_push;
    reg [15:0] fifo_push_data;
    reg [4:0] fifo_push_bits;
    wire fifo_space;

    assign rx_valid = (fifo_count != 0);
    assign rx_data  = fifo_mem[rd_ptr][15:0];
    assign rx_bits  = fifo_mem[rd_ptr][20:16];
    assign rx_level = fifo_count;
    assign fifo_pop = rx_valid && rx_ready;
    // fifo_push is a one-cycle pending write; include it when checking capacity.
    assign fifo_space = ((fifo_count + fifo_push) < FIFO_DEPTH) || fifo_pop;
    assign cfg_ready = (state == ST_IDLE) && !busy;

    // FIFO_DEPTH must be a power of two and PTR_WIDTH its address width.
    localparam [PTR_WIDTH-1:0] FIFO_LAST_PTR = {PTR_WIDTH{1'b1}};

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] ptr;
        begin
            if (ptr == FIFO_LAST_PTR)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = ptr + 1'b1;
        end
    endfunction

    reg [15:0] shift_reg;
    reg [4:0] bit_count;
    reg [15:0] samples_remaining;
    reg [15:0] timer_count;
    reg sample_event;
    reg [15:0] shifted_value;
    reg [15:0] next_shift_value;
    reg word_complete;
    reg [15:0] sample_value;

    // Detect all input edges in the system-clock domain. pin_sampled is already
    // synchronised by pin_controller, so pin_previous is only edge history.
    always @(posedge clk) begin
        if (reset)
            pin_previous <= 8'h00;
        else
            pin_previous <= pin_sampled;
    end

    // Sampling-event generation and datapath.
    always @(*) begin
        sample_event = 1'b0;
        if (busy && (state == ST_FIRST)) begin
            if (external_clock_r)
                sample_event = external_sample_event;
            else
                sample_event = (timer_count <= 16'd1);
        end
        else if (busy && (state == ST_CAPTURE)) begin
            if (external_clock_r)
                sample_event = external_sample_event;
            else
                sample_event = (timer_count <= 16'd1);
        end

        sample_value = raw_mode_r ? ({8'd0, (pin_sampled & capture_mask_r)})
                                  : {15'd0, pin_sampled[data_pin_r]};

        // MSB-first streams shift left and append. LSB-first streams place
        // each arriving bit at its final bit position.
        next_shift_value = shift_reg;
        if (msb_first_r)
            next_shift_value = {shift_reg[14:0], sample_value[0]};
        else if (bit_count < 5'd16)
            next_shift_value[bit_count[3:0]] = sample_value[0];

        shifted_value = next_shift_value;
        word_complete = raw_mode_r || (bit_count >= (word_width_r - 1'b1));
    end

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            state <= ST_IDLE;
            busy <= 1'b0;
            done <= 1'b0;
            overflow <= 1'b0;
            error <= 1'b0;

            raw_mode_r <= 1'b0;
            capture_mask_r <= 8'h00;
            data_pin_r <= 3'd0;
            trigger_enable_r <= 1'b0;
            trigger_pin_r <= 3'd0;
            trigger_rising_r <= 1'b0;
            trigger_qual_enable_r <= 1'b0;
            trigger_qual_pin_r <= 3'd0;
            trigger_qual_level_r <= 1'b0;
            stop_enable_r <= 1'b0;
            stop_pin_r <= 3'd0;
            stop_rising_r <= 1'b0;
            stop_qual_enable_r <= 1'b0;
            stop_qual_pin_r <= 3'd0;
            stop_qual_level_r <= 1'b0;
            external_clock_r <= 1'b0;
            clock_pin_r <= 3'd0;
            clock_rising_r <= 1'b0;
            first_delay_r <= 16'd0;
            sample_period_r <= 16'd1;
            sample_count_r <= 16'd0;
            word_width_r <= 5'd8;
            msb_first_r <= 1'b0;

            shift_reg <= 16'd0;
            bit_count <= 5'd0;
            samples_remaining <= 16'd0;
            timer_count <= 16'd0;

            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            fifo_count <= {COUNT_WIDTH{1'b0}};
            fifo_push <= 1'b0;
            fifo_push_data <= 16'd0;
            fifo_push_bits <= 5'd0;
            for (i = 0; i < FIFO_DEPTH; i = i + 1)
                fifo_mem[i] <= 21'd0;
        end else begin
            fifo_push <= 1'b0;

            // FIFO consumer can drain while capture continues.
            if (fifo_pop)
                rd_ptr <= ptr_next(rd_ptr);

            // Configuration writes are accepted only while idle.
            if (cfg_valid && cfg_ready) begin
                if ((!cfg_raw_mode && ((cfg_word_width == 0) || (cfg_word_width > 16))) ||
                    (!cfg_external_clock && (cfg_sample_period == 0))) begin
                    error <= 1'b1;
                end else begin
                    error <= 1'b0;
                    raw_mode_r <= cfg_raw_mode;
                    capture_mask_r <= cfg_capture_mask;
                    data_pin_r <= cfg_data_pin;
                    trigger_enable_r <= cfg_trigger_enable;
                    trigger_pin_r <= cfg_trigger_pin;
                    trigger_rising_r <= cfg_trigger_rising;
                    trigger_qual_enable_r <= cfg_trigger_qual_enable;
                    trigger_qual_pin_r <= cfg_trigger_qual_pin;
                    trigger_qual_level_r <= cfg_trigger_qual_level;
                    stop_enable_r <= cfg_stop_enable;
                    stop_pin_r <= cfg_stop_pin;
                    stop_rising_r <= cfg_stop_rising;
                    stop_qual_enable_r <= cfg_stop_qual_enable;
                    stop_qual_pin_r <= cfg_stop_qual_pin;
                    stop_qual_level_r <= cfg_stop_qual_level;
                    external_clock_r <= cfg_external_clock;
                    clock_pin_r <= cfg_clock_pin;
                    clock_rising_r <= cfg_clock_rising;
                    first_delay_r <= cfg_first_delay;
                    sample_period_r <= cfg_sample_period;
                    sample_count_r <= cfg_sample_count;
                    word_width_r <= cfg_word_width;
                    msb_first_r <= cfg_msb_first;
                end
            end

            if (start) begin
                if (!cfg_ready || error) begin
                    error <= 1'b1;
                    done <= 1'b1;
                end else if ((!raw_mode_r && ((word_width_r == 0) || (word_width_r > 16))) ||
                             (!external_clock_r && (sample_period_r == 0))) begin
                    error <= 1'b1;
                    done <= 1'b1;
                end else begin
                    busy <= 1'b1;
                    done <= 1'b0;
                    overflow <= 1'b0;
                    error <= 1'b0;
                    shift_reg <= 16'd0;
                    bit_count <= 5'd0;
                    samples_remaining <= sample_count_r;
                    timer_count <= first_delay_r;
                    if (trigger_enable_r)
                        state <= ST_WAIT_TRIG;
                    else
                        state <= ST_FIRST;
                end
            end else if (stop && busy) begin
                busy <= 1'b0;
                state <= ST_IDLE;
                done <= 1'b1;
            end else if (busy) begin
                // A configured stop event takes priority over a sampling edge.
                if ((state != ST_WAIT_TRIG) && stop_event) begin
                    busy <= 1'b0;
                    state <= ST_IDLE;
                    done <= 1'b1;
                end else begin
                    case (state)
                        ST_WAIT_TRIG: begin
                            if (trigger_event) begin
                                timer_count <= first_delay_r;
                                state <= ST_FIRST;
                            end
                        end

                        ST_FIRST, ST_CAPTURE: begin
                            if (!external_clock_r && !sample_event) begin
                                if (timer_count > 16'd1)
                                    timer_count <= timer_count - 1'b1;
                            end

                            if (sample_event) begin
                                // A completed word (or every raw sample) needs
                                // FIFO capacity. Stop cleanly rather than
                                // silently overwriting unread data.
                                if ((raw_mode_r || word_complete) && !fifo_space) begin
                                    overflow <= 1'b1;
                                    busy <= 1'b0;
                                    state <= ST_IDLE;
                                    done <= 1'b1;
                                end else begin
                                    if (raw_mode_r) begin
                                        fifo_push <= 1'b1;
                                        fifo_push_data <= sample_value;
                                        fifo_push_bits <= 5'd8;
                                    end else begin
                                        shift_reg <= next_shift_value;
                                        if (word_complete) begin
                                            fifo_push <= 1'b1;
                                            fifo_push_data <= next_shift_value;
                                            fifo_push_bits <= word_width_r;
                                            bit_count <= 5'd0;
                                            shift_reg <= 16'd0;
                                        end else begin
                                            bit_count <= bit_count + 1'b1;
                                        end
                                    end

                                    if (!external_clock_r)
                                        timer_count <= sample_period_r;

                                    if ((samples_remaining != 0) && (samples_remaining <= 16'd1)) begin
                                        samples_remaining <= 16'd0;
                                        busy <= 1'b0;
                                        state <= ST_IDLE;
                                        done <= 1'b1;
                                    end else begin
                                        if (samples_remaining != 0)
                                            samples_remaining <= samples_remaining - 1'b1;
                                        state <= ST_CAPTURE;
                                    end
                                end
                            end
                        end

                        default: begin
                            busy <= 1'b0;
                            state <= ST_IDLE;
                            error <= 1'b1;
                            done <= 1'b1;
                        end
                    endcase
                end
            end

            // Commit FIFO writes and reads. Nonblocking assignments preserve
            // simultaneous push/pop; FIFO_DEPTH must be a power of two.
            if (fifo_push) begin
                fifo_mem[wr_ptr] <= {fifo_push_bits, fifo_push_data};
                wr_ptr <= ptr_next(wr_ptr);
            end

            case ({fifo_push, fifo_pop})
                2'b10: fifo_count <= fifo_count + 1'b1;
                2'b01: fifo_count <= fifo_count - 1'b1;
                default: fifo_count <= fifo_count;
            endcase
        end
    end

endmodule
