
module pin_controller (
    input wire clk,
    input wire reset,

    // External physical inputs
    input wire [7:0] pin_in,

    // Normal processor instruction interface
    input wire [1:0] pin_op,
    input wire [7:0] pin_mask,
    input wire [7:0] write_data,

    // Waveform player interface
    input wire       wave_gpio_write,
    input wire [7:0] wave_gpio_mask,
    input wire [7:0] wave_gpio_value,

    // Open-drain configuration
    input wire [7:0] pin_open_drain,

    // Synchronized input values
    output reg [7:0] pin_sampled,

    // Read result
    output wire [7:0] read_data,

    // Internal output state
    output reg [7:0] pin_out,
    output reg [7:0] pin_oe,

    // Physical output interface
    output wire [7:0] pin_drive,
    output wire [7:0] pin_drive_enable,

    input wire gpio_req,

    output wire gpio_ready,
    output wire gpio_accept
);

    localparam PIN_NOP     = 2'b00;
    localparam PIN_WRITE   = 2'b01;
    localparam PIN_READ    = 2'b10;
    localparam PIN_SET_OE  = 2'b11;

    reg [7:0] sync_stage1;

    assign gpio_ready = 1; //can intake new req at every clk cycle
    assign gpio_accept = gpio_req && gpio_ready;

    // ------------------------------------------------
    // 1. Input synchronization
    // ------------------------------------------------

    always @(posedge clk) begin
        if (reset) begin
            sync_stage1 <= 8'b0;
            pin_sampled <= 8'b0;
        end
        else begin
            sync_stage1 <= pin_in;
            pin_sampled <= sync_stage1;
        end
    end

    // ------------------------------------------------
    // 2. Output and output-enable registers
    // ------------------------------------------------

    always @(posedge clk) begin
        if (reset) begin
            pin_out <= 8'b0;
            pin_oe  <= 8'b0;
        end
        else begin

            // Waveform player has priority over normal writes.
            if (wave_gpio_write) begin
                pin_out <=
                    (pin_out & ~wave_gpio_mask) |
                    (wave_gpio_value & wave_gpio_mask);
            end

            else begin
                case (pin_op)

                    PIN_WRITE: begin
                        pin_out <=
                            (pin_out & ~pin_mask) |
                            (write_data & pin_mask);
                    end

                    PIN_READ: begin
                        pin_out <= pin_out;
                    end

                    PIN_SET_OE: begin
                        pin_oe <= write_data;
                    end

                    default: begin
                        pin_out <= pin_out;
                        pin_oe  <= pin_oe;
                    end

                endcase
            end
        end
    end

    // ------------------------------------------------
    // 3. Read interface
    // ------------------------------------------------

    assign read_data = pin_sampled & pin_mask;

    // ------------------------------------------------
    // 4. Physical output driver
    // ------------------------------------------------

    assign pin_drive_enable =
        pin_oe & ~(pin_open_drain & pin_out);

    assign pin_drive =
        pin_drive_enable & pin_out & ~pin_open_drain;

endmodule
