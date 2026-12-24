#!/bin/sh
# Simula il sistema completo: GHDL converte il VHDL in Verilog,
# Verilator esegue.
# Con le ROM:  ROMS=cartella SALVA=/percorso/frame.ppm sh tools/sim_cpu.sh
set -e
cd "$(dirname "$0")/../fpga/projects/MKRVIDOR4000_c64/rtl"
W=$(mktemp -d)
O="--std=08 -fsynopsys --workdir=$W"
T=../../../ip/T65

ghdl -a $O $T/T65_Pack.vhd $T/T65_ALU.vhd $T/T65_MCode.vhd $T/T65.vhd CPU_6510.vhd
ghdl synth $O --out=verilog CPU_6510 > $W/cpu_raw.v

# GHDL ripete alcune dichiarazioni (VHDL ignora maiuscole/minuscole): le toglie
awk '/^module/ { split("", seen) }
     /^  wire .*;$/ { if (seen[$0]++) next }
     /^  assign [a-z0-9_]+ = [a-z0-9_]+; / { if ($2 ";" == $4) next }
     { print }' $W/cpu_raw.v > $W/cpu.v95

# Verilator: molto piu' veloce di Icarus su milioni di cicli
FAST=0
[ -z "$ROMS" ] || FAST=1
verilator --binary --timing -j 2 --top-module tb_C64_CPU -Wno-fatal -GFAST=$FAST \
    +1364-2005ext+v95 --Mdir $W/obj -o tb $W/cpu.v95 C64_CORE.v ROM_LOADER.v KEYBOARD.v C64_RAM.v SDRAM_CTRL.v \
    VIC_TEXT.v VIC_FETCH.v ../sim/tb_SDRAM_CTRL.v ../sim/tb_C64_CPU.v > $W/verilator.log 2>&1 \
    || { cat $W/verilator.log; exit 1; }
ARG=
if [ -n "$ROMS" ]; then
    cat "$ROMS/basic.rom" "$ROMS/kernal.rom" "$ROMS/chargen.rom" |
        od -An -v -tx1 | tr -s ' ' '\n' | sed '/^$/d' > $W/rom.hex
    ARG=+rom=rom.hex
fi
(cd $W && ./obj/tb $ARG)
[ -z "$SALVA" ] || cp $W/frame.ppm "$SALVA"
