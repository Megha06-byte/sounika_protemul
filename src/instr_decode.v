`include "defines.vh"

module instr_decode (
    input  wire [15:0] instr,

    // Decoded instruction fields
    output reg  [4:0]  opcode,
    output reg  [2:0]  rd,
    output reg  [2:0]  rs1,
    output reg  [2:0]  rs2,
    output reg  [7:0]  imm8,

    // Instruction status
    output reg         valid,
    output reg         illegal,
    output reg         halt,

    // Register file controls
    output reg         uses_rs1,
    output reg         uses_rs2,
    output reg         reg_write,

    // Execution unit selection
    output reg  [2:0]  unit_sel,

    // ALU controls
    output reg  [3:0]  alu_op,

    // Pin controller controls
    output reg  [1:0]  pin_op,
    output reg  [7:0]  pin_mask,

    // Timing engine controls
    output reg  [1:0]  timing_op,
    output reg  [2:0]  pin_index,
    output reg  [1:0]  wait_cond,

    // Branch controls
    output reg  [1:0]  branch_op,
    output reg         branch_uses_reg,

    // Waveform controls
    output reg         wave_write,
    output reg         wave_commit,

    // Writeback source
    output reg         wb_from_pin
);

    always @(*) begin

        // ----------------------------------------------------
        // DEFAULT VALUES
        // ----------------------------------------------------

        opcode          = instr[15:11];

        rd              = 3'b000;
        rs1             = 3'b000;
        rs2             = 3'b000;
        imm8            = 8'b0;

        valid           = 1'b1;
        illegal         = 1'b0;
        halt            = 1'b0;

        uses_rs1        = 1'b0;
        uses_rs2        = 1'b0;
        reg_write       = 1'b0;

        unit_sel        = `UNIT_NONE;
        alu_op          = `ALU_NOP;

        pin_op          = `PIN_NOP;
        pin_mask        = 8'b0;

        timing_op       = `TIMING_NOP;
        pin_index       = 3'b0;
        wait_cond       = `WAIT_LOW;

        branch_op       = `BR_NOP;
        branch_uses_reg = 1'b0;

        wave_write      = 1'b0;
        wave_commit     = 1'b0;

        wb_from_pin     = 1'b0;

        // ----------------------------------------------------
        // OPCODE DECODE
        // ----------------------------------------------------

        case (instr[15:11])

            // ================================================
            // PIN OPERATIONS
            // ================================================

            `OP_PIN_OUT: begin
                rs1       = instr[10:8];
                imm8      = instr[7:0];
                pin_mask  = instr[7:0];

                uses_rs1  = 1'b1;
                unit_sel  = `UNIT_PIN;
                pin_op    = `PIN_WRITE;
            end

            `OP_PIN_IN: begin
                rd          = instr[10:8];
                imm8        = instr[7:0];
                pin_mask    = instr[7:0];

                reg_write   = 1'b1;
                unit_sel    = `UNIT_PIN;
                pin_op      = `PIN_READ;
                wb_from_pin = 1'b1;
            end

            `OP_SET_OE: begin
                rs1       = instr[10:8];
                uses_rs1  = 1'b1;

                unit_sel  = `UNIT_PIN;
                pin_op    = `PIN_SET_OE;
            end

            // ================================================
            // TIMING OPERATIONS
            // ================================================

            `OP_DELAY: begin
                rs1       = instr[10:8];
                uses_rs1  = 1'b1;

                unit_sel  = `UNIT_TIMING;
                timing_op = `TIMING_DELAY;
            end

            `OP_WAIT_PIN: begin
                rs1       = instr[10:8];  // Timeout register
                pin_index = instr[7:5];
                wait_cond = instr[4:3];

                uses_rs1  = 1'b1;

                unit_sel  = `UNIT_TIMING;
                timing_op = `TIMING_WAIT_PIN;
            end

            // ================================================
            // REGISTER-REGISTER OPERATIONS
            // Format:
            // OPCODE | RD | RS1 | RS2 | 00
            // ================================================

            `OP_SHL: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_SHL;
            end

            `OP_SHR: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_SHR;
            end

            `OP_BITTST: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_BITTST;
            end

            `OP_MOV: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];

                uses_rs1  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_MOV;
            end

            `OP_SUB: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_SUB;
            end

            `OP_ADD: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_ADD;
            end

            `OP_AND: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_AND;
            end

            `OP_OR: begin
                rd        = instr[10:8];
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;
                reg_write = 1'b1;

                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_OR;
            end

            // ================================================
            // CONTROL FLOW
            // ================================================

            `OP_JMP: begin
                imm8      = instr[7:0];

                unit_sel  = `UNIT_BRANCH;
                branch_op = `BR_JMP;
            end

            `OP_JNZ: begin
                rs1             = instr[10:8];
                imm8            = instr[7:0];

                uses_rs1        = 1'b1;
                branch_uses_reg = 1'b1;

                unit_sel        = `UNIT_BRANCH;
                branch_op       = `BR_JNZ;
            end

            `OP_JZ: begin
                rs1             = instr[10:8];
                imm8            = instr[7:0];

                uses_rs1        = 1'b1;
                branch_uses_reg = 1'b1;

                unit_sel        = `UNIT_BRANCH;
                branch_op       = `BR_JZ;
            end

            `OP_CALL: begin
                imm8 = instr[7:0];
            end

            `OP_RET: begin
                // Return stack operation is handled by processor control.
            end

            // ================================================
            // ADDITIONAL INSTRUCTIONS
            // ================================================

            `OP_LDI: begin
                rd        = instr[10:8];
                imm8      = instr[7:0];

                reg_write = 1'b1;
                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_MOV;
            end

            `OP_LDIH: begin
                rd        = instr[10:8];
                rs1       = instr[10:8];
                imm8      = instr[7:0];

                uses_rs1  = 1'b1;
                reg_write = 1'b1;
                unit_sel  = `UNIT_ALU;
                alu_op    = `ALU_LDIH;
            end

            `OP_NOP: begin
                // No operation
            end

            `OP_HALT: begin
                halt = 1'b1;
            end

            // ================================================
            // WAVEFORM BUFFER INSTRUCTIONS
            // ================================================

            // Encoding: opcode | 000 | RS1 | RS2 | 00
            // RS1 supplies the output value; RS2 supplies duration.
            `OP_WAVE_WRITE: begin
                rs1       = instr[7:5];
                rs2       = instr[4:2];

                uses_rs1  = 1'b1;
                uses_rs2  = 1'b1;

                unit_sel  = `UNIT_WAVE;
                wave_write = 1'b1;
            end

            // Encoding: opcode | 00000000000
            `OP_WAVE_COMMIT: begin
                unit_sel    = `UNIT_WAVE;
                wave_commit = 1'b1;
            end

            // ================================================
            // GENERIC SAMPLING ENGINE
            // ================================================

            // Format: opcode | RS1 | CFG_INDEX[7:0]
            // The selected GPR supplies the 16-bit configuration value.
            `OP_SAMPLE_CFG: begin
                rs1      = instr[10:8];
                imm8     = instr[7:0];
                uses_rs1 = 1'b1;
                unit_sel = `UNIT_SAMPLE;
            end

            // Format: opcode | 11'b0
            `OP_SAMPLE_START: begin
                unit_sel = `UNIT_SAMPLE;
            end

            // Format: opcode | RD | 8'b0
            // Result: {busy, done, overflow, error, fifo_level[4:0],
            //          front_word_bits[4:0], 2'b0}.
            `OP_SAMPLE_STATUS: begin
                rd        = instr[10:8];
                reg_write = 1'b1;
                unit_sel  = `UNIT_SAMPLE;
            end

            // Format: opcode | RD | 8'b0. Waits for and consumes one FIFO word.
            `OP_SAMPLE_READ: begin
                rd        = instr[10:8];
                reg_write = 1'b1;
                unit_sel  = `UNIT_SAMPLE;
            end

            `OP_SAMPLE_STOP: begin
                unit_sel = `UNIT_SAMPLE;
            end

            // ================================================
            // ILLEGAL OPCODE
            // ================================================

            default: begin
                valid   = 1'b0;
                illegal = 1'b1;
            end

        endcase
    end

endmodule
