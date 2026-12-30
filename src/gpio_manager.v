
`default_nettype none

module gpio_manager #(
    parameter integer NUM_PLAYERS = 4,
    parameter integer NUM_PINS    = 8
) (
    // Concatenated ownership masks:
    // player_gpio_masks[i*NUM_PINS +: NUM_PINS]
    // represents the GPIOs owned by player i.
    input wire [NUM_PLAYERS*NUM_PINS-1:0] player_gpio_masks,

    // Global GPIO ownership.
    output reg  [NUM_PINS-1:0] gpio_busy_mask,
    output wire [NUM_PINS-1:0] gpio_free_mask,

    // Candidate task's requested GPIO mask.
    input wire [NUM_PINS-1:0] request_pin_mask,

    // High if all requested GPIOs are currently free.
    output wire request_available
);

    integer i;

    // Aggregate ownership across all players.
    always @* begin
        gpio_busy_mask = {NUM_PINS{1'b0}};

        for (i = 0; i < NUM_PLAYERS; i = i + 1) begin
            gpio_busy_mask =
                gpio_busy_mask |
                player_gpio_masks[i*NUM_PINS +: NUM_PINS];
        end
    end

    // Available GPIOs.
    assign gpio_free_mask = ~gpio_busy_mask;

    // Check whether the candidate task conflicts with existing ownership.
    assign request_available =
        ((request_pin_mask & gpio_busy_mask) == {NUM_PINS{1'b0}});

endmodule

`default_nettype wire
