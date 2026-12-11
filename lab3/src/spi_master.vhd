--------------------------------------------------------------------------------
-- spi_master.vhd
-- SPI Master (верхній рівень): керуючий автомат (FSM), дільник частоти для SCK,
-- керування лінією SS_n та генерація стробів для передавача (spi_tx) і
-- приймача (spi_rx).
--
-- Протокол: повнодуплексний SPI, MSB first, одне слово DATA_WIDTH біт за
-- транзакцію. Підтримуються всі чотири режими SPI (CPOL/CPHA задаються
-- generic-параметрами).
--
-- Частота SCK:  f_SCK = f_clk / (2 * CLK_DIV),  CLK_DIV >= 2.
--   Наприклад, f_clk = 50 МГц, CLK_DIV = 4  ->  f_SCK = 6.25 МГц.
--
-- Інтерфейс користувача:
--   * поки busy_o = '0', виставити tx_data_i і подати однотактовий start_i;
--   * busy_o = '1' на весь час транзакції;
--   * по завершенні на один такт піднімається done_o, а rx_data_o містить
--     слово, прийняте з MISO.
--
-- Стани FSM:
--   IDLE     - очікування start_i; SS_n = '1', SCK у стані спокою (= CPOL);
--   SETUP    - SS_n опущено, витримка півперіоду SCK перед першим фронтом
--              (час встановлення t_SU для slave, для CPHA=0 на MOSI вже MSB);
--   TRANSFER - генерація 2*DATA_WIDTH фронтів SCK, зсув/вибірка бітів;
--   HOLD     - витримка півперіоду SCK після останнього фронту перед
--              підняттям SS_n (час утримання t_HOLD);
--   DONE     - SS_n піднято, прийняте слово на виході, done_o = '1' (1 такт).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spi_master is
  generic (
    DATA_WIDTH : positive  := 8;    -- розрядність слова
    CLK_DIV    : positive  := 4;    -- кількість тактів clk на півперіод SCK (>= 2)
    CPOL       : std_logic := '0';  -- полярність: рівень SCK у стані спокою
    CPHA       : std_logic := '0'   -- фаза: 0 - вибірка по передньому фронту, 1 - по задньому
  );
  port (
    -- Системні сигнали
    clk_i     : in  std_logic;                               -- системний такт
    rst_i     : in  std_logic;                               -- синхронне скидання, активний '1'
    -- Інтерфейс користувача
    start_i   : in  std_logic;                               -- запуск транзакції (1 такт)
    tx_data_i : in  std_logic_vector(DATA_WIDTH-1 downto 0); -- слово для передачі
    rx_data_o : out std_logic_vector(DATA_WIDTH-1 downto 0); -- прийняте слово
    busy_o    : out std_logic;                               -- '1' - транзакція триває
    done_o    : out std_logic;                               -- '1' на 1 такт по завершенні
    -- Зовнішні лінії SPI
    sck_o     : out std_logic;                               -- тактовий сигнал SPI
    mosi_o    : out std_logic;                               -- Master Out, Slave In
    miso_i    : in  std_logic;                               -- Master In, Slave Out
    ss_n_o    : out std_logic                                -- вибір slave, активний '0'
  );
end entity spi_master;

architecture rtl of spi_master is

  type state_t is (IDLE, SETUP, TRANSFER, HOLD, DONE);
  signal state : state_t := IDLE;

  -- Дільник частоти: рахує такти clk усередині півперіоду SCK
  signal div_cnt  : natural range 0 to CLK_DIV-1 := 0;
  -- Лічильник фронтів SCK у транзакції: 0 .. 2*DATA_WIDTH-1
  signal edge_cnt : natural range 0 to 2*DATA_WIDTH-1 := 0;

  -- Внутрішній «фазовий» стан SCK (0 - стан спокою); на виході XOR з CPOL
  signal sck_phase : std_logic := '0';
  signal ss_n_r    : std_logic := '1';

  -- Одноциклові строби для підмодулів
  signal tx_load   : std_logic := '0';  -- завантажити слово в spi_tx
  signal tx_shift  : std_logic := '0';  -- виставити наступний біт на MOSI
  signal rx_sample : std_logic := '0';  -- зафіксувати біт з MISO
  signal rx_latch  : std_logic := '0';  -- видати прийняте слово
  signal done_r    : std_logic := '0';

  -- Признак кінця півперіоду SCK (спрацьовує раз на CLK_DIV тактів)
  signal half_tick : std_logic;

