// File: mac_unit.v
module mac_unit (
    input  wire               clk,
    input  wire               rst,
    input  wire               clear,
    input  wire               enable,
    input  wire signed [7:0]  a,
    input  wire signed [7:0]  b,
    output reg  signed [31:0] acc
);
    wire signed [15:0] product;
    assign product = a * b;

    always @(posedge clk or posedge rst) begin
        if (rst)
            acc <= 32'sd0;
        else if (clear)
            acc <= 32'sd0;
        else if (enable)
            acc <= acc + {{16{product[15]}}, product};
    end
endmodule