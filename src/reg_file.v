module reg_file (
    input wire clk,
    input wire reset,

    // Read port 1
    input wire [2:0] rs1,
    output reg [15:0] read_data1,

    // Read port 2
    input wire [2:0] rs2,
    output reg [15:0] read_data2,

    // Read port 3
    input wire [2:0] rs3,
    output reg [15:0] read_data3,

    // Write port
    input wire [2:0] rd,
    input wire [15:0] write_data,
    input wire reg_write
);

    reg [15:0] registers [0:7];
    integer i;

    // Synchronous reset and write
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1)
                registers[i] <= 16'b0;
        end
        else if (reg_write) begin
            registers[rd] <= write_data;
        end
    end

    // Three asynchronous read ports
    always @(*) begin
        read_data1 = registers[rs1];
        read_data2 = registers[rs2];
        read_data3 = registers[rs3];
    end

endmodule