`include "defines.vh"

`default_nettype none

module instr_decode (
    input  wire        [15:0] instr,

    // Pipeline metadata
    input  wire        [7:0]  task_id,
    input  wire               instr_valid,
    output wire        [7:0]  decoded_task_id,

    // Decoded instruction fields
    output reg         [4:0]  opcode,
    output reg         [2:0]  rd,
    output reg         [2:0]  rs1,
    output reg         [2:0]  rs2,
    output reg         [2:0]  rs3,
    output reg         [7:0]  imm8,

    // Instruction status
    output reg                valid,
    output reg                illegal,
    output reg                halt,

    // Register file controls
    output reg                uses_rs1,
    output reg                uses_rs2,
    output reg                uses_rs3,
    output reg                reg_write,

    // Execution unit selection
    output reg         [2:0]  unit_sel,

    // ALU controls
    output reg         [3:0]  alu_op,

    // Pin controller controls
    output reg         [1:0]  pin_op,
    output reg         [7:0]  pin_mask,

    // Timing engine controls
    output reg         [1:0]  timing_op,
    output reg         [2:0]  pin_index,
    output reg         [1:0]  wait_cond,

    // Branch controls
    output reg         [1:0]  branch_op,
    output reg                branch_uses_reg,
    output reg                call,
    output reg                ret,

    // Waveform controls
    output reg                wave_write,
    output reg                wave_commit,

    // Writeback source
    output reg                wb_from_pin
);

    assign decoded_task_id = task_id;

    always @(*) begin

        // ----------------------------------------------------
        // DEFAULT VALUES
        // ----------------------------------------------------

        opcode          = instr[15:11];

        rd              = 3'b000;
        rs1             = 3'b000;
        rs2             = 3'b000;
        rs3             = 3'b000;
        imm8            = 8'b0;

        valid           = 1'b0;
        illegal         = 1'b0;
        halt            = 1'b0;

        uses_rs1        = 1'b0;
        uses_rs2        = 1'b0;
        uses_rs3        = 1'b0;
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
        call            = 1'b0;
        ret             = 1'b0;

        wave_write      = 1'b0;
        wave_commit     = 1'b0;

        wb_from_pin     = 1'b0;

        // ----------------------------------------------------
        // DECODE ONLY VALID PIPELINE ENTRIES
        // ----------------------------------------------------

        if (instr_valid) begin

            valid = 1'b1;

            case (instr[15:11])

                // ============================================
                // PIN OPERATIONS
                // ============================================

                `OP_PIN_OUT: begin
                    rs1      = instr[10:8];
                    imm8     = instr[7:0];
                    pin_mask = instr[7:0];

                    uses_rs1 = 1'b1;
                    unit_sel = `UNIT_PIN;
                    pin_op   = `PIN_WRITE;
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
                    rs1      = instr[10:8];
                    uses_rs1 = 1'b1;

                    pin_mask = 8'hFF;
                    unit_sel = `UNIT_PIN;
                    pin_op   = `PIN_SET_OE;
                end

                // ============================================
                // TIMING OPERATIONS
                // ============================================

                `OP_DELAY: begin
                    rs1      = instr[10:8];
                    uses_rs1 = 1'b1;

                    unit_sel  = `UNIT_TIMING;
                    timing_op = `TIMING_DELAY;
                end

                `OP_WAIT_PIN: begin
                    rs1       = instr[10:8];
                    pin_index = instr[7:5];
                    wait_cond = instr[4:3];

                    uses_rs1  = 1'b1;

                    unit_sel  = `UNIT_TIMING;
                    timing_op = `TIMING_WAIT_PIN;
                end

                // ============================================
                // REGISTER-REGISTER OPERATIONS
                //
                // Format:
                // OPCODE | RD | RS1 | RS2 | 00
                // ============================================

                `OP_SHL,
                `OP_SHR,
                `OP_BITTST,
                `OP_SUB,
                `OP_ADD,
                `OP_AND,
                `OP_OR: begin

                    rd        = instr[10:8];
                    rs1       = instr[7:5];
                    rs2       = instr[4:2];

                    uses_rs1  = 1'b1;
                    uses_rs2  = 1'b1;
                    reg_write = 1'b1;

                    unit_sel  = `UNIT_ALU;

                    case (instr[15:11])
                        `OP_SHL:    alu_op = `ALU_SHL;
                        `OP_SHR:    alu_op = `ALU_SHR;
                        `OP_BITTST: alu_op = `ALU_BITTST;
                        `OP_SUB:    alu_op = `ALU_SUB;
                        `OP_ADD:    alu_op = `ALU_ADD;
                        `OP_AND:    alu_op = `ALU_AND;
                        `OP_OR:     alu_op = `ALU_OR;
                        default:    alu_op = `ALU_NOP;
                    endcase
                end

                `OP_MOV: begin
                    rd        = instr[10:8];
                    rs1       = instr[7:5];

                    uses_rs1  = 1'b1;
                    reg_write = 1'b1;

                    unit_sel  = `UNIT_ALU;
                    alu_op    = `ALU_MOV;
                end

                // ============================================
                // CONTROL FLOW
                // ============================================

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
                    imm8     = instr[7:0];

                    unit_sel = `UNIT_BRANCH;
                    call     = 1'b1;
                end

                `OP_RET: begin
                    unit_sel = `UNIT_BRANCH;
                    ret      = 1'b1;
                end

                // ============================================
                // IMMEDIATE OPERATIONS
                // ============================================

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

                // ============================================
                // BASIC CONTROL
                // ============================================

                `OP_NOP: begin
                    // No operation.
                end

                `OP_HALT: begin
                    halt = 1'b1;
                end

                // ============================================
                // WAVEFORM BUFFER OPERATIONS
                // ============================================

                `OP_WAVE_WRITE: begin
                    rs3 = instr[10:8];  // GPIO mask register
                    rs1 = instr[7:5];   // GPIO value register
                    rs2 = instr[4:2];   // Duration register

                    uses_rs1 = 1'b1;
                    uses_rs2 = 1'b1;
                    uses_rs3 = 1'b1;

                    unit_sel   = `UNIT_WAVE;
                    wave_write = 1'b1;
                end

                `OP_WAVE_COMMIT: begin
                    unit_sel    = `UNIT_WAVE;
                    wave_commit = 1'b1;
                end

                // ============================================
                // HARDWARE SAMPLING ENGINE
                // ============================================

                `OP_SAMPLE_CFG: begin
                    rs1      = instr[10:8];
                    imm8     = instr[7:0];

                    uses_rs1 = 1'b1;
                    unit_sel = `UNIT_SAMPLE;

                    if (instr[7:0] > `SAMPLE_CFG_WORD) begin
                        valid   = 1'b0;
                        illegal = 1'b1;
                    end
                end

                `OP_SAMPLE_START: begin
                    unit_sel = `UNIT_SAMPLE;
                end

                `OP_SAMPLE_STOP: begin
                    unit_sel = `UNIT_SAMPLE;
                end

                `OP_SAMPLE_STATUS: begin
                    rd        = instr[10:8];
                    reg_write = 1'b1;
                    unit_sel  = `UNIT_SAMPLE;
                end

                `OP_SAMPLE_READ: begin
                    rd        = instr[10:8];
                    reg_write = 1'b1;
                    unit_sel  = `UNIT_SAMPLE;
                end

                // ============================================
                // UNKNOWN OPCODE
                // ============================================

                default: begin
                    valid   = 1'b0;
                    illegal = 1'b1;
                end

            endcase

            // ------------------------------------------------
            // SUPPRESS ALL SIDE EFFECTS FOR ILLEGAL INSTRUCTIONS
            // ------------------------------------------------

            if (illegal) begin
                valid           = 1'b0;
                halt            = 1'b0;

                rd              = 3'b000;
                rs1             = 3'b000;
                rs2             = 3'b000;
                rs3             = 3'b000;
                imm8            = 8'b0;

                uses_rs1        = 1'b0;
                uses_rs2        = 1'b0;
                uses_rs3        = 1'b0;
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
                call            = 1'b0;
                ret             = 1'b0;

                wave_write      = 1'b0;
                wave_commit     = 1'b0;

                wb_from_pin     = 1'b0;
            end

        end
    end

endmodule

`default_nettype wire
