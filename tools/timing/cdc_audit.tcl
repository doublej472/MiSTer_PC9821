# tools/timing/cdc_audit.tcl: the fitted design's clock-domain crossings, for tools/fit/check_cdc_fit.py.
# Sourced by census.tcl (QUARTUS_POST_STA_TCL) after sdc_audit.tcl, with the SDCs loaded; writes into
# $out (output_files/census):
#   clock_transfers.txt  report_clock_transfers -setup: every clock pair with paths, and whether the
#                        constraints time it or cut it
#   metastability.txt    report_metastability: the synchroniser chains Quartus identified
#   check_timing.txt     check_timing: registers without a clock or with several
#   cdc.txt              one HDATA row per cdc_vector_handshake_continuous instance: the longest
#                        routed delay from its held word (data_hold_clk_in) to its destination
#                        register (data_out) at the slow corner. report_path measures the routing
#                        whatever the constraints say: the framework's clock groups cut these
#                        clk_sys -> CLK_AUDIO paths, so no constraint can bound them, and this is
#                        the measurement instead.
# Needs: $out and $worst_s_c (census.tcl).
set ::cdca_n 0
set cdca_fh [open $out/cdc.txt w]
puts $cdca_fh "# tools/timing/cdc_audit.tcl on [clock format [clock seconds] -gmt 1]"
set_operating_conditions $worst_s_c
update_timing_netlist
puts $cdca_fh "CORNER $worst_s_c"
if {[catch {report_clock_transfers -setup -file $out/clock_transfers.txt} err]} {
    puts $cdca_fh "ERROR clock_transfers $err"
}
if {[catch {report_metastability -nchains 100000 -file $out/metastability.txt} err]} {
    puts $cdca_fh "ERROR metastability $err"
}
if {[catch {check_timing -include {no_clock multiple_clock generated_clock} -file $out/check_timing.txt} err]} {
    puts $cdca_fh "ERROR check_timing $err"
}
set cdca_inst [dict create]
foreach_in_collection r [get_registers -nowarn {*|data_hold_clk_in[*]}] {
    set n [get_node_info -name $r]
    set i [string range $n 0 [expr {[string last {|data_hold_clk_in[} $n] - 1}]]
    dict incr cdca_inst $i
}
foreach i [lsort [dict keys $cdca_inst]] {
    set f $out/hdata_[incr ::cdca_n].txt
    if {[catch {report_path -from [get_registers "$i|data_hold_clk_in*"] -to [get_registers "$i|data_out*"] -npaths 1 -file $f} err]} {
        puts $cdca_fh "ERROR hdata $i $err"
        continue
    }
    puts $cdca_fh "HDATA $i [dict get $cdca_inst $i] [file tail $f]"
}
puts $cdca_fh "HDATAN [dict size $cdca_inst]"
close $cdca_fh
