#!/usr/bin/env bash
# Компіляція та симуляція spi_master у GHDL для всіх чотирьох режимів SPI.
# Результат: звіт у консолі та файли осцилограм mode<CPOL><CPHA>.vcd
# (відкриваються в GTKWave: gtkwave mode00.vcd).
set -euo pipefail
cd "$(dirname "$0")"

ghdl -a --std=08 ../src/spi_tx.vhd ../src/spi_rx.vhd ../src/spi_master.vhd ../tb/tb_spi_master.vhd
ghdl -e --std=08 tb_spi_master

for mode in 00 01 10 11; do
  cpol=${mode:0:1}; cpha=${mode:1:1}
  ghdl -r --std=08 tb_spi_master -gTB_CPOL="'$cpol'" -gTB_CPHA="'$cpha'" --vcd="mode$mode.vcd"
done
