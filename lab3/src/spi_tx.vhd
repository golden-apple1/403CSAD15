--------------------------------------------------------------------------------
-- spi_tx.vhd
-- Передавач (Tx) SPI Master: паралельно-послідовний зсувний регістр для лінії MOSI.
--
-- Дані передаються старшим бітом уперед (MSB first).
-- Модуль не генерує SCK сам: моменти зсуву задає керуючий автомат spi_master
-- одноцикловими стробами load_i та shift_i, синхронними з системним тактом.
--
-- Режим фази (CPHA) впливає на те, коли на MOSI з'являється перший біт:
--   CPHA = 0 : перший біт (MSB) виставляється одразу при завантаженні (до першого
--              фронту SCK), наступні — по задніх (trailing) фронтах SCK;
--   CPHA = 1 : кожен біт, включно з першим, виставляється по передніх (leading)
--              фронтах SCK.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity spi_tx is
  generic (
    DATA_WIDTH : positive  := 8;   -- розрядність слова, що передається
    CPHA       : std_logic := '0'  -- фаза тактування (див. опис вище)
  );
  port (
    clk_i   : in  std_logic;                                -- системний такт
    rst_i   : in  std_logic;                                -- синхронне скидання, активний '1'
    load_i  : in  std_logic;                                -- строб: завантажити tx_data_i у регістр
    shift_i : in  std_logic;                                -- строб: виставити на MOSI наступний біт
    data_i  : in  std_logic_vector(DATA_WIDTH-1 downto 0);  -- паралельні дані для передачі
    mosi_o  : out std_logic                                 -- послідовний вихід MOSI
  );
end entity spi_tx;

architecture rtl of spi_tx is
  -- Зсувний регістр із бітами, що ще не потрапили на MOSI
  signal shreg  : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
  -- Вихідний тригер MOSI (вихід без комбінаційних «глітчів»)
  signal mosi_r : std_logic := '0';
begin

  process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_i = '1' then
        shreg  <= (others => '0');
        mosi_r <= '0';
      elsif load_i = '1' then
        if CPHA = '0' then
          -- CPHA=0: MSB має бути на лінії ще до першого фронту SCK
          mosi_r <= data_i(DATA_WIDTH-1);
          shreg  <= data_i(DATA_WIDTH-2 downto 0) & '0';
        else
          -- CPHA=1: MSB з'явиться по першому передньому фронту SCK
          shreg  <= data_i;
        end if;
      elsif shift_i = '1' then
        -- Виставляємо черговий біт і зсуваємо регістр уліво
        mosi_r <= shreg(DATA_WIDTH-1);
        shreg  <= shreg(DATA_WIDTH-2 downto 0) & '0';
      end if;
    end if;
  end process;

  mosi_o <= mosi_r;

end architecture rtl;
