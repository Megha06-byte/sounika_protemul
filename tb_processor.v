`timescale 1ns/1ps
module tb_processor;
  reg clk=0, reset=1;
  reg prog_we=0, prog_clear=0;
  reg [7:0] prog_addr=0;
  reg [15:0] prog_data=0;
  reg [7:0] pin_in=0, pin_open_drain=0;
  wire [7:0] pin_out, pin_oe, pin_drive, pin_drive_enable;
  wire halted, faulted, timing_busy, timing_timeout, timing_error;
  integer cycles;
  integer transition_count=0;
  reg previous_pin0=0;
  reg [7:0] transition_values [0:31];

  // Sample GPIO after each rising edge has settled. Used by the software-loop
  // regression to verify the emitted LSB-first bit sequence.
  always @(negedge clk) begin
    if (reset) begin
      previous_pin0 = pin_out[0];
    end else if (pin_out[0] !== previous_pin0) begin
      transition_values[transition_count] = {7'd0, pin_out[0]};
      transition_count = transition_count + 1;
      previous_pin0 = pin_out[0];
    end
  end

  always #5 clk=~clk;

  processor dut (
    .clk(clk), .reset(reset), .prog_we(prog_we), .prog_addr(prog_addr),
    .prog_data(prog_data), .prog_clear(prog_clear), .pin_in(pin_in),
    .pin_open_drain(pin_open_drain), .pin_out(pin_out), .pin_oe(pin_oe),
    .pin_drive(pin_drive), .pin_drive_enable(pin_drive_enable),
    .halted(halted), .faulted(faulted), .timing_busy(timing_busy),
    .timing_timeout(timing_timeout), .timing_error(timing_error)
  );

  function [15:0] enc_ldi(input [2:0] rd, input [7:0] imm);
    enc_ldi = {5'b10001, rd, imm};
  endfunction
  function [15:0] enc_ldih(input [2:0] rd, input [7:0] imm);
    enc_ldih = {5'b10100, rd, imm};
  endfunction
  function [15:0] enc_call(input [7:0] target);
    enc_call = {5'b10101, 3'b000, target};
  endfunction
  function [15:0] enc_rr(input [4:0] opcode, input [2:0] rd,
                        input [2:0] rs1, input [2:0] rs2);
    enc_rr = {opcode, rd, rs1, rs2, 2'b00};
  endfunction
  function [15:0] enc_jnz(input [2:0] rs, input [7:0] target);
    enc_jnz = {5'b01110, rs, target};
  endfunction
  function [15:0] enc_setoe(input [2:0] rs);
    enc_setoe = {5'b00010, rs, 8'b0};
  endfunction
  function [15:0] enc_pinout(input [2:0] rs, input [7:0] mask);
    enc_pinout = {5'b00000, rs, mask};
  endfunction
  function [15:0] enc_delay(input [2:0] rs);
    enc_delay = {5'b00011, rs, 8'b0};
  endfunction

  task load(input [7:0] addr, input [15:0] data);
    begin
      @(negedge clk); prog_we=1; prog_addr=addr; prog_data=data;
      @(posedge clk); #1;
    end
  endtask

  initial begin
    repeat (2) @(negedge clk);
    reset=0;
    prog_clear=1;
    @(negedge clk); prog_clear=0;
    // Program: enable pin 0, drive low, construct 6250 (0x186A),
    // wait, drive high, halt. LDIH must preserve the low byte from LDI.
    load(0, enc_ldi(1, 8'd1));
    load(1, enc_setoe(1));
    load(2, enc_ldi(1, 8'd0));
    load(3, enc_pinout(1, 8'h01));
    load(4, enc_ldi(2, 8'h6A));
    load(5, enc_ldih(2, 8'h18)); // R2 = 16'h186A = 6250
    load(6, enc_delay(2));
    load(7, enc_ldi(1, 8'd1));
    load(8, enc_pinout(1, 8'h01));
    load(9, 16'b10011_00000000000); // HALT
    @(negedge clk); prog_we=0;

    cycles=0;
    while (!halted && !faulted && cycles < 10000) begin
      @(posedge clk); #1; cycles=cycles+1;
      $display("cycle=%0d PC=%h pin_oe=%b", cycles, dut.ex_pc, pin_oe);
      $display("instr=%h rs1_data=%h pin_op=%b",
         dut.ex_instruction, dut.ex_rs1, dut.ex_pin_op);
      if (pin_oe[0] !== 1'b1 && cycles > 8)
        $fatal(1, "GPIO output-enable was not set");
    end

    if (faulted) $fatal(1, "Unexpected illegal-instruction fault");
    if (!halted) $fatal(1, "Processor failed to halt");
    if (cycles < 6250) $fatal(1, "LDIH/DELAY test completed too early (%0d cycles)", cycles);
    if (pin_out[0] !== 1'b1) $fatal(1, "Final GPIO output should be HIGH");
    if (pin_drive_enable[0] !== 1'b1 || pin_drive[0] !== 1'b1)
      $fatal(1, "Push-pull GPIO output driver mismatch");
    if (timing_error || timing_timeout) $fatal(1, "Unexpected timing error/timeout");

    $display("PASS: integrated IF-ID-EX-WB, GPIO, LDI/LDIH=6250, DELAY and HALT (%0d cycles)", cycles);

    // Second program: nested CALL/RET. MAIN -> SUB_A -> SUB_B -> SUB_A -> MAIN.
    // This checks that return addresses are pushed and popped in LIFO order.
    @(negedge clk); reset=1; prog_we=0; prog_clear=0;
    repeat (2) @(negedge clk);
    reset=0; prog_clear=1;
    @(negedge clk); prog_clear=0;
    load(0, enc_call(8'd4));
    load(1, 16'b10011_00000000000); // HALT after returning to MAIN
    load(4, enc_call(8'd7));
    load(5, 16'b10000_00000000000); // RET from SUB_A
    load(7, enc_ldi(1, 8'd1));
    load(8, enc_setoe(1));
    load(9, 16'b10000_00000000000); // RET from SUB_B
    @(negedge clk); prog_we=0;

    cycles=0;
    while (!halted && !faulted && cycles < 100) begin
      @(posedge clk); #1; cycles=cycles+1;
    end
    if (faulted) $fatal(1, "Nested CALL/RET raised an unexpected fault");
    if (!halted) $fatal(1, "Nested CALL/RET failed to return to MAIN");
    if (dut.return_stack_count !== 4'd0)
      $fatal(1, "Return stack should be empty after nested calls");
    if (pin_oe[0] !== 1'b1)
      $fatal(1, "Nested subroutine did not execute GPIO setup");
    $display("PASS: nested CALL/RET with 8-entry hardware return stack");

    // RET on an empty stack must stop with a stack-underflow fault.
    @(negedge clk); reset=1; prog_we=0;
    repeat (2) @(negedge clk);
    reset=0; prog_clear=1;
    @(negedge clk); prog_clear=0;
    load(0, 16'b10000_00000000000); // RET with empty stack
    @(negedge clk); prog_we=0;
    cycles=0;
    while (!faulted && cycles < 30) begin
      @(posedge clk); #1; cycles=cycles+1;
    end
    if (!faulted) $fatal(1, "RET on empty stack did not raise underflow fault");
    $display("PASS: return-stack underflow detection");

    // Recursive CALL to address 0 must fault on the ninth push.
    @(negedge clk); reset=1; prog_we=0;
    repeat (2) @(negedge clk);
    reset=0; prog_clear=1;
    @(negedge clk); prog_clear=0;
    load(0, enc_call(8'd0));
    @(negedge clk); prog_we=0;
    cycles=0;
    while (!faulted && cycles < 100) begin
      @(posedge clk); #1; cycles=cycles+1;
    end
    if (!faulted) $fatal(1, "Ninth nested CALL did not raise overflow fault");
    if (dut.return_stack_count !== 4'd8)
      $fatal(1, "Return stack should be full at overflow");
    $display("PASS: return-stack overflow detection at depth eight");

    // Software-defined UART TX of 0x55, LSB first, using a real instruction
    // loop. This checks loop control and the emitted bit sequence (not yet
    // a sign-off assertion for exact edge-to-edge bit-period timing).
    @(negedge clk); reset=1; prog_we=0;
    repeat (2) @(negedge clk);
    reset=0; prog_clear=1;
    @(negedge clk); prog_clear=0;
    transition_count=0; previous_pin0=pin_out[0];
    load(0, enc_ldi(1, 8'h55));       // R1 = data
    load(1, enc_ldi(2, 8'd4));        // R2 = small test bit interval
    load(2, enc_ldi(3, 8'd8));        // R3 = eight bits remaining
    load(3, enc_ldi(4, 8'd1));        // R4 = shift/decrement by one
    load(4, enc_ldi(5, 8'd1));
    load(5, enc_setoe(5));            // GPIO0 output
    load(6, enc_ldi(6, 8'd0));
    load(7, enc_pinout(6, 8'h01));    // START bit low
    load(8, enc_delay(2));
    load(9, enc_pinout(1, 8'h01));    // UART_LOOP: output current LSB
    load(10, enc_delay(2));
    load(11, enc_rr(5'b00110, 1, 1, 4)); // SHR R1,R1,R4
    load(12, enc_rr(5'b01001, 3, 3, 4)); // SUB R3,R3,R4
    load(13, enc_jnz(3, 8'd9));
    load(14, enc_ldi(6, 8'd1));
    load(15, enc_pinout(6, 8'h01));   // STOP bit high
    load(16, 16'b10011_00000000000);  // HALT
    @(negedge clk); prog_we=0;

    cycles=0;
    while (!halted && !faulted && cycles < 500) begin
      @(posedge clk); #1; cycles=cycles+1;
    end
    if (faulted) $fatal(1, "UART software loop raised a processor fault");
    if (!halted) $fatal(1, "UART software loop did not halt");
    if (transition_count != 9)
      $fatal(1, "Expected 9 UART data/stop transitions, observed %0d", transition_count);
    if (transition_values[0] !== 1 || transition_values[1] !== 0 ||
        transition_values[2] !== 1 || transition_values[3] !== 0 ||
        transition_values[4] !== 1 || transition_values[5] !== 0 ||
        transition_values[6] !== 1 || transition_values[7] !== 0 ||
        transition_values[8] !== 1)
      $fatal(1, "UART loop did not emit 0x55 LSB-first followed by stop-high");
    $display("PASS: software UART loop emits 0x55 LSB-first and stop bit");
    $finish;
  end
  initial begin
      $dumpfile("uart_tx.vcd");
      $dumpvars(0, tb_processor);
  end
  initial begin
    #200000;
    $fatal(1, "Testbench watchdog timeout");
  end
endmodule
