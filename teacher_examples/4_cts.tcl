### 4-clock tree synthesis ###


open_mw_lib ./my_design.mw
open_mw_cel ${top_design}

catch {set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/AO*]}
catch {set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/OA*]}

remove_ideal_network -all

set_separate_process_options -placement false
set_route_zrt_detail_options -insert_diodes_during_routing false

set_clock_tree_options -target_skew 0.5

set_clock_uncertainty 0.3 [all_clocks ]

set_clock_tree_references -references {CLKBUFUHDV1 CLKBUFUHDV2 CLKBUFUHDV3 CLKBUFUHDV4 CLKBUFUHDV6 CLKBUFUHDV8 CLKBUFUHDV16 CLKBUFUHDV20 CLKBUFUHDV24 \
CLKINUHDV1 CLKINUHDV2 CLKINUHDV3 CLKINUHDV4 CLKINUHDV6 CLKINUHDV8 CLKINUHDV16 CLKINUHDV20 CLKINUHDV24 }


set_min_library scc018ug_uhd_rvt_ss_v1p62_125c_basic.db \
 -min_version scc018ug_uhd_rvt_ff_v1p98_-40c_basic.db

set_operating_conditions -analysis_type bc_wc \
        -max_library scc018ug_uhd_rvt_ss_v1p62_125c_basic -max ss_v1p62_125c \
        -min_library scc018ug_uhd_rvt_ff_v1p98_-40c_basic -min ff_v1p98_-40c

#source ./script/ndr.tcl

clock_opt -only_cts -no_clock_route

save_mw_cel -as clock_opt_cts

report_constraint -all > ./report/4_cts_only_constraint.rpt

remove_ideal_network -all
set_propagated_clock [all_clocks]
# set_fix_hold [all_clocks]   # hold 放到时钟布线后（5_route）再修

set physopt_area_critical_range 0.4

extract_rc

clock_opt -only_psyn -area_recovery -no_clock_route

route_zrt_group -all_clock_nets -reuse_existing_global_route true

report_constraint -all > ./report/4_cts_opt_constraint.rpt
report_clock_tree > ./report/4_cts_clock_tree.rpt
report_clock_timing -type skew > ./report/4_cts_skew.rpt
report_timing > ./report/4_cts_timing.rpt
report_timing -delay_type min >> ./report/4_cts_timing.rpt


save_mw_cel -as clock_opt_route
save_mw_cel -design ${top_design}
exit
