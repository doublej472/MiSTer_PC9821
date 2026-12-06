# tools/timing/cen_census.tcl: the clock-enable census, sourced by tools/timing/census.tcl; writes
# $out/ena_paths.tsv (read by tools/timing/cen_census.py). Needs: $out, $sys (the clk_sys clock collection).

set CEN_DEPTH 48
set CEN_CAP 128

proc cen_nm {n} { return [get_node_info -name $n] }

proc cen_ctl {r suffix} {
    foreach e [get_node_info -synch_edges $r] {
        set s [get_edge_info -src $e]
        if {[string match "*|$suffix" [cen_nm $s]]} {
            set ed [get_node_info -synch_edges $s]
            if {[llength $ed] == 0} { return "<const>" }
            return [get_edge_info -src [lindex $ed 0]]
        }
    }
    return ""
}

array set cen_cone {}
proc cen_keepers {drv} {
    global cen_cone CEN_DEPTH CEN_CAP
    if {[info exists cen_cone($drv)]} { return $cen_cone($drv) }
    set out {}; set seen [dict create]; set front [list $drv]; set depth 0; set cut 0
    while {[llength $front]} {
        if {$depth >= $CEN_DEPTH || [llength $out] >= $CEN_CAP} { set cut 1; break }
        set nf {}
        foreach n $front {
            if {[dict exists $seen $n]} continue
            dict set seen $n 1
            set name [cen_nm $n]
            if {[get_node_info -type $n] eq "reg" || [string match {*|q} $name] ||
                [string match {*portadataout*} $name] || [string match {*portbdataout*} $name]} {
                lappend out $name; continue
            }
            foreach e [get_node_info -synch_edges $n] { lappend nf [get_edge_info -src $e] }
        }
        set front $nf; incr depth
    }
    set res [join [lsort -unique $out] ","]
    if {$cut} { append res ",+" }
    set cen_cone($drv) $res
    return $res
}

array set cen_reg {}
proc cen_info {r} {
    global cen_reg
    set k [cen_nm $r]
    if {[info exists cen_reg($k)]} { return $cen_reg($k) }
    if {[get_node_info -type $r] ne "reg"} { set cen_reg($k) [list "-" "-" "-" "-"]; return $cen_reg($k) }
    set res {}
    set ena [cen_ctl $r ena]
    foreach d [list $ena [cen_ctl $r sclr] [cen_ctl $r sload]] {
        if {$d eq "" || $d eq "<const>"} { lappend res $d } else { lappend res [cen_nm $d] }
    }
    if {$ena ne "" && $ena ne "<const>"} { lappend res [cen_keepers $ena] } else { lappend res "" }
    set cen_reg($k) $res
    return $res
}

set cen_fh [open $out/ena_paths.tsv w]
puts $cen_fh "# slack\tfrom\tto\tfrom_ena\tto_ena\tfrom_sclr\tto_sclr\tfrom_sload\tto_sload\tfrom_cone\tto_cone"
foreach_in_collection p [get_timing_paths -setup -from_clock $sys -to_clock $sys -npaths 100000 -nworst 1 -less_than_slack 0] {
    set s [get_path_info -from $p]; set d [get_path_info -to $p]
    set si [cen_info $s]; set di [cen_info $d]
    puts $cen_fh [join [list [get_path_info -slack $p] [cen_nm $s] [cen_nm $d] \
        [lindex $si 0] [lindex $di 0] [lindex $si 1] [lindex $di 1] [lindex $si 2] [lindex $di 2] \
        [lindex $si 3] [lindex $di 3]] "\t"]
}
close $cen_fh
