library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

-- Phase section of the FM receiver.
-- clk:       80 MHz master clock
-- clk_enable: one pulse per valid I/Q sample (625 kHz)
-- I_in/Q_in: signed 16-bit phase-detector inputs, 13 fractional bits
-- Output_before_filter: signed normalized FM audio, 13 fractional bits
entity FM_Phase_Demodulator is
  port (
    clk                  : in  std_logic;
    reset                : in  std_logic;
    clk_enable           : in  std_logic;
    I_in                 : in  std_logic_vector(15 downto 0);
    Q_in                 : in  std_logic_vector(15 downto 0);
    ce_out               : out std_logic;
    Output_before_filter : out std_logic_vector(15 downto 0)
  );
end FM_Phase_Demodulator;

architecture rtl of FM_Phase_Demodulator is
  -- Atan2.vhd contains 13 enable-gated pipeline registers.
  constant CORDIC_LATENCY : positive := 13;
  signal cordic_fill : natural range 0 to CORDIC_LATENCY := 0;
  signal sample_ce : std_logic;
  signal ce_phase_raw : std_logic;
  signal ce_phase_valid : std_logic;
  signal ce_unwrap : std_logic;
  signal phase_wrapped : std_logic_vector(15 downto 0);
  signal phase_acc : std_logic_vector(31 downto 0);
begin
  sample_ce <= clk_enable and not reset;

  u_phase : entity work.CORDIC_phase(rtl)
    port map (
      clk        => clk,
      reset      => reset,
      clk_enable => sample_ce,
      alpha1     => I_in,  -- x in atan2(Q,I)
      alpha      => Q_in,  -- y in atan2(Q,I)
      ce_out     => ce_phase_raw,
      Phase      => phase_wrapped
    );

  -- The generated CORDIC passes its input enable directly to ce_out.
  -- Count enabled edges to prevent its startup zeros from entering unwrap.
  process(clk, reset)
  begin
    if reset = '1' then
      cordic_fill <= 0;
    elsif rising_edge(clk) then
      if sample_ce = '1' and cordic_fill < CORDIC_LATENCY then
        cordic_fill <= cordic_fill + 1;
      end if;
    end if;
  end process;

  -- The first CORDIC result is present after enabled edge 13.
  -- A synchronous downstream module consumes it at enabled edge 14.
  ce_phase_valid <= ce_phase_raw when cordic_fill = CORDIC_LATENCY
                    and reset = '0' else '0';

  u_unwrap : entity work.Phase_Unwrap(rtl)
    port map (
      clk             => clk,
      reset           => reset,
      clk_enable      => ce_phase_valid,
      phase_in        => phase_wrapped,
      ce_out          => ce_unwrap,
      phase_unwrapped => phase_acc
    );

  -- Use the 32-bit modular phase-compatible FIR, not the original
  -- 16-bit MATLAB Differentiator. Output remains signed 16-bit Q13.
  u_diff : entity work.Differentiator_Unwrapped(rtl)
    port map (
      clk                  => clk,
      reset                => reset,
      clk_enable           => ce_unwrap,
      In1                  => phase_acc,
      ce_out               => ce_out,
      Output_before_filter => Output_before_filter
    );
end rtl;

