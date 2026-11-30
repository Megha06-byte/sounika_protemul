
module pin_controller (
    input wire clk,
    input wire reset,

    // External physical inputs
    input wire [7:0] pin_in,

    // Instruction interface
    input wire [1:0] pin_op,
    input wire [7:0] pin_mask,
    input wire [7:0] write_data,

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

    localparam PIN_NOP     = 2'b00;
    localparam PIN_WRITE   = 2'b01;
    localparam PIN_READ    = 2'b10;
    localparam PIN_SET_OE  = 2'b11;

    // Two-stage input synchronizer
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
    // 2. Output and output-enable registers
    // ------------------------------------------------

    always @(posedge clk) begin
        if (reset) begin
            pin_out <= 8'b0;
            pin_oe  <= 8'b0;
        end
        else begin
            case (pin_op)

                // Update only selected output pins
                PIN_WRITE: begin
                    pin_out <=
                        (pin_out & ~pin_mask) |
                        (write_data & pin_mask);
                end

                // Read does not modify output state
                PIN_READ: begin
                    pin_out <= pin_out;
                end

                // Configure all output enables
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

    // ------------------------------------------------
    // 3. Read interface
    // ------------------------------------------------

    assign read_data = pin_sampled & pin_mask;

    // ------------------------------------------------
    // 4. Physical output driver
    //
    // Push-pull:
    //   OE=1 -> drive pin_out
    //
    // Open-drain:
    //   OE=1, data=0 -> drive LOW
    //   OE=1, data=1 -> release
    //   OE=0         -> release
    // ------------------------------------------------

    assign pin_drive_enable =
        pin_oe & ~(pin_open_drain & pin_out);

    assign pin_drive =
        pin_drive_enable & pin_out & ~pin_open_drain;

endmodule
