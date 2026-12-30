`default_nettype none

// Four independent waveform players. This block deliberately does NOT
// instantiate pin_controller: execution.v owns the single physical GPIO
// controller. Player writes are combined here and returned to execution.v.
module waveform_subsystem #(
    parameter integer NUM_PLAYERS = 4,
    parameter integer NUM_PINS = 8,
    parameter integer TASK_ID_WIDTH = 8,
    parameter integer DATA_WIDTH = 41,
    parameter integer PLAYER_FIFO_DEPTH = 512,
    parameter integer PLAYER_FIFO_PTR_WIDTH =
        (PLAYER_FIFO_DEPTH <= 2) ? 1 : $clog2(PLAYER_FIFO_DEPTH),
    parameter integer PLAYER_FIFO_COUNT_WIDTH = $clog2(PLAYER_FIFO_DEPTH + 1)
) (
    input wire clk,
    input wire rst,
    input wire [31:0] current_timestamp,

    input wire [NUM_PLAYERS-1:0] player_task_start_valid,
    input wire [TASK_ID_WIDTH-1:0] player_task_id,
    input wire [31:0] player_task_start_time,
    input wire [NUM_PINS-1:0] player_task_pin_mask,

    input wire [NUM_PLAYERS-1:0] player_fifo_wr_valid,
    output wire [NUM_PLAYERS-1:0] player_fifo_wr_ready,
    input wire [DATA_WIDTH-1:0] player_fifo_wr_data,

    output wire [NUM_PLAYERS-1:0] player_available,
    output wire [NUM_PLAYERS-1:0] player_busy,
    output wire [NUM_PLAYERS-1:0] player_done,
    output wire [NUM_PLAYERS-1:0] player_protocol_error,
    output wire [NUM_PLAYERS*NUM_PINS-1:0] player_gpio_active,
    output wire [NUM_PLAYERS*PLAYER_FIFO_COUNT_WIDTH-1:0] player_fifo_level,

    input wire [NUM_PINS-1:0] request_pin_mask,
    output wire request_available,
    output wire [NUM_PINS-1:0] gpio_busy_mask,
    output wire [NUM_PINS-1:0] gpio_free_mask,

    // Combined waveform write port to the one pin_controller in execution.v.
    output wire wave_gpio_write,
    output wire [NUM_PINS-1:0] wave_gpio_mask,
    output wire [NUM_PINS-1:0] wave_gpio_value,
    output wire subsystem_protocol_error
);
    wire [NUM_PLAYERS-1:0] player_gpio_write;
    wire [NUM_PINS-1:0] player_gpio_mask [0:NUM_PLAYERS-1];
    wire [NUM_PINS-1:0] player_gpio_value [0:NUM_PLAYERS-1];
    wire [NUM_PINS-1:0] gpio_active_internal [0:NUM_PLAYERS-1];
    wire [PLAYER_FIFO_COUNT_WIDTH-1:0] fifo_level_internal [0:NUM_PLAYERS-1];

    genvar p;
    generate
        for (p = 0; p < NUM_PLAYERS; p = p + 1) begin : GEN_PLAYERS
            player #(
                .NUM_PINS(NUM_PINS),
                .TASK_ID_WIDTH(TASK_ID_WIDTH),
                .DATA_WIDTH(DATA_WIDTH),
                .FIFO_DEPTH(PLAYER_FIFO_DEPTH),
                .PTR_WIDTH(PLAYER_FIFO_PTR_WIDTH),
                .COUNT_WIDTH(PLAYER_FIFO_COUNT_WIDTH)
            ) u_player (
                .clk(clk), .rst(rst),
                .task_start_valid(player_task_start_valid[p]),
                .task_id(player_task_id),
                .task_start_time(player_task_start_time),
                .task_pin_mask(player_task_pin_mask),
                .current_timestamp(current_timestamp),
                .fifo_wr_valid(player_fifo_wr_valid[p]),
                .fifo_wr_ready(player_fifo_wr_ready[p]),
                .fifo_wr_data(player_fifo_wr_data),
                .player_available(player_available[p]),
                .busy(player_busy[p]),
                .gpio_active(gpio_active_internal[p]),
                .gpio_write(player_gpio_write[p]),
                .gpio_mask(player_gpio_mask[p]),
                .gpio_value(player_gpio_value[p]),
                .task_done(player_done[p]),
                .protocol_error(player_protocol_error[p]),
                .fifo_level(fifo_level_internal[p])
            );
            assign player_gpio_active[p*NUM_PINS +: NUM_PINS] = gpio_active_internal[p];
            assign player_fifo_level[p*PLAYER_FIFO_COUNT_WIDTH +: PLAYER_FIFO_COUNT_WIDTH] = fifo_level_internal[p];
        end
    endgenerate

    gpio_manager #(.NUM_PLAYERS(NUM_PLAYERS), .NUM_PINS(NUM_PINS)) u_gpio_manager (
        .player_gpio_masks(player_gpio_active),
        .gpio_busy_mask(gpio_busy_mask),
        .gpio_free_mask(gpio_free_mask),
        .request_pin_mask(request_pin_mask),
        .request_available(request_available)
    );

    reg [NUM_PINS-1:0] mask_accum;
    reg [NUM_PINS-1:0] value_accum;
    reg write_accum;
    integer k;
    always @* begin
        mask_accum = {NUM_PINS{1'b0}};
        value_accum = {NUM_PINS{1'b0}};
        write_accum = 1'b0;
        for (k = 0; k < NUM_PLAYERS; k = k + 1) begin
            if (player_gpio_write[k]) begin
                write_accum = 1'b1;
                mask_accum = mask_accum | player_gpio_mask[k];
                value_accum = value_accum | (player_gpio_value[k] & player_gpio_mask[k]);
            end
        end
    end
    assign wave_gpio_write = write_accum;
    assign wave_gpio_mask = mask_accum;
    assign wave_gpio_value = value_accum;
    assign subsystem_protocol_error = |player_protocol_error;
endmodule

`default_nettype wire