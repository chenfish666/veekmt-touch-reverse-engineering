// tb_i2c_timing.v -- timing check for i2c_touch_config (no touch chip attached)
//
// SCL/SDA are pulled up and nothing drives them low, so every read returns 0xFF
// and the chip never stretches the clock. The test only measures the bus
// timing the driver generates by itself:
//   - average SCL frequency over one read + handshake transaction
//   - time between oREADY pulses (= how often a new coordinate is latched)
//
// Run (Icarus Verilog, ~30 s):
//   iverilog -o tb sim/tb_i2c_timing.v rtl/i2c_touch_config.v && vvp tb
`timescale 1ns/1ps
module tb_i2c_timing;

reg clk = 0, rstn = 0;
always #10 clk = ~clk;                 // 50 MHz

wire scl, sda;
pullup(scl);
pullup(sda);

wire       ready;
wire [9:0] x;
wire [8:0] y;

i2c_touch_config dut(
    .iCLK(clk), .iRSTN(rstn), .iTRIG(1'b0), .iSW(18'd0), .oREADY(ready),
    .oREG_X1(x), .oREG_Y1(y), .oREG_X2(), .oREG_Y2(),
    .oREG_TOUCH_COUNT(), .oREG_GESTURE(),
    .I2C_SCLK(scl), .I2C_SDAT(sda)
);

integer scl_edges = 0, ready_cnt = 0, edges_at_ready = 0;
real    t_ready = 0;

always @(posedge scl) scl_edges = scl_edges + 1;

always @(posedge clk)
    if (ready) begin
        if (ready_cnt > 0)
            $display("transaction: %0.1f ms, %0d SCL clocks, avg SCL = %0.0f Hz, update rate = %0.1f /s",
                     ($realtime - t_ready) / 1e6,
                     scl_edges - edges_at_ready,
                     (scl_edges - edges_at_ready) / (($realtime - t_ready) / 1e9),
                     1e9 / ($realtime - t_ready));
        t_ready        = $realtime;
        edges_at_ready = scl_edges;
        ready_cnt      = ready_cnt + 1;
    end

initial begin
    #100 rstn = 1;
    #400_000_000;                      // 400 ms of bus activity
    $display("no chip attached: X=%0d Y=%0d (all-ones, as expected)", x, y);
    $finish;
end

endmodule
