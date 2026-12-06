`default_nettype none

module top #(
    parameter [31:0] f_carrier = 32'd90900000,
    // Keep at 80 MHz: DSP filters were generated for this sample rate.
    parameter [31:0] f_sample  = 32'd80000000
)(
    input  wire CLK100MHZ,
    input  wire rf_p,
    input  wire rf_n,
    input  wire reset,
    output wire audio_out
);

    // Constant NCO increment, unsigned Q0.32 cycles per sample.
    // Modulo the sample rate explicitly implements bandpass undersampling.
    localparam [31:0] f_alias = f_carrier % f_sample;
    localparam [63:0] phase_numerator = {f_alias, 32'b0};
    localparam [31:0] phase_increment = phase_numerator / f_sample;

    wire clk_80mhz;
    wire locked;

    clock_generator u_clock (
        .CLK100MHZ(CLK100MHZ),
        .clk_80mhz(clk_80mhz),
        .locked(locked)
    );

    // Assert reset when requested or when the MMCM is unlocked.
    // Release only after two rising edges of the generated clock.
    wire reset_async = reset | ~locked;
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_pipe = 2'b11;

    always @(posedge clk_80mhz or posedge reset_async) begin
        if (reset_async)
            reset_pipe <= 2'b11;
        else
            reset_pipe <= {reset_pipe[0], 1'b0};
    end

    wire dsp_reset = reset_pipe[1];
    wire rf_enable = ~dsp_reset;

    wire lvds_sample;
    wire signed [7:0] iraw, qraw;
    wire mixer_ce_out;
    wire signed [15:0] i_filter, q_filter;
    wire dec_ce_out, dec_ce_out2;
    wire iq_valid = dec_ce_out & dec_ce_out2;
    wire signed [15:0] unfiltered_output, filtered_output;
    wire demod_ce_out, audio_ce_out;
    reg signed [15:0] audio_sample;

    // This sampler and the mixer sine/cosine LUTs each register
    // their inputs on the same clock edge; no extra RF delay needed.
    lvds_sampler u_lvds (
        .clk(clk_80mhz),
        .rf_p(rf_p),
        .rf_n(rf_n),
        .sample(lvds_sample)
    );

    // VHDL entity port names preserved exactly.
    Quadrature_Mixer u_mixer (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .clk_enable(rf_enable),
        .In1(lvds_sample),
        .In2(phase_increment),
        .ce_out(mixer_ce_out),
        .Iraw(iraw),
        .Qraw(qraw)
    );

    // Identical enable/reset inputs keep the I/Q decimators aligned.
    // Each produces signed Q13 at 80 MHz / 128 = 625 kHz.
    Decimator u_dec_i (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .clk_enable(mixer_ce_out),
        .IQraw(iraw),
        .ce_out(dec_ce_out),
        .alpha(i_filter)
    );

    Decimator u_dec_q (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .clk_enable(mixer_ce_out),
        .IQraw(qraw),
        .ce_out(dec_ce_out2),
        .alpha(q_filter)
    );

    FM_Phase_Demodulator u_demod (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .clk_enable(iq_valid),
        .I_in(i_filter),
        .Q_in(q_filter),
        .ce_out(demod_ce_out),
        .Output_before_filter(unfiltered_output)
    );

    // Audio low-pass, downsample by 13, deemphasis.
    // Output is signed Q13 at 625 kHz / 13 = 48.077 kHz.
    Output_filter u_audio_filter (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .clk_enable(demod_ce_out),
        .In1(unfiltered_output),
        .ce_out(audio_ce_out),
        .Out2(filtered_output)
    );

    // Hold the most recent valid audio sample between audio enables.
    always @(posedge clk_80mhz) begin
        if (dsp_reset)
            audio_sample <= 16'sd0;
        else if (audio_ce_out)
            audio_sample <= filtered_output;
    end

    // PWM runs continuously at 80 MHz; its 8-bit carrier is 312.5 kHz.
    audio_pwm u_pwm (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .audio_in(audio_sample),
        .pwm_out(audio_out)
    );

endmodule

`default_nettype wire
