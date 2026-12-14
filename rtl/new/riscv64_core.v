// File: riscv64_core.v
module riscv64_core (
    input  wire        clk,
    input  wire        rst,
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,
    output wire [31:0] dmem_addr,
    output wire [63:0] dmem_wdata,
    input  wire [63:0] dmem_rdata,
    output wire        dmem_we,
    output wire        dmem_re,
    output wire [2:0]  dmem_funct3
);
    reg  [63:0] pc;
    wire [31:0] instr = imem_rdata;
    assign imem_addr = pc[31:0];

    wire [6:0] opcode = instr[6:0];
    wire [4:0] rd     = instr[11:7];
    wire [2:0] funct3 = instr[14:12];
    wire [4:0] rs1    = instr[19:15];
    wire [4:0] rs2    = instr[24:20];

    wire [63:0] imm_i = {{52{instr[31]}}, instr[31:20]};
    wire [63:0] imm_s = {{52{instr[31]}}, instr[31:25], instr[11:7]};
    wire [63:0] imm_b = {{51{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [63:0] imm_u = {{32{instr[31]}}, instr[31:12], 12'b0};
    wire [63:0] imm_j = {{43{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    localparam OP_LUI    = 7'b0110111;
    localparam OP_AUIPC  = 7'b0010111;
    localparam OP_JAL    = 7'b1101111;
    localparam OP_JALR   = 7'b1100111;
    localparam OP_BRANCH = 7'b1100011;
    localparam OP_LOAD   = 7'b0000011;
    localparam OP_STORE  = 7'b0100011;
    localparam OP_IMM    = 7'b0010011;
    localparam OP_REG    = 7'b0110011;

    wire [63:0] rs1_data, rs2_data;
    reg  [63:0] rd_wdata;
    reg         rd_we;

    regfile u_regfile (
        .clk(clk), .we(rd_we), .rs1(rs1), .rs2(rs2), .rd(rd),
        .wdata(rd_wdata), .rdata1(rs1_data), .rdata2(rs2_data)
    );

    reg  [63:0] alu_a, alu_b;
    reg  [3:0]  alu_op;
    wire [63:0] alu_result;
    wire        alu_zero;

    alu u_alu (.a(alu_a), .b(alu_b), .alu_op(alu_op), .result(alu_result), .zero(alu_zero));

    reg  branch_taken;
    reg  [63:0] pc_next;

    assign dmem_addr   = alu_result[31:0];
    assign dmem_wdata  = rs2_data;
    assign dmem_funct3 = funct3;
    assign dmem_we     = (opcode == OP_STORE);
    assign dmem_re     = (opcode == OP_LOAD);

    always @(*) begin
        alu_a        = rs1_data;
        alu_b        = rs2_data;
        alu_op       = 4'b0000;
        rd_we        = 1'b0;
        rd_wdata     = 64'd0;
        branch_taken = 1'b0;
        pc_next      = pc + 64'd4;

        case (opcode)
            OP_LUI: begin
                rd_we    = 1'b1;
                rd_wdata = imm_u;
            end
            OP_AUIPC: begin
                rd_we    = 1'b1;
                rd_wdata = pc + imm_u;
            end
            OP_JAL: begin
                rd_we    = 1'b1;
                rd_wdata = pc + 64'd4;
                pc_next  = pc + imm_j;
            end
            OP_JALR: begin
                rd_we    = 1'b1;
                rd_wdata = pc + 64'd4;
                pc_next  = (rs1_data + imm_i) & ~64'd1;
            end
            OP_BRANCH: begin
                alu_a = rs1_data; alu_b = rs2_data;
                case (funct3)
                    3'b000: branch_taken = (rs1_data == rs2_data);
                    3'b001: branch_taken = (rs1_data != rs2_data);
                    3'b100: branch_taken = ($signed(rs1_data) <  $signed(rs2_data));
                    3'b101: branch_taken = ($signed(rs1_data) >= $signed(rs2_data));
                    3'b110: branch_taken = (rs1_data <  rs2_data);
                    3'b111: branch_taken = (rs1_data >= rs2_data);
                    default: branch_taken = 1'b0;
                endcase
                if (branch_taken) pc_next = pc + imm_b;
            end
            OP_LOAD: begin
                alu_a = rs1_data; alu_b = imm_i; alu_op = 4'b0000;
                rd_we = 1'b1;
                case (funct3)
                    3'b000: rd_wdata = {{56{dmem_rdata[7]}},  dmem_rdata[7:0]};
                    3'b001: rd_wdata = {{48{dmem_rdata[15]}}, dmem_rdata[15:0]};
                    3'b010: rd_wdata = {{32{dmem_rdata[31]}}, dmem_rdata[31:0]};
                    3'b011: rd_wdata = dmem_rdata;
                    3'b100: rd_wdata = {56'd0, dmem_rdata[7:0]};
                    3'b101: rd_wdata = {48'd0, dmem_rdata[15:0]};
                    3'b110: rd_wdata = {32'd0, dmem_rdata[31:0]};
                    default: rd_wdata = dmem_rdata;
                endcase
            end
            OP_STORE: begin
                alu_a = rs1_data; alu_b = imm_s; alu_op = 4'b0000;
            end
            OP_IMM: begin
                alu_a = rs1_data; alu_b = imm_i; rd_we = 1'b1;
                case (funct3)
                    3'b000: alu_op = 4'b0000; // ADDI
                    3'b010: alu_op = 4'b0101; // SLTI
                    3'b011: alu_op = 4'b0110; // SLTIU
                    3'b100: alu_op = 4'b0100; // XORI
                    3'b110: alu_op = 4'b0011; // ORI
                    3'b111: alu_op = 4'b0010; // ANDI
                    3'b001: begin alu_op = 4'b0111; alu_b = {58'd0, instr[25:20]}; end
                    3'b101: begin
                        alu_op = instr[30] ? 4'b1001 : 4'b1000;
                        alu_b  = {58'd0, instr[25:20]};
                    end
                    default: alu_op = 4'b0000;
                endcase
                rd_wdata = alu_result;
            end
            OP_REG: begin
                alu_a = rs1_data; alu_b = rs2_data; rd_we = 1'b1;
                case (funct3)
                    3'b000: alu_op = instr[30] ? 4'b0001 : 4'b0000;
                    3'b001: alu_op = 4'b0111;
                    3'b010: alu_op = 4'b0101;
                    3'b011: alu_op = 4'b0110;
                    3'b100: alu_op = 4'b0100;
                    3'b101: alu_op = instr[30] ? 4'b1001 : 4'b1000;
                    3'b110: alu_op = 4'b0011;
                    3'b111: alu_op = 4'b0010;
                    default: alu_op = 4'b0000;
                endcase
                rd_wdata = alu_result;
            end
            default: ;
        endcase
    end

    always @(posedge clk or posedge rst) begin
        if (rst) pc <= 64'd0;
        else     pc <= pc_next;
    end
endmodule