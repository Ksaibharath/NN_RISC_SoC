// File: imem.v
// Hand-assembled RV64I program:
//   lui  x2, 1            ; x2 = 0x1000 (NN base address)
//   addi x1, x0, 1        ; x1 = 1
//   sw   x1, 0(x2)        ; NN_CTRL  = 1  -> start accelerator
// poll:
//   lw   x3, 4(x2)        ; x3 = NN_STATUS
//   andi x3, x3, 1
//   beq  x3, x0, poll     ; loop while not done
//   lw   x4, 8(x2)        ; x4 = NN_RESULT (predicted digit)
// halt:
//   beq  x0, x0, halt     ; infinite loop
module imem (
    input  wire [31:0] addr,
    output wire [31:0] rdata
);
    reg [31:0] rom [0:255];
    integer k;

    initial begin
        rom[0] = 32'h00001137; // lui  x2,1
        rom[1] = 32'h00100093; // addi x1,x0,1
        rom[2] = 32'h00112023; // sw   x1,0(x2)
        rom[3] = 32'h00412183; // lw   x3,4(x2)   <- poll
        rom[4] = 32'h0011F193; // andi x3,x3,1
        rom[5] = 32'hFE018CE3; // beq  x3,x0,poll (offset -8)
        rom[6] = 32'h00812203; // lw   x4,8(x2)
        rom[7] = 32'h00000063; // beq  x0,x0,halt (offset 0)

        for (k = 8; k < 256; k = k + 1)
            rom[k] = 32'h00000013; // NOP (addi x0,x0,0)
    end

    assign rdata = rom[addr[9:2]];
endmodule