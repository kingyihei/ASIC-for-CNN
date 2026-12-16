open_mw_lib ./my_design.mw
open_mw_cel ${top_design}

create_floorplan -control_type width_and_height -core_width 760 -core_height 760 \
                 -left_io2core 10 -bottom_io2core 10 -right_io2core 10 -top_io2core 10

add_tap_cell_array -master_cell_name FILLTIEUHD -distance 30 -pattern normal \
                   -connect_power_name VDD -connect_ground_name VSS

# TODO 
# 手工电源Ring：横 M? / 纵 M?，10um margin 内尽量粗


create_rectangular_rings -around core -within ???

create_rectangular_rings -around core -within  ???

# TODO 
# 手工电源Strap：横 M? / 纵 M?  
create_power_straps  -direction horizontal ???
create_power_straps  -direction vertical   ???

# TODO IR-drop analyze--- <10%, power budget 30mA


preroute_standard_cells -fill_empty_rows -remove_floating_pieces
verify_pg_nets > ./report/2_fp_pg.rpt

# TODO 
# orders and locations of pins
source  script/2b_pin.tcl

save_mw_cel -as floorplan
save_mw_cel -as ${top_design}

exit
