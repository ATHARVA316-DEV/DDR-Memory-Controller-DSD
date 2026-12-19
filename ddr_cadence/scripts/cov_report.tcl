load -run cov_work/ddr/test1
report -summary -metrics all -all -out reports/cov_summary.txt
report_metrics -out reports/cov_html -overwrite -detail -metrics all -title ddr_controller
exit
