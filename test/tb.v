`default_nettype none
`timescale 1ns / 1ps

module tb;

    reg clk;
    reg rst_n;
    reg ena;

    reg [7:0] ui_in;
    reg [7:0] uio_in;

    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;

    tt_um_protocol_emulator #(
        .GPIO_OPEN_DRAIN_MASK (8'h00),
        .WAVE_FIFO_DEPTH      (512),
        .WAVE_COMMIT_DEPTH    (8),
        .PLAYER_FIFO_DEPTH    (512)
    ) user_project (
        .ui_in   (ui_in),
        .uo_out  (uo_out),
        .uio_in  (uio_in),
        .uio_out (uio_out),
        .uio_oe  (uio_oe),
        .ena     (ena),
        .clk     (clk),
        .rst_n   (rst_n)
    );

    initial begin
        $dumpfile("tb.fst");
        $dumpvars(0, tb);
    end

endmodule

`default_nettype wire
