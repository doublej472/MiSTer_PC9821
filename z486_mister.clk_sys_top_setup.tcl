project_open z486_mister -revision z486_mister
create_timing_netlist
read_sdc
update_timing_netlist
# clk_sys is PLL output 0: general[0] in the General PLL, cyclonev_pll|counter[0] in the
# dynamic-phase-shift one (tools/fit/profile_gen.py, pll_counter).
set clk [get_clocks -nowarn {emu|pll|pll_inst|altera_pll_i|general[0]*|divclk emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter*|divclk}]
if {[get_collection_size $clk] != 1} {
    error "clk_sys (PLL output 0) not found: [get_collection_size $clk] clocks matched"
}
report_timing -setup -from_clock $clk -to_clock $clk -npaths 80 -detail full_path -file output_files/z486_mister.clk_sys_top_setup.rpt -panel_name {clk_sys Top Setup Paths}
project_close
