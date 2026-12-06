module clock_generator (
    input  wire CLK100MHZ,
    output wire clk_80mhz,
    output wire locked
);

    wire clk_feedback;
    wire clk_feedback_buf;
    wire clk_out;

    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0),
        .CLKFBOUT_MULT_F(8.0),
        .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(10.0),
        .CLKOUT0_DUTY_CYCLE(0.5)
    ) mmcm_inst (
        .CLKIN1(CLK100MHZ),
        .CLKFBIN(clk_feedback_buf),
        .CLKFBOUT(clk_feedback),
        .CLKOUT0(clk_out),
        .LOCKED(locked),
        .RST(1'b0),
        .PWRDWN(1'b0)
    );

    BUFG feedback_buffer (
        .I(clk_feedback),
        .O(clk_feedback_buf)
    );

    BUFG output_buffer (
        .I(clk_out),
        .O(clk_80mhz)
    );

endmodule