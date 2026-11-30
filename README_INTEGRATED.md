# Integrated protocol processor (based on the supplied `new.zip`)

## What is integrated

The original top-level was only a fetch-stage shell. `processor.v` now connects:

- IF: program counter + instruction ROM/program loader
- IF/ID, ID/EX and EX/WB pipeline registers
- ID: instruction decoder + 8 x 16-bit, 2-read/1-write register file
- EX: ALU, branch unit, generic GPIO/pin controller and shared timing engine
- WB: ALU or pin-sample result selection and register-file writeback
- RAW hazard interlock, WB-to-ID bypass, branch flush, multi-cycle timing stall,
  HALT drain/stop, and illegal-instruction stop

There are no UART/SPI/I2C-specific controller modules. Protocol behavior remains
software sequences over the shared pin and timing resources.

## ISA and compatibility

This integration preserves the uploaded archive's **16-bit ISA** (`defines.vh`),
not the later-discussed 32-bit redesign. It has 8 x 16-bit registers, 8 GPIOs,
8-bit absolute branch addresses, and an 8-bit immediate field. I resolved the wide-immediate limitation by adding
`LDIH` (load-immediate-high), using previously unused opcode `10100`:

```asm
LDI  R2, 0x6A       ; R2 = 0x006A
LDIH R2, 0x18       ; R2 = 0x186A = 6250
DELAY R2
```

`LDIH Rd, imm8` replaces bits [15:8] with `imm8` and preserves bits [7:0].
It reads and writes the same register, so the normal RAW hazard interlock protects
the dependency. Any 16-bit constant can now be loaded in two instructions.
The processor regression program uses this exact sequence before `DELAY`.

`CALL` and `RET` are implemented using the 8-entry hardware return-address
stack described below. There are no load/store opcodes in the supplied ISA;
`data_ram.v` is therefore not on the processor datapath.

## Generic pin/timing semantics

- `PIN_OUT` writes selected bits using its 8-bit mask and the low byte of `rs1`.
- `SET_OE` takes the full low byte of `rs1` as the output-enable mask.
- `PIN_IN` samples synchronized inputs and writes the masked sample to `rd`.
- `DELAY` and `WAIT_PIN` execute in the shared timing engine and hold EX until
  completion. The EX hold now includes the timer request-acceptance cycle; this
  prevents ID/EX from advancing on the same edge that the timer accepts START.
  `pin_open_drain` is a generic per-pin configuration input; set a bit to 1 for
  open-drain behavior.
- The timing origin is explicit: a timing operation starts on the rising edge
  where `start` is accepted in the timer's IDLE state. `DELAY N` completes after
  N clock periods from that acceptance edge. `WAIT_PIN` begins checking its
  condition and optional timeout from its own acceptance event. A zero WAIT
  timeout means wait indefinitely; a condition detected on the timeout-expiry
  cycle wins over timeout.

**Important distinction:** the timer's N-cycle duration is exact relative to its
own request-acceptance event. That alone does not guarantee N cycles between two
GPIO edges in a blocking software sequence: instruction execution between the
GPIO write, timer request acceptance, timer completion, and following GPIO write
also contributes. The included loop regression verifies the bit sequence and
control flow, not cycle-exact GPIO edge spacing. A subsequent waveform-driven
calibration/refinement is still required before claiming exact protocol timing.

## Build and run

With Icarus Verilog installed, run:

```sh
./run_regression.sh
```

The testbench checks the GPIO/LDIH/DELAY path and a nested CALL/RET sequence.

## Important limitations / next engineering steps

- This is a functional integration of the supplied 16-bit design, not the
  selected 32-bit ISA redesign.
- No data-memory load/store path, interrupt controller, or assembler/compiler
  is present in the supplied archive.
- The 8-bit PC addresses 256 instruction words; branches are absolute.
- Program loading is supported while `prog_we`/`prog_clear` are asserted; fetch
  is held during loading. Reset clears the instruction-valid bitmap.
- Run RTL simulation, lint, formal checks and timing analysis in the project
  toolchain before treating this as implementation-ready RTL.


## CALL / RET and hardware return stack

The integrated core implements subroutine calls using an **8-entry hardware
return-address stack**. The stack is separate from the 8 general-purpose
registers.

- `CALL target`: push `PC + 1`, then branch to the absolute 8-bit instruction
  address in the immediate field. Encoding: `{5'b10101, 3'b000, target[7:0]}`.
- `RET`: pop the most recent return address and branch to it. Encoding uses
  opcode `5'b10000`; the remaining 11 bits are ignored.
- Calls may be nested up to eight levels.
- A ninth nested call raises `faulted` (stack overflow).
- `RET` with an empty stack raises `faulted` (stack underflow).
- CALL/RET resolve in EX and use the existing branch flush path, so younger
  sequential instructions are discarded on redirection.

The processor testbench includes a nested-call sequence to exercise LIFO
return behavior. The regression must be run with Icarus Verilog (`iverilog`
/`vvp`) before treating this RTL as verified.

## Software loop example: UART TX of 0x55

The regression program uses the existing `SHR`, `SUB`, and `JNZ` instructions
to send eight bits LSB-first. No UART controller is instantiated. In the
example below `R2` is a small test delay; production code loads its desired
period into R2.

```asm
; R1=data, R2=bit delay, R3=bits remaining, R4=1
; R5=GPIO output-enable mask, R6=temporary GPIO value
LDI  R1, 0x55
LDI  R2, 0x6A
LDIH R2, 0x18       ; R2 = 6250
LDI  R3, 8
LDI  R4, 1
LDI  R5, 1
SET_OE R5
LDI  R6, 0
PIN_OUT R6, 0x01    ; start bit
DELAY R2

UART_LOOP:
PIN_OUT R1, 0x01    ; output current LSB
DELAY R2
SHR R1, R1, R4
SUB R3, R3, R4
JNZ R3, UART_LOOP

LDI  R6, 1
PIN_OUT R6, 0x01    ; stop bit
HALT
```

The loop is architecturally supported by the current core. The regression
checks that the GPIO transitions represent `1,0,1,0,1,0,1,0,1` (eight data
bits plus stop-high) and that the processor halts without fault. It deliberately
does not label the GPIO edge spacing as exactly `R2` cycles; see the timing
contract above.


## Integration repair applied in this revision

The uploaded regression exposed a program-start race: after `prog_clear` was
released, the testbench had a clock interval before the first `prog_we` pulse.
The PC could advance from address zero during that interval, so the first
instruction (`LDI R1, 1`) was skipped and `SET_OE R1` consumed the reset value
of R1. The visible symptom was `GPIO output-enable was not set`.

The repair makes `prog_clear` restart the fetch PC and reset the pipeline,
register file, control state, return stack, timer, and GPIO state. Fetch is also
held while the current instruction address is not yet valid, so the processor
waits at address zero until the first program word has been loaded. This
preserves the existing program-loading interface and supports the testbench's
gap between `prog_clear` and its first write.

Temporary `$display` debug instrumentation was removed from the RTL. The
existing processor regression remains the intended end-to-end check. It has
**not been executed in this environment** because Icarus Verilog (`iverilog`
and `vvp`) is not installed here; run `./run_regression.sh` on a machine with
Icarus Verilog before treating the changes as simulation-verified.
