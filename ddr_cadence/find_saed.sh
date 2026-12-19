#!/bin/bash
# finds the SAED 90nm liberty and verilog files, copy the paths into setup.sh / setup.csh
for d in /home /opt /tools /cad /usr/local /eda "$HOME"; do
    [ -d "$d" ] && find "$d" \( -iname "saed90nm*.lib" -o -iname "saed90nm*.v" \) 2>/dev/null
done | sort -u