begin

  half_tick <= '1' when div_cnt = CLK_DIV-1 else '0';

  ------------------------------------------------------------------------------
  -- Керуючий автомат (FSM) разом із дільником частоти та генерацією стробів
  ------------------------------------------------------------------------------
  fsm : process (clk_i)
    variable leading : boolean;  -- поточний фронт SCK є переднім (leading)
  begin
    if rising_edge(clk_i) then
      -- Строби за замовчуванням неактивні (тривалість - 1 такт)
      tx_load   <= '0';
      tx_shift  <= '0';
      rx_sample <= '0';
      rx_latch  <= '0';
      done_r    <= '0';

      if rst_i = '1' then
        state     <= IDLE;
        div_cnt   <= 0;
        edge_cnt  <= 0;
        sck_phase <= '0';
        ss_n_r    <= '1';
      else
        -- Дільник частоти працює лише під час активної транзакції
        if state = SETUP or state = TRANSFER or state = HOLD then
          if half_tick = '1' then
            div_cnt <= 0;
          else
            div_cnt <= div_cnt + 1;
          end if;
        else
          div_cnt <= 0;
        end if;

        case state is

          when IDLE =>
            ss_n_r    <= '1';
            sck_phase <= '0';
            if start_i = '1' then
              ss_n_r   <= '0';     -- вибираємо slave
              tx_load  <= '1';     -- завантажуємо слово у передавач
              edge_cnt <= 0;
              state    <= SETUP;
            end if;

          when SETUP =>
            -- Витримка півперіоду між спадом SS_n і першим фронтом SCK
            if half_tick = '1' then
              state <= TRANSFER;
            end if;

          when TRANSFER =>
            if half_tick = '1' then
              -- Формуємо черговий фронт SCK
              sck_phase <= not sck_phase;
              -- Парні фронти (0, 2, 4, ...) - передні, непарні - задні
              leading := (edge_cnt mod 2 = 0);

              if CPHA = '0' then
                -- CPHA=0: вибірка по передньому фронту, зміна даних - по задньому
                if leading then
                  rx_sample <= '1';
                elsif edge_cnt /= 2*DATA_WIDTH-1 then
                  tx_shift <= '1';   -- після останнього фронту зсувати вже нічого
                end if;
              else
                -- CPHA=1: зміна даних по передньому фронту, вибірка - по задньому
                if leading then
                  tx_shift <= '1';
                else
                  rx_sample <= '1';
                end if;
              end if;

              if edge_cnt = 2*DATA_WIDTH-1 then
                state <= HOLD;     -- усі 2*DATA_WIDTH фронтів сформовано
              else
                edge_cnt <= edge_cnt + 1;
              end if;
            end if;

          when HOLD =>
            -- Витримка півперіоду після останнього фронту SCK
            if half_tick = '1' then
              ss_n_r   <= '1';     -- звільняємо slave
              rx_latch <= '1';     -- останній біт уже в регістрі приймача
              state    <= DONE;
            end if;

          when DONE =>
            done_r <= '1';
            state  <= IDLE;

        end case;
      end if;
    end if;
  end process fsm;

  ------------------------------------------------------------------------------
  -- Передавач (MOSI)
  ------------------------------------------------------------------------------
  u_tx : entity work.spi_tx
    generic map (
      DATA_WIDTH => DATA_WIDTH,
      CPHA       => CPHA
    )
    port map (
      clk_i   => clk_i,
      rst_i   => rst_i,
      load_i  => tx_load,
      shift_i => tx_shift,
      data_i  => tx_data_i,
      mosi_o  => mosi_o
    );

  ------------------------------------------------------------------------------
  -- Приймач (MISO)
  ------------------------------------------------------------------------------
  u_rx : entity work.spi_rx
    generic map (
      DATA_WIDTH => DATA_WIDTH
    )
    port map (
      clk_i    => clk_i,
      rst_i    => rst_i,
      miso_i   => miso_i,
      sample_i => rx_sample,
      latch_i  => rx_latch,
      data_o   => rx_data_o
    );

  -- Вихідні сигнали
  sck_o  <= sck_phase xor CPOL;   -- у стані спокою SCK = CPOL
  ss_n_o <= ss_n_r;
  busy_o <= '0' when state = IDLE else '1';
  done_o <= done_r;

end architecture rtl;
