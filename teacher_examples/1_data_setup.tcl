file delete -force $my_mw_lib
create_mw_lib  -technology $tech_file -mw_reference_library {/public/digital_LIB/lib/std/SCC018UG_UHD_RVT_V0.4a/astro/scc018ug_uhd_rvt /public/digital_LIB/lib/io/SP018WP_V1p1/apollo/SP018WP_V1p1_6MT} -bus_naming_style {[%d]}  -open  ./my_design.mw

import_designs -format verilog -top ${top_design} -cel ${top_design} {../syn/output/ic_chip.mapped.v}

set_tlu_plus_files -max_tluplus $tlup_max -min_tluplus $tlup_min -tech2itf_map $tlup_map

link


create_net -power VDD
create_net -ground VSS
derive_pg_connection -cells [get_flat_cells *] -power_net VDD -power_pin VDD -ground_net VSS -ground_pin VSS -create_ports top
derive_pg_connection -cells [get_flat_cells *] -power_net VDD -ground_net VSS -tie

read_sdc ../syn/output/ic_chip.sdc

source ./script/opt_ctrl.tcl

check_lib > ./report/check_lib.rpt

save_mw_cel -as data_setup
save_mw_cel  -design "${top_design}"
exit
