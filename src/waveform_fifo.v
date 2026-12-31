
`default_nettype none

// FIFO entry format:
//
// [40]    entry_type
// [39:32] task_id
// [31:16] duration
// [15:8]  value
// [7:0]   mask
//
// ENTRY_DATA   : waveform data entry
// ENTRY_COMMIT : task completion/commit marker
//
// For COMMIT entries, duration, value and mask are zero.

module waveform_fifo #(
    parameter integer DATA_WIDTH = 41,
    parameter integer DEPTH = 32,
    parameter integer PTR_WIDTH =
        (DEPTH <= 2) ? 1 : $clog2(DEPTH),
    parameter integer COUNT_WIDTH = $clog2(DEPTH+1)
) (
    input wire clk,
    input wire rst_n,

    // Write interface
    input wire wr_valid,
    output wire wr_ready,
    input wire [DATA_WIDTH-1:0] wr_data,

    // Read interface
    output wire rd_valid,
    input wire rd_ready,
    output wire [DATA_WIDTH-1:0] rd_data,

    output wire [COUNT_WIDTH-1:0] level
);

    localparam ENTRY_DATA   = 1'b0;
    localparam ENTRY_COMMIT = 1'b1;

    // Entry field positions
    localparam TYPE_BIT       = 40;
    localparam TASK_ID_MSB    = 39;
    localparam TASK_ID_LSB    = 32;
    localparam DURATION_MSB   = 31;
    localparam DURATION_LSB   = 16;
    localparam VALUE_MSB      = 15;
    localparam VALUE_LSB      = 8;
    localparam MASK_MSB       = 7;
    localparam MASK_LSB       = 0;

    function [PTR_WIDTH-1:0] ptr_next;
        input [PTR_WIDTH-1:0] p;
        begin
            if (p == DEPTH-1)
                ptr_next = {PTR_WIDTH{1'b0}};
            else
                ptr_next = p + 1'b1;
        end
    endfunction

    
    `ifdef ENABLE_IHP_SRAM

    // Optional IHP SRAM implementation (disabled unless ENABLE_IHP_SRAM is defined).
    // Implemented using three 256x16 SRAM macros.

    initial begin
        if (DEPTH != 256)
            $error("IHP SRAM waveform_fifo requires DEPTH=256");
        if (DATA_WIDTH != 41)
            $error("IHP SRAM waveform_fifo requires DATA_WIDTH=41");
    end

    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    // Registered SRAM outputs
    wire [15:0] sram_q0;
    wire [15:0] sram_q1;
    wire [15:0] sram_q2;

    // Output validity
    reg out_valid;

    assign rd_data  = {sram_q2[8:0], sram_q1, sram_q0};
    assign rd_valid = out_valid;
    assign level    = count;

    // Downstream accepts the current entry.
    wire pop = rd_valid && rd_ready;

    // Read-priority arbitration.
    //
    // Issue a read when:
    //   1. FIFO contains data.
    //   2. Output register is empty, OR current entry is accepted.
    //   3. If current entry is accepted, another entry must exist.
    //
    wire issue_read =
        (count != 0) &&
        (!out_valid || (pop && (count > 1)));

    // A read has priority over a write.
    assign wr_ready = (count < DEPTH) && !issue_read;

    wire push = wr_valid && wr_ready;

    // SRAM port controls
    wire sram_men = issue_read || push;
    wire sram_ren = issue_read;
    wire sram_wen = push;

    // Read the next unread address.
    // During a simultaneous pop + read, rd_ptr already points
    // to the next unread entry.
    wire [7:0] sram_addr =
        issue_read ? rd_ptr : wr_ptr;

    // TODO: Verify A_BM polarity against the official functional model.
    // This value assumes all bits are enabled by 1.
    localparam [15:0] SRAM_BM = 16'hFFFF;

    // Lower 16 bits
    RM_IHPSG13_1P_256x16_c2_bm_bist u_wave_sram0 (
        .A_CLK       (clk),
        .A_MEN       (sram_men),
        .A_WEN       (sram_wen),
        .A_REN       (sram_ren),
        .A_ADDR      (sram_addr),
        .A_DIN       (wr_data[15:0]),
        .A_DLY       (1'b1),
        .A_DOUT      (sram_q0),
        .A_BM        (SRAM_BM),

        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'b0),
        .A_BIST_DIN  (16'b0),
        .A_BIST_BM   (16'b0)
    );

    // Middle 16 bits
    RM_IHPSG13_1P_256x16_c2_bm_bist u_wave_sram1 (
        .A_CLK       (clk),
        .A_MEN       (sram_men),
        .A_WEN       (sram_wen),
        .A_REN       (sram_ren),
        .A_ADDR      (sram_addr),
        .A_DIN       (wr_data[31:16]),
        .A_DLY       (1'b1),
        .A_DOUT      (sram_q1),
        .A_BM        (SRAM_BM),

        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'b0),
        .A_BIST_DIN  (16'b0),
        .A_BIST_BM   (16'b0)
    );

    // Upper 9 bits
    RM_IHPSG13_1P_256x16_c2_bm_bist u_wave_sram2 (
        .A_CLK       (clk),
        .A_MEN       (sram_men),
        .A_WEN       (sram_wen),
        .A_REN       (sram_ren),
        .A_ADDR      (sram_addr),
        .A_DIN       ({7'b0, wr_data[40:32]}),
        .A_DLY       (1'b1),
        .A_DOUT      (sram_q2),
        .A_BM        (SRAM_BM),

        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'b0),
        .A_BIST_DIN  (16'b0),
        .A_BIST_BM   (16'b0)
    );

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= {PTR_WIDTH{1'b0}};
            rd_ptr   <= {PTR_WIDTH{1'b0}};
            count    <= {COUNT_WIDTH{1'b0}};
            out_valid <= 1'b0;
        end
        else begin

            // Write accepted entry into SRAM.
            if (push)
                wr_ptr <= ptr_next(wr_ptr);

            // Advance read pointer when SRAM read is issued,
            // not when downstream eventually accepts the data.
            if (issue_read) begin
                rd_ptr    <= ptr_next(rd_ptr);
                out_valid <= 1'b1;
            end
            else if (pop) begin
                out_valid <= 1'b0;
            end

            // FIFO occupancy counts entries not yet consumed.
            case ({push, pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

`else

    // Default register-based behavioral FIFO implementation (DEPTH defaults to 32).


    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    reg [DATA_WIDTH-1:0] mem_q;
    reg out_valid;

    wire push = wr_valid && wr_ready;
    wire pop  = rd_valid && rd_ready;

    // Read-priority arbitration, matching SRAM implementation.
    wire issue_read =
        (count != 0) &&
        (!out_valid || (pop && (count > 1)));

    assign wr_ready = (count < DEPTH) && !issue_read;
    
    assign rd_valid = out_valid;
    assign rd_data  = mem_q;
    assign level    = count;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            count  <= {COUNT_WIDTH{1'b0}};
            mem_q     <= {DATA_WIDTH{1'b0}};
            out_valid <= 1'b0;
        end
        else begin
            if (push) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr <= ptr_next(wr_ptr);
            end

            if (issue_read) begin
                mem_q     <= mem[rd_ptr];
                rd_ptr    <= ptr_next(rd_ptr);
                out_valid <= 1'b1;
            end
            else if (pop) begin
                out_valid <= 1'b0;
            end

            case ({push, pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

`endif
endmodule

`default_nettype wire