#!/bin/bash
# same synthesis, then opens the Genus GUI for the schematic
[ -z "$SAED_LIB_DIR" ] && { echo "source setup.sh first"; exit 1; }
mkdir -p logs reports outputs
genus -gui -files syn/run_gui.tcl -log logs/genus_gui
