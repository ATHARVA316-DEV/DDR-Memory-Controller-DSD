#!/bin/bash
# batch simulation, waves in waves.shm
mkdir -p logs
xrun -64bit -f scripts/files.f -top tb_ddr -access +rwc \
     -input scripts/probe.tcl -l logs/sim.log
grep "RESULT" logs/sim.log
