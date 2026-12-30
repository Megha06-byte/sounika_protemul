`default_nettype none

module spi_programmer (
    input  wire        clk,
    input  wire        reset,

    // SPI Mode 0, MSB first
    input  wire        spi_cs_n,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,

    // Main instruction-memory programming
    output reg         prog_we,
    output reg  [7:0]  prog_addr,
    output reg  [15:0] prog_data,
    output reg         prog_clear,

    // Scheduler enqueue interface
    input  wire        task_ready,
    output wire        task_valid,
    output reg  [31:0] task_deadline,
    output reg  [31:0] task_start_time,
    output reg  [7:0]  task_id,
    output reg  [7:0]  task_start_addr,
    output reg  [8:0]  task_program_length,
    
    // Current system-clock timestamp
    input  wire [31:0] current_timestamp,

    // Status
    output reg         descriptor_error,
    output reg         cpu_reset
);

    assign spi_miso = 1'b0;

    // --------------------------------------------------------
    // SPI input synchronizers
    // --------------------------------------------------------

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
        end else begin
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

    // --------------------------------------------------------
    // Commands and parser states
    // --------------------------------------------------------

    localparam [7:0] CMD_CLEAR    = 8'hC0;
    localparam [7:0] CMD_WRITE    = 8'hA5;
    localparam [7:0] CMD_SET_ADDR = 8'hA6;
    localparam [7:0] CMD_FINISH   = 8'hF0;
    localparam [7:0] CMD_DESC     = 8'hD0;
    localparam [7:0] CMD_SUBMIT   = 8'hD1;

    localparam [2:0] STATE_CMD      = 3'd0;
    localparam [2:0] STATE_WRITE_HI = 3'd1;
    localparam [2:0] STATE_WRITE_LO = 3'd2;
    localparam [2:0] STATE_SET_ADDR = 3'd3;
    localparam [2:0] STATE_DESC     = 3'd4;

    reg [2:0] state;
    reg [7:0] rx_shift;
    reg [2:0] bit_count;
    reg [7:0] instruction_high;

    wire [7:0] received_byte = {rx_shift[6:0], mosi_sync};

    // --------------------------------------------------------
    // Descriptor assembly
    //
    // Byte 0: task ID
    // Byte 1: start address
    // Byte 2-3: program length (16-bit, must fit in 9 bits)
    // Byte 4-7: relative deadline budget
    // Byte 8-11: requested absolute start time
    // --------------------------------------------------------

    reg [3:0]  descriptor_byte_count;
    reg [7:0]  desc_task_id;
    reg [7:0]  desc_start_addr;
    reg [15:0] desc_program_length;
    reg [31:0] desc_deadline_budget;
    reg [31:0] desc_start_time;

    reg descriptor_loaded;
    reg task_pending;

    assign task_valid = task_pending;

    // --------------------------------------------------------
    // SPI parser and scheduler handshake
    // --------------------------------------------------------

    reg startup_clear_pending;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state                 <= STATE_CMD;
            rx_shift              <= 8'd0;
            bit_count             <= 3'd0;
            instruction_high      <= 8'd0;

            prog_we               <= 1'b0;
            prog_addr             <= 8'd0;
            prog_data             <= 16'd0;
            prog_clear            <= 1'b0;

            descriptor_byte_count <= 4'd0;
            desc_task_id          <= 8'd0;
            desc_start_addr       <= 8'd0;
            desc_program_length   <= 16'd0;
            
            desc_deadline_budget  <= 32'd0;
            desc_start_time <= 32'd0;
            task_start_time <= 32'd0;
            

            descriptor_loaded     <= 1'b0;
            task_pending          <= 1'b0;

            task_deadline         <= 32'd0;
            task_id               <= 8'd0;
            task_start_addr       <= 8'd0;
            task_program_length   <= 9'd0;

            cpu_reset             <= 1'b1;
            startup_clear_pending <= 1'b1;
        end else begin
            // Default one-cycle programming pulse.
            prog_we    <= 1'b0;
            prog_clear <= 1'b0;

            // Increment after the instruction memory has sampled
            // the previous cycle's write enable and address.
            if (prog_we)
                prog_addr <= prog_addr + 8'd1;

            // Scheduler accepts a pending descriptor when ready.
            if (task_pending && task_ready)
                task_pending <= 1'b0;

            // Startup invalidation of instruction-memory valid bits.
            if (startup_clear_pending) begin
                prog_clear            <= 1'b1;
                prog_addr             <= 8'd0;
                cpu_reset             <= 1'b1;
                startup_clear_pending <= 1'b0;

                state                 <= STATE_CMD;
                bit_count             <= 3'd0;
                rx_shift              <= 8'd0;
                descriptor_byte_count <= 4'd0;
                descriptor_loaded     <= 1'b0;
            end else if (cs_sync) begin
                // A CS boundary discards any incomplete SPI command.
                state     <= STATE_CMD;
                bit_count <= 3'd0;
                rx_shift  <= 8'd0;

                if (state == STATE_DESC)
                    descriptor_byte_count <= 4'd0;
            end else if (spi_rising_edge) begin
                rx_shift <= received_byte;

                if (bit_count == 3'd7) begin
                    bit_count <= 3'd0;

                    case (state)

                        STATE_CMD: begin
                            case (received_byte)

                                CMD_CLEAR: begin
                                    prog_clear <= 1'b1;
                                    prog_addr  <= 8'd0;
                                    cpu_reset  <= 1'b1;
                                end

                                CMD_WRITE: begin
                                    state <= STATE_WRITE_HI;
                                end

                                CMD_SET_ADDR: begin
                                    state <= STATE_SET_ADDR;
                                end

                                CMD_DESC: begin
                                    if (!task_pending && !descriptor_loaded) begin
                                        descriptor_byte_count <= 4'd0;
                                        descriptor_error <= 1'b0;
                                        state <= STATE_DESC;
                                    end else begin
                                        descriptor_error <= 1'b1;
                                    end
                                end

                                CMD_SUBMIT: begin
                                    if (descriptor_loaded && !task_pending) begin
                                        task_id <= desc_task_id;
                                        task_start_addr <= desc_start_addr;
                                        task_program_length <=
                                            desc_program_length[8:0];
                                        
                                        task_deadline <=
                                            current_timestamp +
                                            desc_deadline_budget;

                                        task_start_time <= desc_start_time;

                                        task_pending <= 1'b1;
                                        descriptor_loaded <= 1'b0;
                                    end else begin
                                        descriptor_error <= 1'b1;
                                    end
                                end

                                CMD_FINISH: begin
                                    cpu_reset <= 1'b0;
                                    state <= STATE_CMD;
                                end

                                default: begin
                                    state <= STATE_CMD;
                                end

                            endcase
                        end

                        STATE_WRITE_HI: begin
                            instruction_high <= received_byte;
                            state <= STATE_WRITE_LO;
                        end

                        STATE_WRITE_LO: begin
                            prog_data <= {instruction_high, received_byte};
                            prog_we <= 1'b1;
                            state <= STATE_CMD;
                        end

                        STATE_SET_ADDR: begin
                            prog_addr <= received_byte;
                            state <= STATE_CMD;
                        end

                        STATE_DESC: begin
                            case (descriptor_byte_count)

                                4'd0:
                                    desc_task_id <= received_byte;

                                4'd1:
                                    desc_start_addr <= received_byte;

                                4'd2:
                                    desc_program_length[15:8] <= received_byte;

                                4'd3:
                                    desc_program_length[7:0] <= received_byte;

                                4'd4:
                                    desc_deadline_budget[31:24] <= received_byte;

                                4'd5:
                                    desc_deadline_budget[23:16] <= received_byte;

                                4'd6:
                                    desc_deadline_budget[15:8] <= received_byte;

                                4'd7:
                                    desc_deadline_budget[7:0] <= received_byte;

                                4'd8:
                                    desc_start_time[31:24] <= received_byte;

                                4'd9:
                                    desc_start_time[23:16] <= received_byte;

                                4'd10:
                                    desc_start_time[15:8] <= received_byte;

                                4'd11: begin
                                    desc_start_time[7:0] <= received_byte;

                                    if ((desc_program_length[15:9] == 0) &&
                                        (desc_program_length[8:0] != 0) &&
                                        ({1'b0, desc_start_addr} +
                                        {1'b0, desc_program_length[8:0]} <= 9'd256)) begin

                                        descriptor_loaded <= 1'b1;

                                    end else begin
                                        descriptor_error <= 1'b1;
                                        descriptor_loaded <= 1'b0;
                                    end

                                    state <= STATE_CMD;
                                end

                                default: begin
                                    descriptor_error <= 1'b1;
                                    descriptor_byte_count <= 4'd0;
                                    state <= STATE_CMD;
                                end

                            endcase

                            if (descriptor_byte_count == 4'd11)
                                descriptor_byte_count <= 4'd0;
                            else
                                descriptor_byte_count <= descriptor_byte_count + 1'b1;
                        end

                        default: begin
                            state <= STATE_CMD;
                        end

                    endcase
                end else begin
                    bit_count <= bit_count + 1'b1;
                end
            end
        end
    end

endmodule

`default_nettype wire