#!/bin/bash
# Genus + SAED 90nm. source setup.sh first
[ -z "$SAED_LIB_DIR" ] && { echo "source setup.sh first"; exit 1; }
mkdir -p logs reports outputs
genus -files syn/run_batch.tcl -log logs/genus
ls -l reports outputs
