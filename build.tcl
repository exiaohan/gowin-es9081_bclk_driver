set here [file normalize [file dirname [info script]]]
cd $here
open_project [file join $here es9081_bclk_only.gprj]
set_option -top_module es9081_bclk_only_top
set_option -include_path [file join $here src]
set_option -correct_hold_violation 1
set_option -place_option 3
set_option -route_option 2
set_option -gen_verilog_sim_netlist 1
run all
