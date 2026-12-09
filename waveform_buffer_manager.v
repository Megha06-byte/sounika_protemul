`timescale 1ns/1ps

// Two-buffer ownership manager for the waveform subsystem.
//
// Buffer lifecycle:
//   FREE -> FILLING -> READY -> PLAYING -> FREE
//
// Handshake contract:
//   requested : requester wants to acquire a buffer.
//   available : at least one buffer is in the required state.
//   ready     : request is accepted on this clock edge; buffer_id identifies
//               the granted buffer while ready is asserted.
//
// Generation and transmission use independent state classes, so both sides
// can receive a grant in the same cycle when different buffers are eligible.
//
// State encoding exposed through buffer_states:
//   2'b00 = FREE
//   2'b01 = FILLING
//   2'b10 = READY
//   2'b11 = PLAYING
module waveform_buffer_manager #(
    parameter integer BUFFER_COUNT = 2,
    parameter integer BUFFER_ID_WIDTH =
        (BUFFER_COUNT <= 1) ? 1 : $clog2(BUFFER_COUNT)
) (
    input  wire                         clk,
    input  wire                         rst, // active-high synchronous reset

    // Generation side: acquire a FREE buffer.
    input  wire                         gen_requested,
    output reg                          gen_available,
    output wire                         gen_ready,
    output reg  [BUFFER_ID_WIDTH-1:0]   gen_buffer_id,
    input  wire                         generation_done,
    input  wire [BUFFER_ID_WIDTH-1:0]   generation_done_buffer_id,

    // Transmission side: acquire a READY buffer.
    input  wire                         tx_requested,
    output reg                          tx_available,
    output wire                         tx_ready,
    output reg  [BUFFER_ID_WIDTH-1:0]   tx_buffer_id,
    input  wire                         transmission_done,
    input  wire [BUFFER_ID_WIDTH-1:0]   transmission_done_buffer_id,

    // Two bits per buffer, buffer 0 in [1:0], buffer 1 in [3:2], etc.
    output wire [BUFFER_COUNT*2-1:0]    buffer_states
);

    localparam [1:0] ST_FREE    = 2'b00;
    localparam [1:0] ST_FILLING = 2'b01;
    localparam [1:0] ST_READY   = 2'b10;
    localparam [1:0] ST_PLAYING = 2'b11;

    reg [1:0] state [0:BUFFER_COUNT-1];

    integer scan;
    integer gen_candidate;
    integer tx_candidate;

    // Select the lowest-index FREE buffer for generation and the
    // lowest-index READY buffer for transmission.
    always @* begin
        gen_available = 1'b0;
        tx_available  = 1'b0;
        gen_buffer_id = {BUFFER_ID_WIDTH{1'b0}};
        tx_buffer_id  = {BUFFER_ID_WIDTH{1'b0}};

        gen_candidate = -1;
        tx_candidate  = -1;

        for (scan = 0; scan < BUFFER_COUNT; scan = scan + 1) begin
            if ((gen_candidate == -1) && (state[scan] == ST_FREE))
                gen_candidate = scan;

            if ((tx_candidate == -1) && (state[scan] == ST_READY))
                tx_candidate = scan;
        end

        if (gen_candidate >= 0) begin
            gen_available = 1'b1;
            gen_buffer_id = gen_candidate;
        end

        if (tx_candidate >= 0) begin
            tx_available = 1'b1;
            tx_buffer_id = tx_candidate;
        end
    end

    // Availability is informational. Ready is the actual grant/acceptance.
    assign gen_ready = gen_requested && gen_available;
    assign tx_ready  = tx_requested  && tx_available;

    // Expose state for verification/debugging without exposing internal regs.
    genvar b;
    generate
        for (b = 0; b < BUFFER_COUNT; b = b + 1) begin : STATE_EXPORT
            assign buffer_states[(b*2) +: 2] = state[b];
        end
    endgenerate

    integer reset_index;
    always @(posedge clk) begin
        if (rst) begin
            for (reset_index = 0;
                 reset_index < BUFFER_COUNT;
                 reset_index = reset_index + 1)
                state[reset_index] <= ST_FREE;
        end else begin
            // Completion transitions are accepted only from the expected
            // ownership state. Invalid or duplicate completion IDs are ignored.
            if (generation_done &&
                (generation_done_buffer_id < BUFFER_COUNT) &&
                (state[generation_done_buffer_id] == ST_FILLING))
                state[generation_done_buffer_id] <= ST_READY;

            if (transmission_done &&
                (transmission_done_buffer_id < BUFFER_COUNT) &&
                (state[transmission_done_buffer_id] == ST_PLAYING))
                state[transmission_done_buffer_id] <= ST_FREE;

            // Grants are based on the pre-edge state. A buffer released on
            // this edge can be acquired in the following cycle, not this one.
            if (gen_ready)
                state[gen_buffer_id] <= ST_FILLING;

            if (tx_ready)
                state[tx_buffer_id] <= ST_PLAYING;
        end
    end

endmodule
