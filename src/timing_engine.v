
module timing_engine (
    input wire clk,
    input wire reset,

    // Operation request. The timing origin is the rising clock edge on
    // which start is accepted while state==IDLE. DELAY counts from that
    // acceptance edge; WAIT begins evaluating the selected condition and
    // timeout from the same request-acceptance event.
    input wire start,
    input wire [1:0] timing_op,

    // DELAY parameters
    input wire [15:0] delay_value,

    // WAIT_PIN parameters
    input wire [7:0] pin_value,
    input wire [2:0] pin_index,
    input wire [1:0] wait_cond,
    input wire [15:0] timeout_value,

    // Status
    output reg busy,
    output reg done,
    output reg timeout,
    output reg error,

    input wire req, 
    output wire ready,
    output wire accept
);

    // Timing operation encodings
    localparam TIM_NOP  = 2'b00;
    localparam TIM_DELAY = 2'b01;
    localparam TIM_WAIT  = 2'b10;

    // Wait condition encodings
    localparam WAIT_LOW     = 2'b00;
    localparam WAIT_HIGH    = 2'b01;
    localparam WAIT_RISING  = 2'b10;
    localparam WAIT_FALLING = 2'b11;

    // FSM states
    localparam IDLE      = 2'b00;
    localparam DELAY     = 2'b01;
    localparam WAIT_PIN  = 2'b10;

    reg [1:0] state;

    reg [15:0] delay_count;
    reg [15:0] timeout_count;

    reg [7:0] previous_pins;

    reg [2:0] selected_pin;
    reg [1:0] selected_condition;

    wire current_pin;
    wire previous_pin;

    wire wait_condition_met;

    assign ready = (state == IDLE);
    assign accept = req && ready;

    assign current_pin  = pin_value[selected_pin];
    assign previous_pin = previous_pins[selected_pin];

    // Evaluate selected pin condition
    assign wait_condition_met =
        ((selected_condition == WAIT_LOW) &&
         (current_pin == 1'b0)) ||

        ((selected_condition == WAIT_HIGH) &&
         (current_pin == 1'b1)) ||

        ((selected_condition == WAIT_RISING) &&
         (previous_pin == 1'b0) && (current_pin == 1'b1)) ||

        ((selected_condition == WAIT_FALLING) &&
         (previous_pin == 1'b1) && (current_pin == 1'b0));

    // Main sequential logic
    always @(posedge clk) begin

        if (reset) begin

            state <= IDLE;

            delay_count <= 16'b0;
            timeout_count <= 16'b0;

            previous_pins <= 8'b0;

            selected_pin <= 3'b0;
            selected_condition <= WAIT_LOW;

            busy <= 1'b0;
            done <= 1'b0;
            timeout <= 1'b0;
            error <= 1'b0;

        end
        else begin

            // Default pulse outputs
            done <= 1'b0;
            timeout <= 1'b0;
            error <= 1'b0;

            // Always sample pin history
            previous_pins <= pin_value;

            case (state)

                // --------------------------------
                // IDLE
                // --------------------------------
                IDLE: begin

                    busy <= 1'b0;

                    if (accept) begin

                        case (timing_op)

                            // DELAY
                            TIM_DELAY: begin

                                if (delay_value == 16'b0) begin
                                    done <= 1'b1;
                                    state <= IDLE;
                                end
                                else begin
                                    delay_count <= delay_value;
                                    busy <= 1'b1;
                                    state <= DELAY;
                                end

                            end

                            // WAIT_PIN
                            TIM_WAIT: begin

                                if (wait_cond > WAIT_FALLING) begin
                                    error <= 1'b1;
                                    done <= 1'b1;
                                    state <= IDLE;
                                end
                                else begin

                                    selected_pin <= pin_index;
                                    selected_condition <= wait_cond;

                                    if (
                                        ((wait_cond == WAIT_LOW) &&
                                         (pin_value[pin_index] == 1'b0)) ||

                                        ((wait_cond == WAIT_HIGH) &&
                                         (pin_value[pin_index] == 1'b1)) ||

                                        ((wait_cond == WAIT_RISING) &&
                                         (previous_pins[pin_index] == 1'b0) &&
                                         (pin_value[pin_index] == 1'b1)) ||

                                        ((wait_cond == WAIT_FALLING) &&
                                         (previous_pins[pin_index] == 1'b1) &&
                                         (pin_value[pin_index] == 1'b0))
                                    ) begin

                                        // Condition already satisfied
                                        done <= 1'b1;
                                        state <= IDLE;

                                    end
                                    else begin

                                        timeout_count <= timeout_value;
                                        busy <= 1'b1;
                                        state <= WAIT_PIN;

                                    end

                                end

                            end

                            // Invalid operation
                            default: begin
                                error <= 1'b1;
                                done <= 1'b1;
                                state <= IDLE;
                            end

                        endcase

                    end

                end

                // --------------------------------
                // DELAY
                // --------------------------------
                // A value N completes N clock periods after the request was
                // accepted in IDLE. The load edge is the timing origin; this
                // state performs the N subsequent countdown intervals.
                DELAY: begin

                    if (delay_count <= 16'd1) begin

                        delay_count <= 16'b0;
                        busy <= 1'b0;
                        done <= 1'b1;
                        state <= IDLE;

                    end
                    else begin

                        delay_count <= delay_count - 1'b1;

                    end

                end

                // --------------------------------
                // WAIT_PIN
                // --------------------------------
                // Condition sampling and optional timeout are relative to
                // the WAIT request-acceptance edge, not to instruction fetch
                // or to a previous GPIO operation. Condition wins if it is
                // observed on the same cycle as timeout expiry.
                WAIT_PIN: begin

                    if (wait_condition_met) begin

                        busy <= 1'b0;
                        done <= 1'b1;
                        state <= IDLE;

                    end
                    else if (timeout_count != 16'b0) begin

                        if (timeout_count <= 16'd1) begin

                            timeout_count <= 16'b0;
                            busy <= 1'b0;
                            timeout <= 1'b1;
                            done <= 1'b1;
                            state <= IDLE;

                        end
                        else begin

                            timeout_count <= timeout_count - 1'b1;

                        end

                    end

                end

                // --------------------------------
                // Invalid state recovery
                // --------------------------------
                default: begin

                    state <= IDLE;
                    busy <= 1'b0;
                    done <= 1'b0;
                    timeout <= 1'b0;
                    error <= 1'b1;

                end

            endcase

        end

    end

endmodule
