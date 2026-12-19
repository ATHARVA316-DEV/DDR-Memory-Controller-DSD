#!/bin/bash
# gate-level simulation of the Genus netlist with SAED 90nm cells
#   ./run_gls.sh        functional GLS (cell delays, no SDF)
#   ./run_gls.sh sdf    with SDF back-annotation from Genus
[ -z "$SAED_VERILOG" ] && { echo "source setup.sh first"; exit 1; }
[ -f outputs/ddr_controller_netlist.v ] || { echo "run ./run_syn.sh first"; exit 1; }
mkdir -p logs
EXTRA="-notimingchecks"
[ "$1" = "sdf" ] && EXTRA="-define SDF"
xrun -64bit -timescale 1ns/1ps -define GLS $EXTRA \
     outputs/ddr_controller_netlist.v -v "$SAED_VERILOG" tb/tb_ddr.v \
     -top tb_ddr -access +rwc -input scripts/probe_gls.tcl -l logs/gls.log
grep "RESULT" logs/gls.log
