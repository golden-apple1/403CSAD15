#!/usr/bin/env bash
# Синтез spi_master відкритими інструментами:
#   GHDL (VHDL -> netlist) -> Yosys (технологічне відображення) -> nextpnr (розміщення,
#   трасування, часовий аналіз Fmax).
# Цільові ПЛІС: Lattice iCE40UP5K (sg48) та iCE40HX8K (ct256); додатково - оцінка
# ресурсів для Xilinx 7-series (synth_xilinx, без часового аналізу).
set -euo pipefail
cd "$(dirname "$0")"

ghdl -a --std=08 ../src/spi_tx.vhd ../src/spi_rx.vhd ../src/spi_master.vhd
ghdl synth --std=08 --out=verilog spi_master > spi_master_synth.v

yosys -q -p "read_verilog spi_master_synth.v; synth_ice40 -top spi_master -json spi_ice40.json; tee -o util_ice40.txt stat"
yosys -q -p "read_verilog spi_master_synth.v; synth_xilinx -family xc7 -top spi_master; tee -o util_xc7.txt stat"

nextpnr-ice40 --up5k --package sg48  --json spi_ice40.json --freq 50 2> pnr_up5k.log
nextpnr-ice40 --hx8k --package ct256 --json spi_ice40.json --freq 50 2> pnr_hx8k.log

# Остання оцінка в лозі - після трасування (перша - попередня, до трасування)
for f in pnr_up5k.log pnr_hx8k.log; do
  echo "$f: $(grep "Max frequency for clock" "$f" | tail -1 | sed 's/.*: //')"
done
