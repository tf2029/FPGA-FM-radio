library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

-- Drop-in replacement for Differentiator_Unwrapped.
-- At 80 MHz, clk_enable must be a single pulse at least 85 clocks apart.
-- The receiver supplies one pulse every 128 clocks (625 kHz).
-- Uses a serial, registered MAC rather than a long combinational adder chain.
entity Differentiator_Unwrapped is
  port (
    clk                  : in  std_logic;
    reset                : in  std_logic;
    clk_enable           : in  std_logic;
    In1                  : in  std_logic_vector(31 downto 0);
    ce_out               : out std_logic;
    Output_before_filter : out std_logic_vector(15 downto 0)
  );
end Differentiator_Unwrapped;

architecture rtl of Differentiator_Unwrapped is
  type sample_array is array (0 to 32) of signed(31 downto 0);
  type coefficient_array is array (0 to 15) of integer;
  constant H : coefficient_array :=
    (-87,275,-327,-112,1125,-2034,1511,1319,
     -5375,7225,-2978,-8022,20134,-21421,-4491,93839);
  constant GAIN_Q14 : signed(15 downto 0) := to_signed(21730,16);

  type state_type is (idle, read_pair, subtract_pair, multiply_pair,
                      round_product, accumulate, round_fir, saturate_fir,
                      multiply_gain, finish);
  signal state : state_type := idle;
  signal history : sample_array;
  signal count : integer range 0 to 33 := 0;
  signal tap : integer range 0 to 15 := 0;
  signal x_a, x_b : signed(31 downto 0);
  signal coef : signed(17 downto 0);
  signal delta : signed(20 downto 0);
  signal product : signed(38 downto 0);
  signal term, acc, fir_rounded : signed(35 downto 0);
  signal fir_q13 : signed(15 downto 0);
  signal scaled : signed(31 downto 0);
  signal result : signed(15 downto 0) := (others => '0');

  function sat16(x : signed) return signed is
  begin
    if x > to_signed(32767, x'length) then
      return to_signed(32767,16);
    elsif x < to_signed(-32768, x'length) then
      return to_signed(-32768,16);
    else
      return resize(x,16);
    end if;
  end function;
begin
  -- History is deliberately not reset: all 33 entries are overwritten
  -- before use. This avoids a reset net feeding 1056 history bits.
  process(clk)
  begin
    if rising_edge(clk) then
      if reset = '0' and clk_enable = '1' and state = idle then
        history(0) <= signed(In1);
        for i in 1 to 32 loop
          history(i) <= history(i-1);
        end loop;
      end if;
    end if;
  end process;

  process(clk)
    variable modular_delta : signed(31 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        state <= idle;
        count <= 0;
        tap <= 0;
        acc <= (others => '0');
        result <= (others => '0');
      else
        case state is
          when idle =>
            if clk_enable = '1' then
              if count < 33 then
                count <= count + 1;
              end if;
              if count >= 32 then
                tap <= 0;
                acc <= (others => '0');
                state <= read_pair;
              end if;
            end if;
          when read_pair =>
            x_a <= history(tap);
            x_b <= history(32-tap);
            coef <= to_signed(H(tap),18);
            state <= subtract_pair;
          when subtract_pair =>
            -- Subtract at the original modular width before narrowing.
            -- Valid unwrapped samples differ by at most pi rad/sample:
            -- 32*pi*8192 < 2^20, so signed 21 bits is lossless.
            modular_delta := x_a - x_b;
            delta <= resize(modular_delta,21);
            state <= multiply_pair;
          when multiply_pair =>
            product <= delta * coef;
            state <= round_product;
          when round_product =>
            term <= resize(shift_right(product + to_signed(4096,39),13),36);
            state <= accumulate;
          when accumulate =>
            acc <= acc + term;
            if tap = 15 then
              state <= round_fir;
            else
              tap <= tap + 1;
              state <= read_pair;
            end if;
          when round_fir =>
            fir_rounded <= shift_right(acc + to_signed(8,36),4);
            state <= saturate_fir;
          when saturate_fir =>
            fir_q13 <= sat16(fir_rounded);
            state <= multiply_gain;
          when multiply_gain =>
            scaled <= fir_q13 * GAIN_Q14;
            state <= finish;
          when finish =>
            result <= sat16(shift_right(scaled,14));
            state <= idle;
        end case;
      end if;
    end if;
  end process;

  -- The completed result is held until the next sample enable, maintaining
  -- the original downstream interface and one-sample consumption schedule.
  ce_out <= clk_enable when count = 33 and state = idle and reset = '0'
            else '0';
  Output_before_filter <= std_logic_vector(result);
end rtl;
