#!/bin/bash
# opens SimVision, press Run (or type "run" in the console)
mkdir -p logs
xrun -64bit -f scripts/files.f -top tb_ddr -access +rwc -linedebug \
     -gui -input scripts/probe_gui.tcl -l logs/gui.log
