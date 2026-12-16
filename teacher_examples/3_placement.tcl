## 3-placement ###

open_mw_lib ./my_design.mw
open_mw_cel ${top_design}

#source ./script/opt_ctrl.tcl

#source ./script/ndr.tcl

set_separate_process_options -placement false


catch {set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/AO*]}
catch {set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/OA*]}

#select all io pad and Macro, then fix edition
#get_selection
#set_object_fixed_edit [get_selection] 1

#source ./script/inputs_toggle_rate.tcl

save_mw_cel -as mydesign_preplace_setup

place_opt -area_recovery -power

#incremental optimization
#excute this steps if your design have some congestion problems.
psynopt -area_recovery -power

report_timing > ./report/3_place_timing.rpt
report_congestion > ./report/3_place_congestion.rpt

save_mw_cel -as placed
save_mw_cel  -design ${top_design}
exit
