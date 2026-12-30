
`default_nettype none

module pin_controller (
    input wire clk,
    input wire reset,

    // External physical inputs
    input wire [7:0] pin_in,

    // Normal processor instruction interface
    input wire [1:0] pin_op,
    input wire [7:0] pin_mask,
    // Active waveform-player ownership; player writes always take priority.
    input wire [7:0] gpio_busy_mask,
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
    output wire [7:0] pin_drive_enable
);

    localparam PIN_NOP    = 2'b00;
    localparam PIN_WRITE  = 2'b01;
    localparam PIN_READ   = 2'b10;
    localparam PIN_SET_OE = 2'b11;

    reg [7:0] sync_stage1;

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
    // 2. Per-pin write arbitration
    // ------------------------------------------------

    wire [7:0] wave_write_mask =
        wave_gpio_write ? wave_gpio_mask : 8'b0;

    // CPU writes are allowed on pins not being
    // updated by the waveform player.
    wire [7:0] cpu_write_mask =
        (pin_op == PIN_WRITE) ?
        (pin_mask & ~wave_write_mask & ~gpio_busy_mask) : 8'b0;

    wire [7:0] combined_write_mask =
        wave_write_mask | cpu_write_mask;

    wire [7:0] combined_write_value =
        (wave_gpio_value & wave_write_mask) |
        (write_data & cpu_write_mask);

    // ------------------------------------------------
    // 3. Output and output-enable registers
    // ------------------------------------------------

    always @(posedge clk) begin
        if (reset) begin
            pin_out <= 8'b0;
            pin_oe  <= 8'b0;
        end
        else begin

            // Update output values.
            // Waveform wins only on overlapping pins.
            if (|combined_write_mask) begin
                pin_out <=
                    (pin_out & ~combined_write_mask) |
                    (combined_write_value & combined_write_mask);
            end

            // Output-enable configuration is independent
            // of output-value arbitration.
            if (pin_op == PIN_SET_OE) begin
                // Never let a direct CPU operation alter a player-owned pin.
                pin_oe <=
                    (pin_oe & ~(pin_mask & ~gpio_busy_mask)) |
                    (write_data & pin_mask & ~gpio_busy_mask);
            end
        end
    end

    // ------------------------------------------------
    // 4. Read interface
    // ------------------------------------------------

    assign read_data = pin_sampled & pin_mask;

    // ------------------------------------------------
    // 5. Physical output driver
    // ------------------------------------------------

    // Push-pull:
    //   pin_oe=1 -> drive pin
    //
    // Open-drain:
    //   pin_out=0 -> drive LOW
    //   pin_out=1 -> release (HIGH-Z)

    assign pin_drive_enable =
        pin_oe & ~(pin_open_drain & pin_out);

    assign pin_drive =
        pin_drive_enable & pin_out & ~pin_open_drain;

endmodule

`default_nettype wire