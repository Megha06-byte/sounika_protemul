
`default_nettype none

module spi_programmer (
    input  wire       clk,
    input  wire       reset,       // Active-high system reset

    // SPI slave interface: Mode 0, MSB first
    input  wire       spi_cs_n,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    output wire       spi_miso,

    // Instruction-memory programming interface
    output reg        prog_we,
    output reg [7:0]  prog_addr,
    output reg [15:0] prog_data,
    output reg        prog_clear,

    // Independent helper instruction-memory programming channel.
    output reg        helper_prog_we,
    output reg [7:0]  helper_prog_addr,
    output reg [15:0] helper_prog_data,
    output reg        helper_prog_clear,

    // Active-high processor reset
    output reg        cpu_reset
);

    // Receive-only programmer in this version.
    assign spi_miso = 1'b0;

    // ============================================================
    // 1. SYNCHRONIZE EXTERNAL SPI SIGNALS
    // ============================================================

    reg cs_meta, cs_sync;
    reg sck_meta, sck_sync, sck_d;
    reg mosi_meta, mosi_sync;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            cs_meta   <= 1'b1;
            cs_sync   <= 1'b1;

            sck_meta  <= 1'b0;
            sck_sync  <= 1'b0;
            sck_d     <= 1'b0;

            mosi_meta <= 1'b0;
            mosi_sync <= 1'b0;
        end
        else begin
            cs_meta   <= spi_cs_n;
            cs_sync   <= cs_meta;

            sck_meta  <= spi_sck;
            sck_sync  <= sck_meta;
            sck_d     <= sck_sync;

            mosi_meta <= spi_mosi;
            mosi_sync <= mosi_meta;
        end
    end

    wire spi_rising_edge = sck_sync && !sck_d;

    // ============================================================
    // 2. COMMAND DEFINITIONS
    // ============================================================

    localparam [7:0] CMD_CLEAR  = 8'hC0;
    localparam [7:0] CMD_WRITE  = 8'hA5;
    localparam [7:0] CMD_FINISH = 8'hF0;
    localparam [7:0] CMD_SELECT_MAIN   = 8'hB0;
    localparam [7:0] CMD_SELECT_HELPER = 8'hB1;

    localparam [1:0] STATE_CMD      = 2'd0;
    localparam [1:0] STATE_WRITE_HI = 2'd1;
    localparam [1:0] STATE_WRITE_LO = 2'd2;

    reg [1:0] state;

    reg [7:0] rx_shift;
    reg [2:0] bit_count;

    reg [7:0] instruction_high;
    reg selected_helper;

    // Startup invalidation is mandatory because valid_bits
    // in instruction_memory is not reset by the CPU reset.
    reg startup_clear_pending;

    wire [7:0] received_byte = {
        rx_shift[6:0],
        mosi_sync
    };

    // ============================================================
    // 3. SPI RECEIVER AND PROGRAMMING CONTROLLER
    // ============================================================

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state                <= STATE_CMD;
            rx_shift             <= 8'd0;
            bit_count            <= 3'd0;
            instruction_high     <= 8'd0;

            prog_we              <= 1'b0;
            prog_addr            <= 8'd0;
            prog_data            <= 16'd0;
            prog_clear           <= 1'b0;
            helper_prog_we       <= 1'b0;
            helper_prog_addr     <= 8'd0;
            helper_prog_data     <= 16'd0;
            helper_prog_clear    <= 1'b0;
            selected_helper      <= 1'b0;

            cpu_reset            <= 1'b1;
            startup_clear_pending <= 1'b1;
        end
        else begin

            // Default: programming controls are one-cycle pulses.
            prog_we           <= 1'b0;
            prog_clear        <= 1'b0;
            helper_prog_we   <= 1'b0;
            helper_prog_clear <= 1'b0;

            // The memory consumes the previous cycle's prog_we.
            // Increment the address at that same edge, not when
            // the write pulse is first generated.
            if (prog_we)
                prog_addr <= prog_addr + 8'd1;
            if (helper_prog_we)
                helper_prog_addr <= helper_prog_addr + 8'd1;

            // ----------------------------------------------------
            // Startup: invalidate any old/unknown program once.
            // ----------------------------------------------------

            if (startup_clear_pending) begin
                prog_clear            <= 1'b1;
                helper_prog_clear    <= 1'b1;
                prog_addr             <= 8'd0;
                helper_prog_addr     <= 8'd0;
                cpu_reset             <= 1'b1;
                startup_clear_pending <= 1'b0;

                state     <= STATE_CMD;
                bit_count <= 3'd0;
                rx_shift  <= 8'd0;
            end

            // ----------------------------------------------------
            // SPI command reception.
            // ----------------------------------------------------

            else if (cs_sync) begin
                // CS high terminates the current transaction.
                // Discard any incomplete command or instruction.
                state     <= STATE_CMD;
                bit_count <= 3'd0;
                rx_shift  <= 8'd0;
            end

            else if (spi_rising_edge) begin

                // Shift in one bit, MSB first.
                rx_shift <= received_byte;

                if (bit_count == 3'd7) begin
                    bit_count <= 3'd0;

                    case (state)

                        // ----------------------------------------
                        // Command byte
                        // ----------------------------------------

                        STATE_CMD: begin
                            case (received_byte)

                                CMD_CLEAR: begin
                                    if (selected_helper) begin
                                        helper_prog_clear <= 1'b1;
                                        helper_prog_addr  <= 8'd0;
                                    end else begin
                                        prog_clear <= 1'b1;
                                        prog_addr  <= 8'd0;
                                    end
                                    cpu_reset <= 1'b1;
                                end

                                CMD_SELECT_MAIN: begin
                                    selected_helper <= 1'b0;
                                end

                                CMD_SELECT_HELPER: begin
                                    selected_helper <= 1'b1;
                                end

                                CMD_WRITE: begin
                                    state <= STATE_WRITE_HI;
                                end

                                CMD_FINISH: begin
                                    cpu_reset <= 1'b0;
                                    state     <= STATE_CMD;
                                end

                                default: begin
                                    // Ignore unknown commands.
                                    state <= STATE_CMD;
                                end

                            endcase
                        end

                        // ----------------------------------------
                        // Instruction upper byte
                        // ----------------------------------------

                        STATE_WRITE_HI: begin
                            instruction_high <= received_byte;
                            state <= STATE_WRITE_LO;
                        end

                        // ----------------------------------------
                        // Instruction lower byte
                        // ----------------------------------------

                        STATE_WRITE_LO: begin
                            if (selected_helper) begin
                                helper_prog_data <= {instruction_high, received_byte};
                                helper_prog_we   <= 1'b1;
                            end else begin
                                prog_data <= {instruction_high, received_byte};
                                prog_we   <= 1'b1;
                            end

                            state <= STATE_CMD;
                        end

                        default: begin
                            state <= STATE_CMD;
                        end

                    endcase
                end
                else begin
                    bit_count <= bit_count + 3'd1;
                end
            end
        end
    end

endmodule

`default_nettype wire