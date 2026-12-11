
module gpio_arbiter (
    input  wire       clk,
    input  wire       reset,

    // =========================================================
    // Main processor GPIO interface
    // =========================================================
    input  wire       main_gpio_req,
    output wire       main_gpio_ready,
    output wire       main_gpio_accept,

    input  wire [1:0] main_gpio_op,
    input  wire [7:0] main_gpio_mask,
    input  wire [7:0] main_gpio_wdata,
    output wire [7:0] main_gpio_rdata,

    // =========================================================
    // Helper processor GPIO interface
    // =========================================================
    input  wire       helper_gpio_req,
    output wire       helper_gpio_ready,
    output wire       helper_gpio_accept,

    input  wire [1:0] helper_gpio_op,
    input  wire [7:0] helper_gpio_mask,
    input  wire [7:0] helper_gpio_wdata,
    output wire [7:0] helper_gpio_rdata,

    // =========================================================
    // Physical GPIO interface
    // =========================================================
    input  wire [7:0] pin_in,
    input  wire [7:0] pin_open_drain,

    output wire [7:0] pin_sampled,
    output wire [7:0] pin_out,
    output wire [7:0] pin_oe,
    output wire [7:0] pin_drive,
    output wire [7:0] pin_drive_enable,

    // =========================================================
    // Waveform player GPIO interface
    // Waveform writes have priority over processor writes.
    // =========================================================
    input  wire       wave_gpio_write,
    input  wire [7:0] wave_gpio_mask,
    input  wire [7:0] wave_gpio_value
);

    // =========================================================
    // 1. PRIORITY ARBITRATION
    //
    // Priority:
    //   1. Waveform player
    //   2. Main processor
    //   3. Helper processor
    // =========================================================

    // Main can access GPIO whenever waveform is not writing.
    assign main_gpio_ready = !wave_gpio_write;

    // Helper can access GPIO only when:
    //   - waveform is not writing
    //   - main processor is not requesting GPIO
    assign helper_gpio_ready =
        !wave_gpio_write &&
        !main_gpio_req;

    // Request acceptance handshakes.
    assign main_gpio_accept =
        main_gpio_req && main_gpio_ready;

    assign helper_gpio_accept =
        helper_gpio_req && helper_gpio_ready;

    // =========================================================
    // 2. OPERATION AND DATA MULTIPLEXING
    // =========================================================

    wire [1:0] selected_pin_op;
    wire [7:0] selected_pin_mask;
    wire [7:0] selected_write_data;

    assign selected_pin_op =
        main_gpio_accept   ? main_gpio_op :
        helper_gpio_accept ? helper_gpio_op :
                             2'b00;

    assign selected_pin_mask =
        main_gpio_accept   ? main_gpio_mask :
        helper_gpio_accept ? helper_gpio_mask :
                             8'h00;

    assign selected_write_data =
        main_gpio_accept   ? main_gpio_wdata :
        helper_gpio_accept ? helper_gpio_wdata :
                             8'h00;

    // =========================================================
    // 3. PIN CONTROLLER
    // =========================================================

    wire [7:0] pin_read_data;

    pin_controller u_pin_controller (
        .clk              (clk),
        .reset            (reset),

        .pin_in           (pin_in),

        .pin_op           (selected_pin_op),
        .pin_mask         (selected_pin_mask),
        .write_data       (selected_write_data),

        .wave_gpio_write  (wave_gpio_write),
        .wave_gpio_mask   (wave_gpio_mask),
        .wave_gpio_value  (wave_gpio_value),

        .pin_open_drain   (pin_open_drain),

        .pin_sampled      (pin_sampled),
        .read_data        (pin_read_data),

        .pin_out          (pin_out),
        .pin_oe           (pin_oe),
        .pin_drive        (pin_drive),
        .pin_drive_enable (pin_drive_enable)
    );

    // =========================================================
    // 4. READ DATA ROUTING
    // =========================================================

    assign main_gpio_rdata =
        main_gpio_accept ? pin_read_data : 8'h00;

    assign helper_gpio_rdata =
        helper_gpio_accept ? pin_read_data : 8'h00;

endmodule
