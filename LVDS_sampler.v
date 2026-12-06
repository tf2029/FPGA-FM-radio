module lvds_sampler (
    input  wire clk,
    input  wire rf_p,
    input  wire rf_n,
    output reg  sample
);

    wire rf_raw;

    IBUFDS #(
        .DIFF_TERM("FALSE"),
        .IBUF_LOW_PWR("FALSE"),
        .IOSTANDARD("LVDS_25")
    ) rf_buffer (
        .I(rf_p),
        .IB(rf_n),
        .O(rf_raw)
    );

    always @(posedge clk) begin
        sample <= rf_raw;
    end
endmodule