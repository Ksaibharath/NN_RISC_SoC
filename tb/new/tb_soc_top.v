// File: tb_soc_top.v
`timescale 1ns/1ps
module tb_soc_top;

    reg  clk, rst;
    wire nn_done_led;
    wire [3:0] nn_result_led;
    integer cycle_count;
    integer i;

    soc_top DUT (
        .clk(clk), .rst(rst),
        .nn_done_led(nn_done_led),
        .nn_result_led(nn_result_led)
    );

    initial clk = 0;
    always #12.5 clk = ~clk;   // ~40 MHz simulation clock

    initial begin
        rst = 1;
        cycle_count = 0;
        #100;
        rst = 0;

        // Preload a synthetic 28x28 test image (784 bytes) directly
        for (i = 0; i < 784; i = i + 1)
            DUT.u_nn.img_mem[i] = $signed(((i * 7) % 200) - 100);

        $display("=== Simulation started: waiting for inference to finish ===");
    end

    always @(posedge clk) begin
        if (!rst) cycle_count = cycle_count + 1;
        if (nn_done_led) begin
            $display("Inference complete at cycle = %0d", cycle_count);
            $display("Predicted digit class      = %0d", nn_result_led);
            #50;
            $finish;
        end
    end

    initial begin
        #5_000_000;
        $display("TIMEOUT: simulation exceeded expected duration.");
        $finish;
    end
endmodule