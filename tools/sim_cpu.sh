#!/bin/sh
# Simula la CPU 6510: GHDL converte il VHDL in Verilog, Icarus esegue.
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
     { print }' $W/cpu_raw.v > $W/cpu.v

iverilog -g2005 -s tb_C64_CPU -o $W/tb $W/cpu.v C64_CPU_TEST.v VIC_TEXT.v ../sim/tb_C64_CPU.v
cp cpu_test.hex charset.hex $W/
(cd $W && vvp -n tb)
[ -z "$SALVA" ] || cp $W/frame.ppm "$SALVA"
