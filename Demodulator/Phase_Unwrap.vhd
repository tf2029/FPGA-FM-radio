library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity Phase_Unwrap is
  port (
    clk             : in  std_logic;
    reset           : in  std_logic;
    clk_enable      : in  std_logic;
    phase_in        : in  std_logic_vector(15 downto 0);
    ce_out          : out std_logic;
    phase_unwrapped : out std_logic_vector(31 downto 0)
  );
end Phase_Unwrap;

architecture rtl of Phase_Unwrap is
  -- Q13 radians: pi = round(pi*8192), 2*pi = 2*PI_Q.
  constant PI_Q     : signed(16 downto 0) := to_signed(25736,17);
  constant TWO_PI_Q : signed(16 downto 0) := to_signed(51472,17);
  signal prev_phase : signed(15 downto 0) := (others => '0');
  signal acc        : signed(31 downto 0) := (others => '0');
  signal have_prev  : std_logic := '0';
begin
  process(clk, reset)
    variable delta : signed(16 downto 0);
  begin
    if reset = '1' then
      prev_phase <= (others => '0');
      acc <= (others => '0');
      have_prev <= '0';
    elsif rising_edge(clk) then
      if clk_enable = '1' then
        if have_prev = '0' then
          acc <= resize(signed(phase_in), acc'length);
          have_prev <= '1';
        else
          delta := resize(signed(phase_in),17) - resize(prev_phase,17);
          if delta > PI_Q then
            delta := delta - TWO_PI_Q;
          elsif delta < -PI_Q then
            delta := delta + TWO_PI_Q;
          end if;
          -- Deliberate modulo-2^32 arithmetic. The paired FIR subtracts
          -- at the same width so rollover does not create an impulse.
          acc <= acc + resize(delta, acc'length);
        end if;
        prev_phase <= signed(phase_in);
      end if;
    end if;
  end process;

  phase_unwrapped <= std_logic_vector(acc);
  -- A downstream register consumes the prior valid sample on this edge.
  ce_out <= clk_enable and have_prev and not reset;
end rtl;

