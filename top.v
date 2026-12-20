
`default_nettype none

module top #(
    parameter [31:0] f_carrier = 32'd106700000, //station you want to tune to
    parameter [31:0] f_sample  = 32'd80000000
)(
    input  wire CLK100MHZ,
    input  wire rf_p,
    input  wire rf_n,
    input  wire reset,
    input  wire [3:2] btn,
    output wire audio_out
);

    // FM tuning parameters
    localparam [31:0] MIN_FREQ  = 32'd88000000;
    localparam [31:0] MAX_FREQ  = 32'd108000000;
    localparam [31:0] FREQ_STEP = 32'd200000;

    localparam [31:0] START_FREQ =
        (f_carrier < MIN_FREQ) ? MIN_FREQ :
        (f_carrier > MAX_FREQ) ? MAX_FREQ :
        f_carrier;

    //NCO phase increments
    localparam [31:0] START_ALIAS = START_FREQ % f_sample;
    localparam [31:0] MIN_ALIAS   = MIN_FREQ % f_sample;
    localparam [31:0] MAX_ALIAS   = MAX_FREQ % f_sample;

    localparam [63:0] START_NUM = {START_ALIAS, 32'b0};
    localparam [63:0] MIN_NUM   = {MIN_ALIAS, 32'b0};
    localparam [63:0] MAX_NUM   = {MAX_ALIAS, 32'b0};
    localparam [63:0] STEP_NUM  = {FREQ_STEP, 32'b0};

    localparam [31:0] START_PHASE = START_NUM / f_sample;
    localparam [31:0] MIN_PHASE   = MIN_NUM / f_sample;
    localparam [31:0] MAX_PHASE   = MAX_NUM / f_sample;
    localparam [31:0] PHASE_STEP  = STEP_NUM / f_sample;

    // Runtime tuning registers
    reg [31:0] tuned_freq;
    reg [31:0] phase_increment;

    wire clk_80mhz;
    wire locked;

    clock_generator u_clock (
        .CLK100MHZ(CLK100MHZ),
        .clk_80mhz(clk_80mhz),
        .locked(locked)
    );


    wire reset_async = reset | ~locked;

    (* ASYNC_REG = "TRUE" *)
    reg [1:0] reset_pipe = 2'b11;

    always @(posedge clk_80mhz or posedge reset_async) begin
        if (reset_async)
            reset_pipe <= 2'b11;
        else
            reset_pipe <= {reset_pipe[0], 1'b0};
    end

    wire dsp_reset = reset_pipe[1];
    wire rf_enable = ~dsp_reset;

    (* ASYNC_REG = "TRUE" *) reg [3:2] btn_meta;
    (* ASYNC_REG = "TRUE" *) reg [3:2] btn_sync;

    always @(posedge clk_80mhz) begin
        if (dsp_reset) begin
            btn_meta <= 2'b00;
            btn_sync <= 2'b00;
        end else begin
            btn_meta <= btn;
            btn_sync <= btn_meta;
        end
    end


    // 20 ms debounce at 80 MHz = 1,600,000 cycles
    localparam integer DEBOUNCE_CYCLES = f_sample / 50;

    reg [$clog2(DEBOUNCE_CYCLES)-1:0] debounce_count [2:3];

    reg [3:2] btn_stable;
    reg [3:2] btn_press;

    integer b;

    always @(posedge clk_80mhz) begin
        if (dsp_reset) begin
            btn_stable <= 2'b00;
            btn_press  <= 2'b00;

            debounce_count[2] <= 0;
            debounce_count[3] <= 0;
        end else begin

            // Button press pulses last only one clock cycle
            btn_press <= 2'b00;

            for (b = 2; b <= 3; b = b + 1) begin

                if (btn_sync[b] == btn_stable[b]) begin
                    debounce_count[b] <= 0;
                end else begin
                    if (debounce_count[b] ==
                        DEBOUNCE_CYCLES - 1) begin

                        btn_stable[b] <= btn_sync[b];
                        debounce_count[b] <= 0;

                        // Generate a pulse on a rising edge
                        if (btn_sync[b])
                            btn_press[b] <= 1'b1;

                    end else begin
                        debounce_count[b] <=
                            debounce_count[b] + 1'b1;
                    end
                end
            end
        end
    end


    always @(posedge clk_80mhz) begin
        if (dsp_reset) begin
            tuned_freq      <= START_FREQ;
            phase_increment <= START_PHASE;

        // BTN3: decrease frequency by 200 kHz
        end else if (btn_press[3] && !btn_press[2]) begin

            if (tuned_freq <= MIN_FREQ + FREQ_STEP) begin
                tuned_freq      <= MIN_FREQ;
                phase_increment <= MIN_PHASE;
            end else begin
                tuned_freq      <= tuned_freq - FREQ_STEP;
                phase_increment <= phase_increment - PHASE_STEP;
            end

        // BTN2: increase frequency by 200 kHz
        end else if (btn_press[2] && !btn_press[3]) begin

            if (tuned_freq >= MAX_FREQ - FREQ_STEP) begin
                tuned_freq      <= MAX_FREQ;
                phase_increment <= MAX_PHASE;
            end else begin
                tuned_freq      <= tuned_freq + FREQ_STEP;
                phase_increment <= phase_increment + PHASE_STEP;
            end

        end
    end

//receiver processing
    wire lvds_sample;
    wire signed [7:0] iraw, qraw;
    wire mixer_ce_out;
    wire signed [15:0] i_filter, q_filter;
    wire dec_ce_out, dec_ce_out2;
    wire iq_valid = dec_ce_out & dec_ce_out2;
    wire signed [15:0] unfiltered_output, filtered_output;
    wire demod_ce_out, audio_ce_out;
    reg signed [15:0] audio_sample;

    lvds_sampler u_lvds (
        .clk(clk_80mhz),
        .rf_p(rf_p),
        .rf_n(rf_n),
        .sample(lvds_sample)
    );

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

    Output_filter u_audio_filter (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .clk_enable(demod_ce_out),
        .In1(unfiltered_output),
        .ce_out(audio_ce_out),
        .Out2(filtered_output)
    );

    always @(posedge clk_80mhz) begin
        if (dsp_reset)
            audio_sample <= 16'sd0;
        else if (audio_ce_out)
            audio_sample <= filtered_output;
    end

    audio_pwm u_pwm (
        .clk(clk_80mhz),
        .reset(dsp_reset),
        .audio_in(audio_sample),
        .pwm_out(audio_out)
    );

endmodule

`default_nettype wire
