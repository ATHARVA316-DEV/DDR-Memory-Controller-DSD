#!/bin/bash
# code coverage on the controller only, report with IMC
mkdir -p logs reports
xrun -64bit -f scripts/files.f -top tb_ddr -access +rwc \
     -coverage b:e:f:t -covdut ddr_controller_top \
     -covworkdir cov_work -covscope ddr -covtest test1 -covoverwrite \
     -l logs/cov.log
grep "RESULT" logs/cov.log
imc -exec scripts/cov_report.tcl -logfile logs/imc.log
echo
cat reports/cov_summary.txt
echo
echo "html report: reports/cov_html/index.html"
echo "imc gui:     imc -load cov_work/ddr/test1"
