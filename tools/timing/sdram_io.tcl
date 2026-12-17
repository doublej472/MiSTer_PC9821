# tools/timing/sdram_io.tcl: the SDRAM pin interface's worst slacks at EVERY timing corner, run by
# tools/build.py after every successful fit into output_files/sdram_io.txt (parsed by
# tools/fit/fit_metrics.py, gated by tools/fit/seed_sweep.py --min-sdram-io). Output, one line per corner:
#   corner=<name> out_setup=<ns> out_hold=<ns> in_setup=<ns> in_hold=<ns>   (`na` where a group has no path)
project_open z486_mister -revision z486_mister
create_timing_netlist
read_sdc
update_timing_netlist
file mkdir output_files
set sdp [get_clocks {PC9821_SDRAM_CLK}]
set fh [open output_files/sdram_io.txt w]
proc pc9821_worst {kind dir clk} {
  set r [report_timing $kind $dir $clk -npaths 1 -nworst 1 -quiet]
  if {[lindex $r 0] == 0} { return na }
  return [lindex $r 1]
}
foreach c [get_available_operating_conditions] {
  set_operating_conditions $c
  update_timing_netlist
  set os [pc9821_worst -setup -to_clock $sdp]
  set oh [pc9821_worst -hold -to_clock $sdp]
  set is [pc9821_worst -setup -from_clock $sdp]
  set ih [pc9821_worst -hold -from_clock $sdp]
  puts $fh "corner=$c out_setup=$os out_hold=$oh in_setup=$is in_hold=$ih"
}
close $fh
project_close
