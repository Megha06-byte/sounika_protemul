`timescale 1ns/1ps

// Directed tests for the generic sampling engine:
//  1) UART-like RX: falling start edge, internal timer, 10 samples (start+8+stop).
//  2) SPI-like RX: CS falling trigger, external SCLK rising samples, CS rising stop.
//  3) I2C-like RX: SDA falling while SCL high trigger, SCL rising samples,
//     SDA rising while SCL high stop. Nine-bit words retain ACK/NACK.
//
// pin_sampled is driven here as if it came from pin_controller's synchroniser.
module tb_sampling_engine;
    reg clk = 1'b0;
    reg reset = 1'b1;
    reg [7:0] pin_sampled = 8'h00;

    reg cfg_valid = 1'b0;
    wire cfg_ready;
    reg cfg_raw_mode = 1'b0;
    reg [7:0] cfg_capture_mask = 8'h00;
    reg [2:0] cfg_data_pin = 3'd0;
    reg cfg_trigger_enable = 1'b0;
    reg [2:0] cfg_trigger_pin = 3'd0;
    reg cfg_trigger_rising = 1'b0;
    reg cfg_trigger_qual_enable = 1'b0;
    reg [2:0] cfg_trigger_qual_pin = 3'd0;
    reg cfg_trigger_qual_level = 1'b0;
    reg cfg_stop_enable = 1'b0;
    reg [2:0] cfg_stop_pin = 3'd0;
    reg cfg_stop_rising = 1'b0;
    reg cfg_stop_qual_enable = 1'b0;
    reg [2:0] cfg_stop_qual_pin = 3'd0;
    reg cfg_stop_qual_level = 1'b0;
    reg cfg_external_clock = 1'b0;
    reg [2:0] cfg_clock_pin = 3'd0;
    reg cfg_clock_rising = 1'b1;
    reg [15:0] cfg_first_delay = 16'd0;
    reg [15:0] cfg_sample_period = 16'd1;
    reg [15:0] cfg_sample_count = 16'd0;
    reg [4:0] cfg_word_width = 5'd8;
    reg cfg_msb_first = 1'b0;
    reg start = 1'b0;
    reg stop = 1'b0;
    wire busy, done, overflow, error;
    wire rx_valid;
    reg rx_ready = 1'b0;
    wire [15:0] rx_data;
    wire [4:0] rx_bits;
    wire [4:0] rx_level;

    integer received;
    reg [15:0] received_word [0:7];
    reg [4:0] received_bits [0:7];

    always #5 clk = ~clk;

    sampling_engine dut (
        .clk(clk), .reset(reset), .pin_sampled(pin_sampled),
        .cfg_valid(cfg_valid), .cfg_ready(cfg_ready),
        .cfg_raw_mode(cfg_raw_mode), .cfg_capture_mask(cfg_capture_mask),
        .cfg_data_pin(cfg_data_pin),
        .cfg_trigger_enable(cfg_trigger_enable), .cfg_trigger_pin(cfg_trigger_pin),
        .cfg_trigger_rising(cfg_trigger_rising),
        .cfg_trigger_qual_enable(cfg_trigger_qual_enable),
        .cfg_trigger_qual_pin(cfg_trigger_qual_pin),
        .cfg_trigger_qual_level(cfg_trigger_qual_level),
        .cfg_stop_enable(cfg_stop_enable), .cfg_stop_pin(cfg_stop_pin),
        .cfg_stop_rising(cfg_stop_rising),
        .cfg_stop_qual_enable(cfg_stop_qual_enable),
        .cfg_stop_qual_pin(cfg_stop_qual_pin), .cfg_stop_qual_level(cfg_stop_qual_level),
        .cfg_external_clock(cfg_external_clock), .cfg_clock_pin(cfg_clock_pin),
        .cfg_clock_rising(cfg_clock_rising), .cfg_first_delay(cfg_first_delay),
        .cfg_sample_period(cfg_sample_period), .cfg_sample_count(cfg_sample_count),
        .cfg_word_width(cfg_word_width), .cfg_msb_first(cfg_msb_first),
        .start(start), .stop(stop), .busy(busy), .done(done),
        .overflow(overflow), .error(error), .rx_valid(rx_valid),
        .rx_ready(rx_ready), .rx_data(rx_data), .rx_bits(rx_bits), .rx_level(rx_level)
    );

    always @(posedge clk) begin
        if (rx_valid && rx_ready) begin
            received_word[received] = rx_data;
            received_bits[received] = rx_bits;
            received = received + 1;
        end
    end

    task pulse_cfg;
        begin
            @(negedge clk); cfg_valid = 1'b1;
            @(negedge clk); cfg_valid = 1'b0;
        end
    endtask

    task pulse_start;
        begin
            @(negedge clk); start = 1'b1;
            @(negedge clk); start = 1'b0;
        end
    endtask

    task send_serial_bit;
        input bit_value;
        begin
            pin_sampled[0] = bit_value;
            repeat (2) @(negedge clk);
        end
    endtask

    task spi_bit;
        input bit_value;
        begin
            pin_sampled[2] = bit_value; // MOSI
            @(negedge clk); pin_sampled[1] = 1'b1; // SCLK rising
            @(negedge clk); pin_sampled[1] = 1'b0;
            @(negedge clk);
        end
    endtask

    task i2c_bit;
        input bit_value;
        begin
            pin_sampled[3] = 1'b0; // SCL low before changing SDA
            pin_sampled[4] = bit_value; // SDA
            repeat (2) @(negedge clk);
            pin_sampled[3] = 1'b1; // SCL rising: sampling event
            repeat (2) @(negedge clk);
            pin_sampled[3] = 1'b0;
            repeat (2) @(negedge clk);
        end
    endtask

    integer k;
    reg [9:0] uart_frame;
    reg [7:0] spi_byte;
    reg [8:0] i2c_word;

    initial begin
        received = 0;
        for (k = 0; k < 8; k = k + 1) begin
            received_word[k] = 16'hxxxx;
            received_bits[k] = 5'hxx;
        end
        repeat (3) @(negedge clk);
        reset = 1'b0;
        rx_ready = 1'b1;

        // ---------------- UART-like capture ----------------
        // RX pin 0 idles high. Falling edge starts frame. Sample centers are
        // half a bit later, then one bit period apart. Use 10-bit packed word.
        cfg_raw_mode = 1'b0;
        cfg_data_pin = 3'd0;
        cfg_trigger_enable = 1'b1;
        cfg_trigger_pin = 3'd0;
        cfg_trigger_rising = 1'b0;
        cfg_trigger_qual_enable = 1'b0;
        cfg_stop_enable = 1'b0;
        cfg_external_clock = 1'b0;
        cfg_first_delay = 16'd3;
        cfg_sample_period = 16'd6;
        cfg_sample_count = 16'd10;
        cfg_word_width = 5'd10;
        cfg_msb_first = 1'b0;
        pin_sampled[0] = 1'b1;
        pulse_cfg();
        pulse_start();
        pin_sampled[0] = 1'b0; // start bit falling edge
        repeat (3) @(negedge clk);
        uart_frame = {1'b1, 8'hA5, 1'b0}; // stop, data[7:0], start
        // First sample is the start-bit centre. Change each following bit
        // five clocks later, one clock before the next centre sample.
        for (k = 1; k < 10; k = k + 1) begin
            repeat (5) @(negedge clk);
            pin_sampled[0] = uart_frame[k];
            repeat (1) @(negedge clk);
        end
        wait (!busy);
        // FIFO write is committed one cycle after the final sample. Wait for
        // the ready/valid consumer handshake rather than guessing a delay.
        wait (received >= 1);
        @(negedge clk);
        if (received != 1) $fatal(1, "UART: expected one FIFO word, got %0d", received);
        if (received_word[0] !== {6'd0, 1'b1, 8'hA5, 1'b0})
            $fatal(1, "UART packed data mismatch: %h", received_word[0]);
        if (received_bits[0] != 10) $fatal(1, "UART width mismatch");
        $display("PASS UART-like timed capture: word=%h bits=%0d", received_word[0], received_bits[0]);

        // ---------------- SPI-like capture ----------------
        // Clear FIFO by it already having been drained. CS pin 0; SCLK pin 1;
        // MOSI pin 2. Sample on rising SCLK; stop when CS rises.
        cfg_data_pin = 3'd2; // MOSI is GPIO2
        cfg_trigger_enable = 1'b1;
        cfg_trigger_pin = 3'd0;
        cfg_trigger_rising = 1'b0;
        cfg_trigger_qual_enable = 1'b0;
        cfg_stop_enable = 1'b1;
        cfg_stop_pin = 3'd0;
        cfg_stop_rising = 1'b1;
        cfg_stop_qual_enable = 1'b0;
        cfg_external_clock = 1'b1;
        cfg_clock_pin = 3'd1;
        cfg_clock_rising = 1'b1;
        cfg_sample_count = 16'd8;
        cfg_word_width = 5'd8;
        cfg_msb_first = 1'b1;
        pin_sampled[0] = 1'b1;
        pin_sampled[1] = 1'b0;
        pulse_cfg();
        pulse_start();
        pin_sampled[0] = 1'b0; // CS active
        repeat (2) @(negedge clk);
        spi_byte = 8'h96;
        for (k = 7; k >= 0; k = k - 1)
            spi_bit(spi_byte[k]);
        pin_sampled[0] = 1'b1; // CS inactive / stop
        wait (!busy);
        wait (received >= 2);
        @(negedge clk);
        if (received != 2) $fatal(1, "SPI: expected second FIFO word, got %0d", received);
        if (received_word[1] !== 16'h0096 || received_bits[1] != 8)
            $fatal(1, "SPI mismatch: data=%h bits=%0d", received_word[1], received_bits[1]);
        $display("PASS SPI-like external-clock capture: word=%h", received_word[1]);

        // ---------------- I2C-like capture ----------------
        // SCL pin 3, SDA pin 4. START is SDA falling while SCL high. Sample
        // each rising SCL edge. Capture one 9-bit group including ACK/NACK.
        cfg_data_pin = 3'd4; // SDA is GPIO4
        cfg_trigger_enable = 1'b1;
        cfg_trigger_pin = 3'd4;
        cfg_trigger_rising = 1'b0;
        cfg_trigger_qual_enable = 1'b1;
        cfg_trigger_qual_pin = 3'd3;
        cfg_trigger_qual_level = 1'b1;
        cfg_stop_enable = 1'b1;
        cfg_stop_pin = 3'd4;
        cfg_stop_rising = 1'b1;
        cfg_stop_qual_enable = 1'b1;
        cfg_stop_qual_pin = 3'd3;
        cfg_stop_qual_level = 1'b1;
        cfg_external_clock = 1'b1;
        cfg_clock_pin = 3'd3;
        cfg_clock_rising = 1'b1;
        cfg_sample_count = 16'd0; // continuous until generic STOP condition
        cfg_word_width = 5'd9;
        cfg_msb_first = 1'b1;
        pin_sampled[3] = 1'b1;
        pin_sampled[4] = 1'b1;
        pulse_cfg();
        pulse_start();
        pin_sampled[4] = 1'b0; // START: SDA falls while SCL high
        repeat (2) @(negedge clk);
        i2c_word = {8'h42, 1'b0}; // 8 data bits followed by ACK=0; MSB first
        for (k = 8; k >= 0; k = k - 1)
            i2c_bit(i2c_word[k]);
        pin_sampled[3] = 1'b1;
        pin_sampled[4] = 1'b1; // STOP: SDA rises while SCL high
        wait (done);
        wait (received >= 3);
        @(negedge clk);
        if (received != 3) $fatal(1, "I2C: expected third FIFO word, got %0d", received);
        if (received_word[2] !== 16'h0084 || received_bits[2] != 9)
            $fatal(1, "I2C mismatch: data=%h bits=%0d", received_word[2], received_bits[2]);
        $display("PASS I2C-like external-clock capture: word=%h", received_word[2]);

        if (overflow || error) $fatal(1, "Unexpected sampler overflow/error");
        $display("ALL SAMPLING ENGINE TESTS PASSED");
        $finish;
    end

    initial begin
        #200000;
        $fatal(1, "Sampling engine testbench timeout");
    end
endmodule
