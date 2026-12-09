`ifndef DEFINES_VH
`define DEFINES_VH

// ============================================================
// Protocol Processor: Micro-ISA Definitions
// ============================================================

// Processor configuration
`define INST_WIDTH      16
`define OPCODE_WIDTH    5
`define REG_ADDR_WIDTH  3
`define NUM_REGS        8
`define NUM_PINS        8
`define ROM_ADDR_WIDTH  8

// ============================================================
// OPCODES
// ============================================================

// Pin operations
`define OP_PIN_OUT      5'b00000
`define OP_PIN_IN       5'b00001
`define OP_SET_OE       5'b00010

// Timing operations
`define OP_DELAY        5'b00011
`define OP_WAIT_PIN     5'b00100

// Bit manipulation
`define OP_SHL          5'b00101
`define OP_SHR          5'b00110
`define OP_BITTST       5'b00111

// Arithmetic and data movement
`define OP_MOV          5'b01000
`define OP_SUB          5'b01001
`define OP_ADD          5'b01010
`define OP_AND          5'b01011
`define OP_OR           5'b01100

// Control flow
`define OP_JMP          5'b01101
`define OP_JNZ          5'b01110
`define OP_JZ           5'b01111
`define OP_RET          5'b10000

// Additional utility instructions
`define OP_LDI          5'b10001
`define OP_NOP          5'b10010
`define OP_HALT         5'b10011
`define OP_LDIH         5'b10100 // Load immediate into high byte, preserve low byte
`define OP_CALL         5'b10101 // Call absolute 8-bit instruction address

// Waveform buffer operations
// WAVE_WRITE format: opcode | 000 | RS1 | RS2 | 00
// RS1 contains output value; RS2 contains duration.
// WAVE_COMMIT format: opcode | 00000000000
`define OP_WAVE_WRITE   5'b10110
`define OP_WAVE_COMMIT  5'b10111

// Generic sampling engine operations
// SAMPLE_CFG: opcode | RS1 | CFG_INDEX[7:0]; RS1 supplies a 16-bit value.
// SAMPLE_STATUS / SAMPLE_READ: opcode | RD | 8'b0.
// SAMPLE_START / SAMPLE_STOP: opcode | 11'b0.
`define OP_SAMPLE_CFG    5'b11000
`define OP_SAMPLE_START  5'b11001
`define OP_SAMPLE_STATUS 5'b11010
`define OP_SAMPLE_READ   5'b11011
`define OP_SAMPLE_STOP   5'b11100

// SAMPLE_CFG register indices
`define SAMPLE_CFG_CAPTURE  8'h00
`define SAMPLE_CFG_TRIGGER  8'h01
`define SAMPLE_CFG_STOP     8'h02
`define SAMPLE_CFG_CLOCK    8'h03
`define SAMPLE_CFG_FIRST    8'h04
`define SAMPLE_CFG_PERIOD   8'h05
`define SAMPLE_CFG_COUNT    8'h06
`define SAMPLE_CFG_WORD     8'h07

// ============================================================
// ALU OPERATION ENCODINGS
// ============================================================

`define ALU_NOP         4'b0000
`define ALU_MOV         4'b0001
`define ALU_ADD         4'b0010
`define ALU_SUB         4'b0011
`define ALU_AND         4'b0100
`define ALU_OR          4'b0101
`define ALU_SHL         4'b0110
`define ALU_SHR         4'b0111
`define ALU_BITTST      4'b1000
`define ALU_LDIH        4'b1001

// ============================================================
// EXECUTION UNIT SELECTION
// ============================================================

`define UNIT_NONE       3'b000
`define UNIT_ALU        3'b001
`define UNIT_PIN        3'b010
`define UNIT_TIMING     3'b011
`define UNIT_BRANCH     3'b100
`define UNIT_WAVE       3'b101
`define UNIT_SAMPLE     3'b110

// ============================================================
// PIN OPERATIONS
// ============================================================

`define PIN_NOP         2'b00
`define PIN_WRITE       2'b01
`define PIN_READ        2'b10
`define PIN_SET_OE      2'b11

// ============================================================
// TIMING OPERATIONS
// ============================================================

`define TIMING_NOP      2'b00
`define TIMING_DELAY    2'b01
`define TIMING_WAIT_PIN 2'b10

// WAIT_PIN conditions
`define WAIT_LOW        2'b00
`define WAIT_HIGH       2'b01
`define WAIT_RISING     2'b10
`define WAIT_FALLING    2'b11

// ============================================================
// BRANCH OPERATIONS
// ============================================================

`define BR_NOP          2'b00
`define BR_JMP          2'b01
`define BR_JNZ          2'b10
`define BR_JZ           2'b11

`endif
