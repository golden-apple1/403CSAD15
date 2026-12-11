--------------------------------------------------------------------------------
-- tb_spi_master.vhd
-- Тестбенч для spi_master. Імітує зовнішнє середовище:
--   * генерує системний такт CLK (50 МГц) і сигнал скидання RESET;
--   * подає тестові слова на вхід передавача (tx_data_i) і запускає транзакції;
--   * містить поведінкову модель SPI Slave, яка:
--       - приймає біти з MOSI (перевірка передавача Tx),
--       - видає свої тестові слова на MISO (перевірка приймача Rx);
--   * автоматично порівнює дані в обидва боки та виводить підсумок.
--
-- Режим SPI задається generic-параметрами TB_CPOL / TB_CPHA, тож один і той
-- самий тестбенч перевіряє всі чотири режими (запуск з -gTB_CPOL=.. -gTB_CPHA=..).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_spi_master is
  generic (
    TB_CPOL : std_logic := '0';
    TB_CPHA : std_logic := '0'
  );
end entity tb_spi_master;

architecture sim of tb_spi_master is

  constant DATA_WIDTH : positive := 8;
  constant CLK_DIV    : positive := 4;        -- f_SCK = 50 МГц / 8 = 6.25 МГц
  constant CLK_PERIOD : time     := 20 ns;    -- 50 МГц

  -- Тестові вектори: що передає Master і що відповідає Slave
  type byte_array_t is array (natural range <>) of std_logic_vector(DATA_WIDTH-1 downto 0);
  constant MASTER_TX : byte_array_t := (x"A5", x"3C", x"FF", x"00", x"5A", x"81");
  constant SLAVE_TX  : byte_array_t := (x"96", x"C3", x"01", x"80", x"7E", x"FF");
  constant N_WORDS   : natural := MASTER_TX'length;

  -- Сигнали DUT
  signal clk     : std_logic := '0';
  signal rst     : std_logic := '1';
  signal start   : std_logic := '0';
  signal tx_data : std_logic_vector(DATA_WIDTH-1 downto 0) := (others => '0');
  signal rx_data : std_logic_vector(DATA_WIDTH-1 downto 0);
  signal busy    : std_logic;
  signal done    : std_logic;
  signal sck     : std_logic;
  signal mosi    : std_logic;
  signal miso    : std_logic := 'Z';
  signal ss_n    : std_logic;

  -- Що прийняла модель Slave (для перевірки передавача) і лічильник помилок
  signal slave_rx    : byte_array_t(0 to N_WORDS-1) := (others => (others => '0'));
  signal sim_done    : boolean := false;

  -- Допоміжна функція: шістнадцятковий рядок для повідомлень
  function to_hex(v : std_logic_vector) return string is
    constant HEX : string(1 to 16) := "0123456789ABCDEF";
    variable s   : string(1 to v'length/4);
    variable n   : natural;
  begin
    for i in s'range loop
      n := to_integer(unsigned(v(v'left - (i-1)*4 downto v'left - (i-1)*4 - 3)));
      s(i) := HEX(n+1);
    end loop;
    return s;
  end function;

begin

  ------------------------------------------------------------------------------
  -- Тестований модуль (DUT)
  ------------------------------------------------------------------------------
  dut : entity work.spi_master
    generic map (
      DATA_WIDTH => DATA_WIDTH,
      CLK_DIV    => CLK_DIV,
      CPOL       => TB_CPOL,
      CPHA       => TB_CPHA
    )
    port map (
      clk_i     => clk,
      rst_i     => rst,
      start_i   => start,
      tx_data_i => tx_data,
      rx_data_o => rx_data,
      busy_o    => busy,
      done_o    => done,
      sck_o     => sck,
      mosi_o    => mosi,
      miso_i    => miso,
      ss_n_o    => ss_n
    );

  ------------------------------------------------------------------------------
  -- Генерація тактового сигналу
  ------------------------------------------------------------------------------
  clk <= not clk after CLK_PERIOD/2 when not sim_done else '0';

  ------------------------------------------------------------------------------
  -- Поведінкова модель SPI Slave
  -- Передній (leading) фронт SCK: для CPOL=0 - наростаючий, для CPOL=1 - спадний.
  ------------------------------------------------------------------------------
  slave_model : process
    variable tx_word : std_logic_vector(DATA_WIDTH-1 downto 0);
    variable rx_word : std_logic_vector(DATA_WIDTH-1 downto 0);

    -- Очікування переднього / заднього фронту SCK у поточному режимі
    procedure wait_leading is
    begin
      if TB_CPOL = '0' then wait until rising_edge(sck); else wait until falling_edge(sck); end if;
    end procedure;
    procedure wait_trailing is
    begin
      if TB_CPOL = '0' then wait until falling_edge(sck); else wait until rising_edge(sck); end if;
    end procedure;
  begin
    for w in 0 to N_WORDS-1 loop
      miso <= 'Z';                       -- slave не вибраний - лінія в Z
      wait until ss_n = '0';
      tx_word := SLAVE_TX(w);

      for b in DATA_WIDTH-1 downto 0 loop
        if TB_CPHA = '0' then
          -- CPHA=0: біт виставляється до переднього фронту, читається по ньому
          miso <= tx_word(b);
          wait_leading;
          rx_word(b) := mosi;
          wait_trailing;
        else
          -- CPHA=1: біт виставляється по передньому фронту, читається по задньому
          wait_leading;
          miso <= tx_word(b);
          wait_trailing;
          rx_word(b) := mosi;
        end if;
      end loop;

      wait until ss_n = '1';
      slave_rx(w) <= rx_word;
    end loop;
    miso <= 'Z';
    wait;
  end process slave_model;

  ------------------------------------------------------------------------------
  -- Стимули Master та перевірка результатів
  ------------------------------------------------------------------------------
  stimulus : process
    variable errors : natural := 0;
  begin
    report "=== SPI test: CPOL=" & std_logic'image(TB_CPOL) &
           " CPHA=" & std_logic'image(TB_CPHA) & " ===";

    -- Скидання
    rst <= '1';
    wait for 5 * CLK_PERIOD;
    wait until rising_edge(clk);
    rst <= '0';
    wait for 3 * CLK_PERIOD;

    -- Контроль стану спокою ліній після скидання
    assert ss_n = '1' report "SS_n is not high after reset" severity error;
    assert sck = TB_CPOL report "SCK is not at idle level (CPOL) after reset" severity error;

    for w in 0 to N_WORDS-1 loop
      -- Запуск транзакції
      wait until rising_edge(clk);
      tx_data <= MASTER_TX(w);
      start   <= '1';
      wait until rising_edge(clk);
      start   <= '0';

      -- Очікування завершення
      wait until rising_edge(clk) and done = '1';

      -- Перевірка приймача (Rx): Master мав прийняти слово від Slave
      if rx_data = SLAVE_TX(w) then
        report "Word " & integer'image(w) & ": Master RX = 0x" & to_hex(rx_data) & "  OK";
      else
        report "Word " & integer'image(w) & ": Master RX = 0x" & to_hex(rx_data) &
               ", expected 0x" & to_hex(SLAVE_TX(w)) severity error;
        errors := errors + 1;
      end if;

      -- Перевірка передавача (Tx): Slave мав прийняти слово від Master
      wait for 1 ns;
      if slave_rx(w) = MASTER_TX(w) then
        report "Word " & integer'image(w) & ": Slave  RX = 0x" & to_hex(slave_rx(w)) & "  OK";
      else
        report "Word " & integer'image(w) & ": Slave  RX = 0x" & to_hex(slave_rx(w)) &
               ", expected 0x" & to_hex(MASTER_TX(w)) severity error;
        errors := errors + 1;
      end if;

      -- Пауза між транзакціями
      wait for 10 * CLK_PERIOD;
    end loop;

    -- Підсумок
    if errors = 0 then
      report "TEST PASSED: " & integer'image(2*N_WORDS) & " checks, 0 errors";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;

    sim_done <= true;
    wait;
  end process stimulus;

end architecture sim;
