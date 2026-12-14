// File: nn_accelerator.v (FAST VERSION - No nested loops)
module nn_accelerator #(
    parameter INPUT_SIZE  = 784,
    parameter HIDDEN_SIZE = 16,
    parameter OUTPUT_SIZE = 10
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    output reg         done,
    output reg  [3:0]  result,
    input  wire [9:0]  img_waddr,
    input  wire [7:0]  img_wdata,
    input  wire        img_we
);

    reg signed [7:0]  img_mem [0:INPUT_SIZE-1];
    reg signed [7:0]  w1_mem  [0:(INPUT_SIZE*HIDDEN_SIZE)-1];
    reg signed [31:0] b1_mem  [0:HIDDEN_SIZE-1];
    reg signed [7:0]  w2_mem  [0:(HIDDEN_SIZE*OUTPUT_SIZE)-1];
    reg signed [31:0] b2_mem  [0:OUTPUT_SIZE-1];
    reg signed [7:0]  hidden_val [0:HIDDEN_SIZE-1];
    reg signed [31:0] out_val    [0:OUTPUT_SIZE-1];

    // NO INITIALIZATION LOOPS - Keeps synthesis FAST
    initial begin
    end

    always @(posedge clk) begin
        if (img_we) img_mem[img_waddr] <= $signed(img_wdata);
    end

    // ---------- Shared MAC ----------
    reg  mac_clear, mac_enable;
    reg  signed [7:0] mac_a, mac_b;
    wire signed [31:0] mac_acc;

    mac_unit u_mac (
        .clk(clk), .rst(rst), .clear(mac_clear), .enable(mac_enable),
        .a(mac_a), .b(mac_b), .acc(mac_acc)
    );

    // ---------- FSM ----------
    localparam S_IDLE    = 4'd0,  S_H_INIT  = 4'd1, S_H_MAC  = 4'd2, S_H_RELU = 4'd3,
               S_H_NEXT  = 4'd4,  S_O_INIT  = 4'd5, S_O_MAC  = 4'd6, S_O_STORE= 4'd7,
               S_O_NEXT  = 4'd8,  S_ARGMAX  = 4'd9, S_DONE   = 4'd10;

    reg [3:0] state;
    reg [4:0] h_idx;
    reg [9:0] i_idx;
    reg [3:0] o_idx;
    reg [4:0] j_idx;

    always @(*) begin
        mac_clear  = 1'b0;
        mac_enable = 1'b0;
        mac_a = 8'sd0;
        mac_b = 8'sd0;
        case (state)
            S_H_INIT: mac_clear = 1'b1;
            S_H_MAC: begin
                mac_a = img_mem[i_idx];
                mac_b = w1_mem[h_idx*INPUT_SIZE + i_idx];
                mac_enable = 1'b1;
            end
            S_O_INIT: mac_clear = 1'b1;
            S_O_MAC: begin
                mac_a = hidden_val[j_idx];
                mac_b = w2_mem[o_idx*HIDDEN_SIZE + j_idx];
                mac_enable = 1'b1;
            end
            default: ;
        endcase
    end

    wire signed [31:0] h_sum   = mac_acc + b1_mem[h_idx];
    wire signed [31:0] h_quant = h_sum >>> 8;

    reg [3:0] best_idx;
    reg signed [31:0] best_val;
    integer k;
    always @(*) begin
        best_idx = 4'd0;
        best_val = out_val[0];
        for (k = 1; k < OUTPUT_SIZE; k = k + 1) begin
            if (out_val[k] > best_val) begin
                best_val = out_val[k];
                best_idx = k[3:0];
            end
        end
    end

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state  <= S_IDLE;
            done   <= 1'b0;
            result <= 4'd0;
            h_idx <= 0; i_idx <= 0; o_idx <= 0; j_idx <= 0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (start) begin
                        done  <= 1'b0;
                        h_idx <= 0;
                        state <= S_H_INIT;
                    end
                end
                S_H_INIT: begin
                    i_idx <= 0;
                    state <= S_H_MAC;
                end
                S_H_MAC: begin
                    if (i_idx == INPUT_SIZE-1) state <= S_H_RELU;
                    else i_idx <= i_idx + 1;
                end
                S_H_RELU: begin
                    if (h_sum <= 0)            hidden_val[h_idx] <= 8'sd0;
                    else if (h_quant > 127)    hidden_val[h_idx] <= 8'sd127;
                    else                       hidden_val[h_idx] <= h_quant[7:0];
                    state <= S_H_NEXT;
                end
                S_H_NEXT: begin
                    if (h_idx == HIDDEN_SIZE-1) begin
                        o_idx <= 0;
                        state <= S_O_INIT;
                    end else begin
                        h_idx <= h_idx + 1;
                        state <= S_H_INIT;
                    end
                end
                S_O_INIT: begin
                    j_idx <= 0;
                    state <= S_O_MAC;
                end
                S_O_MAC: begin
                    if (j_idx == HIDDEN_SIZE-1) state <= S_O_STORE;
                    else j_idx <= j_idx + 1;
                end
                S_O_STORE: begin
                    out_val[o_idx] <= mac_acc + b2_mem[o_idx];
                    state <= S_O_NEXT;
                end
                S_O_NEXT: begin
                    if (o_idx == OUTPUT_SIZE-1) begin
                        state <= S_ARGMAX;
                    end else begin
                        o_idx <= o_idx + 1;
                        state <= S_O_INIT;
                    end
                end
                S_ARGMAX: state <= S_DONE;
                S_DONE: begin
                    done   <= 1'b1;
                    result <= best_idx;
                    state  <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule