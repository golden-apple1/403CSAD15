--------------------------------------------------------------------------------
-- spi_rx.vhd
-- Приймач (Rx) SPI Master: послідовно-паралельний зсувний регістр для лінії MISO.
--
-- Біти приймаються старшим уперед (MSB first). Момент вибірки (семплювання)
-- задає керуючий автомат spi_master стробом sample_i: для CPHA=0 це передні
-- фронти SCK, для CPHA=1 — задні. Лінія MISO попередньо проходить через
-- двотригерний синхронізатор, щоб уникнути метастабільності (сигнал приходить
-- від зовнішнього пристрою).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity spi_rx is
  generic (
    DATA_WIDTH : positive := 8     -- розрядність слова, що приймається
  );
  port (
    clk_i    : in  std_logic;                               -- системний такт
    rst_i    : in  std_logic;                               -- синхронне скидання, активний '1'
    miso_i   : in  std_logic;                               -- послідовний вхід MISO
    sample_i : in  std_logic;                               -- строб: зафіксувати біт з MISO
    latch_i  : in  std_logic;                               -- строб: передати слово на вихід
    data_o   : out std_logic_vector(DATA_WIDTH-1 downto 0)  -- прийняте слово
  );
end entity spi_rx;

architecture rtl of spi_rx is
  signal miso_meta : std_logic := '0';  -- 1-й ступінь синхронізатора
  signal miso_sync : std_logic := '0';  -- 2-й ступінь синхронізатора
  signal shreg     : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
  signal data_r    : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
begin

  process (clk_i)
  begin
    if rising_edge(clk_i) then
      -- Синхронізатор: MISO -> miso_meta -> miso_sync
      miso_meta <= miso_i;
      miso_sync <= miso_meta;

      if rst_i = '1' then
        shreg  <= (others => '0');
        data_r <= (others => '0');
      else
        if sample_i = '1' then
          -- Зсув уліво: новий біт заходить у молодший розряд
          shreg <= shreg(DATA_WIDTH-2 downto 0) & miso_sync;
        end if;
        if latch_i = '1' then
          -- Кінець транзакції: прийняте слово стає доступним на виході
          data_r <= shreg;
        end if;
      end if;
    end if;
  end process;

  data_o <= data_r;

end architecture rtl;
