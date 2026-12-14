// File: regfile.v
module regfile (
    input  wire        clk,
    input  wire        we,
    input  wire [4:0]  rs1,
    input  wire [4:0]  rs2,
    input  wire [4:0]  rd,
    input  wire [63:0] wdata,
    output wire [63:0] rdata1,
    output wire [63:0] rdata2
);
    reg [63:0] regs [0:31];
    integer i;

    initial begin
        for (i = 0; i < 32; i = i + 1)
            regs[i] = 64'd0;
    end

    assign rdata1 = (rs1 == 5'd0) ? 64'd0 : regs[rs1];
    assign rdata2 = (rs2 == 5'd0) ? 64'd0 : regs[rs2];

    always @(posedge clk) begin
        if (we && (rd != 5'd0))
            regs[rd] <= wdata;
    end
endmodule