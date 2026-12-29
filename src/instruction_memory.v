
module instruction_memory (
    input  wire        clk,
    input  wire        reset,

    // Instruction fetch interface
    input  wire [7:0]  read_addr,
    input  wire        read_enable,
    output wire [15:0] instruction,
    output wire        instruction_valid,

    // Program loading interface
    input  wire        prog_we,
    input  wire [7:0]  prog_addr,
    input  wire [15:0] prog_data,

    // Explicitly invalidate the previous program
    input  wire        prog_clear
);

    // ------------------------------------------------------------
    // Configuration
    // ------------------------------------------------------------

    localparam [15:0] NOP_INSTR = {5'b10010, 11'b0};

    // ------------------------------------------------------------
    // Validity bitmap remains in standard-cell registers
    // ------------------------------------------------------------

    reg [255:0] valid_bits;
    reg         valid_q;

    // SRAM read data (registered, one-cycle latency)
    wire [15:0] mem_q;

    // Programming has priority over instruction fetch.
    wire write_en = prog_we && !reset && !prog_clear;

    wire read_en = read_enable && !prog_we && !reset && !prog_clear;

    // ------------------------------------------------------------
    // Validity tracking
    // ------------------------------------------------------------

    always @(posedge clk) begin
        if (reset) begin
            valid_bits <= 256'b0;
            valid_q    <= 1'b0;
        end
        else if (prog_clear) begin
            valid_bits <= 256'b0;
            valid_q    <= 1'b0;
        end
        else if (prog_we) begin
            valid_bits[prog_addr] <= 1'b1;
            valid_q <= 1'b0;
        end
        else if (read_en) begin
            valid_q <= valid_bits[read_addr];
        end
    end

    // ------------------------------------------------------------
    // SRAM implementation
    // ------------------------------------------------------------

`ifdef USE_IHP_SRAM

    // Physical IHP SG13 CMOS5L SRAM macro.
    // 256 words x 16 bits, single port.

    RM_IHPSG13_1P_256x16_c2_bm_bist u_instr_sram (
        .A_CLK       (clk),
        .A_MEN       (read_en | write_en),
        .A_WEN       (write_en),
        .A_REN       (read_en),
        .A_ADDR      (write_en ? prog_addr : read_addr),
        .A_DIN       (prog_data),
        .A_DLY       (1'b1),
        .A_DOUT      (mem_q),
        .A_BM        (16'hFFFF),

        // Built-in self-test disabled
        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'b0),
        .A_BIST_DIN  (16'b0),
        .A_BIST_BM   (16'b0)
    );

`else

    // Behavioral model for simulation.
    // Matches the single-port, synchronous-read interface.

    reg [15:0] sim_mem [0:255];
    reg [15:0] sim_mem_q;

    always @(posedge clk) begin
        if (write_en) begin
            sim_mem[prog_addr] <= prog_data;
        end
        else if (read_en) begin
            sim_mem_q <= sim_mem[read_addr];
        end
    end

    assign mem_q = sim_mem_q;

`endif

    // ------------------------------------------------------------
    // Registered instruction output
    // ------------------------------------------------------------

    assign instruction_valid = valid_q;

    assign instruction =
        valid_q ? mem_q : NOP_INSTR;

endmodule
