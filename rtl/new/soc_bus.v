// File: soc_bus.v
module soc_bus (
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] addr,
    input  wire [63:0] wdata,
    input  wire        we,
    input  wire        re,
    input  wire [2:0]  funct3,
    output reg  [63:0] rdata,
    output reg          nn_start,
    input  wire         nn_done,
    input  wire [3:0]   nn_result,
    output wire [9:0]   nn_img_waddr,
    output wire [7:0]   nn_img_wdata,
    output wire         nn_img_we
);
    localparam ADDR_CTRL   = 32'h0000_1000;
    localparam ADDR_STATUS = 32'h0000_1004;
    localparam ADDR_RESULT = 32'h0000_1008;
    localparam IMG_BASE    = 32'h0000_2000;
    localparam IMG_END     = IMG_BASE + 784 - 1;

    reg [7:0] dram [0:4095];
    integer i;

    assign nn_img_we    = (we && addr >= IMG_BASE && addr <= IMG_END);
    assign nn_img_waddr = addr[9:0];
    assign nn_img_wdata = wdata[7:0];

    always @(posedge clk or posedge rst) begin
        if (rst)
            nn_start <= 1'b0;
        else if (we && addr == ADDR_CTRL)
            nn_start <= wdata[0];
        else
            nn_start <= 1'b0;
    end

    always @(posedge clk) begin
        if (we && addr < 32'h0000_1000) begin
            case (funct3)
                3'b000: dram[addr[11:0]] <= wdata[7:0];
                3'b001: begin
                    dram[addr[11:0]]   <= wdata[7:0];
                    dram[addr[11:0]+1] <= wdata[15:8];
                end
                3'b010: begin
                    dram[addr[11:0]]   <= wdata[7:0];
                    dram[addr[11:0]+1] <= wdata[15:8];
                    dram[addr[11:0]+2] <= wdata[23:16];
                    dram[addr[11:0]+3] <= wdata[31:24];
                end
                3'b011: for (i = 0; i < 8; i = i + 1)
                            dram[addr[11:0]+i] <= wdata[i*8 +: 8];
                default: dram[addr[11:0]] <= wdata[7:0];
            endcase
        end
    end

    always @(*) begin
        if (addr == ADDR_STATUS)
            rdata = {63'd0, nn_done};
        else if (addr == ADDR_RESULT)
            rdata = {60'd0, nn_result};
        else if (addr < 32'h0000_1000)
            rdata = {dram[addr[11:0]+7], dram[addr[11:0]+6], dram[addr[11:0]+5], dram[addr[11:0]+4],
                     dram[addr[11:0]+3], dram[addr[11:0]+2], dram[addr[11:0]+1], dram[addr[11:0]]};
        else
            rdata = 64'd0;
    end
endmodule