DDR4 memory controller - Cadence flow (Xcelium, Genus, SAED 90nm)

  rtl/ddr_controller.v   design, top module ddr_controller_top
  tb/tb_ddr.v            testbench, top module tb_ddr

1. setup
   source your Cadence environment (xrun, simvision, genus, imc on PATH)
   ./find_saed.sh                 shows where saed90nm*.lib and saed90nm.v are
   edit setup.sh (bash) or setup.csh (csh) with those paths, then source it

2. RTL simulation                 ./run_sim.sh      -> logs/sim.log, waves.shm
   in SimVision                   ./run_gui.sh      (click Run)
   view saved waves               simvision waves.shm
   expected last lines: RESULT: PASS

3. synthesis (Genus + SAED 90nm)  ./run_syn.sh
   reports/timing.rpt area.rpt gates.rpt power.rpt qor.rpt
   outputs/ddr_controller_netlist.v .sdc .sdf
   schematic                      ./run_syn_gui.sh  (Genus GUI opens after synthesis)

4. gate-level simulation          ./run_gls.sh      -> logs/gls.log, waves_gls.shm
   with SDF delays                ./run_gls.sh sdf
   in SimVision                   ./run_gls_gui.sh
   view saved waves               simvision waves_gls.shm

5. code coverage (optional)       ./run_cov.sh      -> reports/cov_summary.txt, reports/cov_html/

make sim / gui / syn / syn_gui / gls / gls_sdf / cov / clean do the same.

Notes
- Genus needs the liberty (.lib) file, not the Synopsys .db.
- The power-up wait is 200/500 cycles (DDR4_FAST_INIT in the RTL) so RTL and
  GLS finish quickly. Remove that define for real 200 us / 500 us timing.
- Clock is 10 ns (syn/ddr.sdc and the testbench).
- "permission denied": chmod +x *.sh     "bad interpreter": dos2unix *.sh
- scripts/check/ has the Python checks used on the RTL:
  python3 scripts/check/check_rtl.py rtl/ddr_controller.v tb/tb_ddr.v
