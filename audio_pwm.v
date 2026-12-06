module audio_pwm (
    input wire clk,
    input wire reset,
    input wire signed [15:0] audio_in,
    output reg pwm_out
);

    reg [7:0] counter;
    reg [7:0] duty_cycle;

    wire signed [15:0] scaled_audio;

    // Scale audio from [-8192, 8192]
    // to approximately [0, 256]
    assign scaled_audio = (audio_in >>> 6) + 16'sd128;

    always @(posedge clk) begin
        if (reset) begin
            counter    <= 0;
            duty_cycle <= 128;
            pwm_out    <= 0;
        end else begin
            counter <= counter + 1'b1;

            // Update duty cycle once per PWM period
            if (counter == 8'd255) begin
                if (scaled_audio < 0)
                    duty_cycle <= 8'd0;
                else if (scaled_audio > 255)
                    duty_cycle <= 8'd255;
                else
                    duty_cycle <= scaled_audio[7:0];
            end

            pwm_out <= (counter < duty_cycle);
        end
    end

endmodule