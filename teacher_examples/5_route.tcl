open_mw_lib ./my_design.mw
open_mw_cel ${top_design}

catch {set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/AO*]}
catch {set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/OA*]}

set_separate_process_options -placement false
set_route_zrt_detail_options -insert_diodes_during_routing false

remove_ideal_network -all
set_propagated_clock [all_clocks]
set_fix_hold [all_clocks]

### setting if the design have special requirment ####
#source ./script/common_optimization_settings_icc.tcl
#source ./script/common_placement_settings.tcl
#source ./script/common_post_cts_timing_settings.tcl

report_constraint -all > ./report/5_timing_before_route.rpt


clock_opt -only_hold_time

verify_pg_nets

preroute_standard_cells -remove_floating_pieces

verify_pg_nets

set_route_zrt_common_options -post_detail_route_redundant_via_insertion medium

set_route_zrt_detail_options -optimize_wire_via_effort_level medium

# route guide not used in macro flow

route_opt -initial_route_only

route_opt -skip_initial_route -power

### DRC 
verify_zrt_route > ./report/5_route_DRC.rpt

