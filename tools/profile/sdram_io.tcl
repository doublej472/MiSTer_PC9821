# tools/profile/sdram_io.tcl: post-fit multi-corner STA pass run by tools/build.py after every
# successful fit. Writes two files (both parsed by tools/profile/fit_metrics.py):
#   1. output_files/sdram_io.txt: SDRAM pin interface worst slacks at every timing corner:
#        corner=<name> out_setup=<ns> out_hold=<ns> in_setup=<ns> in_hold=<ns>
#   2. output_files/multicorner_sta.txt: 4-corner hold, removal, minimum pulse width, and
#      clk_sys <-> clk_vid max-delay worst slacks across every clock in the design:
#        corner=<name> hold_min=<ns> hold_clk=<clk> removal_min=<ns> removal_clk=<clk>
#        mpw_min=<ns> mpw_clk=<clk> vid_cdc_setup=<ns>
project_open z486_mister -revision z486_mister
create_timing_netlist
read_sdc
update_timing_netlist
file mkdir output_files

set sdp [get_clocks {PC9821_SDRAM_CLK}]
set clk_sys [get_clocks {emu|pll|pll_inst|altera_pll_i|*|divclk}]
set clk_vid [get_clocks {*vpll|vpll_inst|altera_pll_i|*[0].*|divclk}]
# Core clock is output 0 (general[0] or counter[0]); exclude output 1 (SDRAM pin clock).
set clk_sys_0 [get_clocks -nowarn {emu|pll|pll_inst|altera_pll_i|general[0]*|divclk}]
if {[get_collection_size $clk_sys_0] == 0} {
  set clk_sys_0 [get_clocks {emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].*|divclk}]
}

set fh [open output_files/sdram_io.txt w]
set mfh [open output_files/multicorner_sta.txt w]

proc pc9821_worst {kind dir clk} {
  set r [report_timing $kind $dir $clk -npaths 1 -nworst 1 -quiet]
  if {[lindex $r 0] == 0} { return na }
  return [lindex $r 1]
}

proc pc9821_worst_between {kind from_clk to_clk} {
  set r [report_timing $kind -from_clock $from_clk -to_clock $to_clk -npaths 1 -nworst 1 -quiet]
  if {[lindex $r 0] == 0} { return na }
  return [lindex $r 1]
}

proc pc9821_short_clk {name} {
  if {[string first "pll_hdmi" $name] >= 0} {
    if {[string first "vcoph" $name] >= 0} { return "pll_hdmi_vco" }
    return "pll_hdmi"
  }
  if {[string first "pll_audio" $name] >= 0} {
    if {[string first "vcoph" $name] >= 0} { return "pll_audio_vco" }
    return "pll_audio"
  }
  if {[string first "vpll" $name] >= 0} {
    if {[string first "vcoph" $name] >= 0} { return "clk_vid_vco" }
    return "clk_vid"
  }
  if {[string first "general\[0\]" $name] >= 0 || [string first "counter\[0\]" $name] >= 0} {
    if {[string first "vcoph" $name] >= 0} { return "clk_sys_vco" }
    return "clk_sys"
  }
  if {[string first "general\[1\]" $name] >= 0 || [string first "counter\[1\]" $name] >= 0} {
    return "clk_sdram_pin"
  }
  set parts [split $name "|"]
  return [lindex $parts end]
}

proc pc9821_worst_all_clocks {kind} {
  set best_val "na"
  set best_clk "none"
  foreach_in_collection c [get_clocks *] {
    set cname [get_clock_info -name $c]
    set r [report_timing $kind -to_clock $c -npaths 1 -nworst 1 -quiet]
    if {[lindex $r 0] == 0} { continue }
    set v [lindex $r 1]
    if {$best_val eq "na" || $v < $best_val} {
      set best_val $v
      set best_clk [pc9821_short_clk $cname]
    }
  }
  return [list $best_val $best_clk]
}

proc pc9821_worst_mpw {} {
  set best_val "na"
  set best_clk "none"
  foreach row [get_clock_domain_info -mpw] {
    set cname [lindex $row 0]
    set v [lindex $row 1]
    if {![string is double -strict $v]} { continue }
    if {$best_val eq "na" || $v < $best_val} {
      set best_val $v
      set best_clk [pc9821_short_clk $cname]
    }
  }
  return [list $best_val $best_clk]
}

foreach c [get_available_operating_conditions] {
  set_operating_conditions $c
  update_timing_netlist
  set os [pc9821_worst -setup -to_clock $sdp]
  set oh [pc9821_worst -hold -to_clock $sdp]
  set is [pc9821_worst -setup -from_clock $sdp]
  set ih [pc9821_worst -hold -from_clock $sdp]
  puts $fh "corner=$c out_setup=$os out_hold=$oh in_setup=$is in_hold=$ih"

  lassign [pc9821_worst_all_clocks -hold] h_min h_clk
  lassign [pc9821_worst_all_clocks -removal] r_min r_clk
  lassign [pc9821_worst_mpw] m_min m_clk
  set s2v [pc9821_worst_between -setup $clk_sys_0 $clk_vid]
  set v2s [pc9821_worst_between -setup $clk_vid $clk_sys_0]
  if {$s2v eq "na"} {
    set vid_cdc $v2s
  } elseif {$v2s eq "na"} {
    set vid_cdc $s2v
  } else {
    set vid_cdc [expr {$s2v < $v2s ? $s2v : $v2s}]
  }
  puts $mfh "corner=$c hold_min=$h_min hold_clk=$h_clk removal_min=$r_min removal_clk=$r_clk mpw_min=$m_min mpw_clk=$m_clk vid_cdc_setup=$vid_cdc"
}
close $fh
close $mfh
project_close
