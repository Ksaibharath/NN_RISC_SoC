// File: soc_top.v
module soc_top (
    input  wire clk,
    input  wire rst,
    output wire nn_done_led,
    output wire [3:0] nn_result_led
);
    wire [31:0] imem_addr, imem_rdata;
    wire [31:0] dmem_addr;
    wire [63:0] dmem_wdata, dmem_rdata;
    wire        dmem_we, dmem_re;
    wire [2:0]  dmem_funct3;
    wire        nn_start, nn_done;
    wire [3:0]  nn_result;
    wire [9:0]  nn_img_waddr;
    wire [7:0]  nn_img_wdata;
    wire        nn_img_we;

    riscv64_core u_core (
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_funct3(dmem_funct3)
    );

    imem u_imem (.addr(imem_addr), .rdata(imem_rdata));

    soc_bus u_bus (
        .clk(clk), .rst(rst),
        .addr(dmem_addr), .wdata(dmem_wdata), .we(dmem_we), .re(dmem_re), .funct3(dmem_funct3),
        .rdata(dmem_rdata),
        .nn_start(nn_start), .nn_done(nn_done), .nn_result(nn_result),
        .nn_img_waddr(nn_img_waddr), .nn_img_wdata(nn_img_wdata), .nn_img_we(nn_img_we)
    );

    nn_accelerator u_nn (
        .clk(clk), .rst(rst),
        .start(nn_start), .done(nn_done), .result(nn_result),
        .img_waddr(nn_img_waddr), .img_wdata(nn_img_wdata), .img_we(nn_img_we)
    );

    assign nn_done_led   = nn_done;
    assign nn_result_led = nn_result;
endmodule