set_db init_lib_search_path $env(SAED_LIB_DIR)
set_db library $env(SAED_LIB)
set_db hdl_search_path rtl

read_hdl ddr_controller.v
elaborate ddr_controller_top
check_design -unresolved > reports/check_design.rpt

read_sdc syn/ddr.sdc

set_db syn_generic_effort medium
set_db syn_map_effort medium
set_db syn_opt_effort medium

syn_generic
syn_map
syn_opt

report_timing > reports/timing.rpt
report_area   > reports/area.rpt
report_gates  > reports/gates.rpt
report_power  > reports/power.rpt
report_qor    > reports/qor.rpt

write_hdl > outputs/ddr_controller_netlist.v
write_sdc > outputs/ddr_controller.sdc
write_sdf -timescale ns > outputs/ddr_controller.sdf
