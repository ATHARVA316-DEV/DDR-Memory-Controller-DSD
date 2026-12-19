#!/bin/bash
[ -z "$SAED_VERILOG" ] && { echo "source setup.sh first"; exit 1; }
mkdir -p logs
xrun -64bit -define GLS -notimingchecks \
     outputs/ddr_controller_netlist.v -v "$SAED_VERILOG" tb/tb_ddr.v \
     -top tb_ddr -access +rwc -gui -l logs/gls_gui.log
