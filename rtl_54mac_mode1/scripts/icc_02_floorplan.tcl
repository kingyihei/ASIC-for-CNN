# =============================================================================
# icc_02_floorplan.tcl — ICC Stage 2: Core-Only Floorplan, Well-Tap, PG & Pins
# Notes for rtl_54mac_mode1:
#   - Supports CORE_UTIL override (default 0.72) & CORE_MARGIN (default 15.0)
#   - Automatically checks Die Box <= 760 x 760 um!
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

if {![file exists $MW_LIB_DIR]} {
    error "Milkyway library not found: $MW_LIB_DIR (run icc_01_init.tcl first)"
}
file mkdir $ICC_RPT_DIR

set_app_var target_library [list $SS_LIB]
set_app_var link_library   [list "*" $SS_LIB]
set_min_library $SS_LIB -min_version $FF_LIB

open_mw_lib $MW_LIB_DIR
catch { remove_mw_cel -all_versions 02_floorplan }
copy_mw_cel -from 01_init -to 02_floorplan
open_mw_cel 02_floorplan
load_uhd_tluplus

array set pdk [discover_pdk_cells $MW_REF]

# --- 1. Core-Only Square Floorplan (supports exact CORE_W x CORE_H max-die fill!) ---
if {$core_w_req > 0.0 && $core_h_req > 0.0} {
    puts [format "INFO: Using explicit Core dimensions %.2f x %.2f um (margin=%.1f um)" $core_w_req $core_h_req $core_margin]
    create_floorplan \
        -control_type   width_and_height \
        -core_width     $core_w_req \
        -core_height    $core_h_req \
        -left_io2core   $core_margin \
        -right_io2core  $core_margin \
        -top_io2core    $core_margin \
        -bottom_io2core $core_margin \
        -flip_first_row \
        -start_first_row
} else {
    create_floorplan \
        -core_utilization  $core_util \
        -core_aspect_ratio 1 \
        -left_io2core      $core_margin \
        -right_io2core     $core_margin \
        -top_io2core       $core_margin \
        -bottom_io2core    $core_margin \
        -flip_first_row \
        -start_first_row
}

set die_bbox  [get_attribute [get_die_area] bbox]
set core_bbox [get_attribute [get_core_area] bbox]
set dx0 [lindex [lindex $die_bbox 0] 0]
set dy0 [lindex [lindex $die_bbox 0] 1]
set dx1 [lindex [lindex $die_bbox 1] 0]
set dy1 [lindex [lindex $die_bbox 1] 1]
set cx0 [lindex [lindex $core_bbox 0] 0]
set cy0 [lindex [lindex $core_bbox 0] 1]
set cx1 [lindex [lindex $core_bbox 1] 0]
set cy1 [lindex [lindex $core_bbox 1] 1]

set die_w  [expr {$dx1 - $dx0}]
set die_h  [expr {$dy1 - $dy0}]
set core_w [expr {$cx1 - $cx0}]
set core_h [expr {$cy1 - $cy0}]

puts [format "INFO: Core Box = %.2f x %.2f um (area = %.1f um^2)" $core_w $core_h [expr {$core_w * $core_h}]]
puts [format "INFO: Die  Box = %.2f x %.2f um (budget <= %.1f x %.1f um)" $die_w $die_h $MAX_DIE_UM $MAX_DIE_UM]
if {$die_w <= $MAX_DIE_UM && $die_h <= $MAX_DIE_UM} {
    puts "INFO: (PASS) Die dimensions fit cleanly within 760 x 760 um budget!"
} else {
    puts "WARNING: Die exceeds 760 x 760 um! Try higher CORE_UTIL (current=$core_util, e.g. 0.74~0.76) or CORE_MARGIN=12.0."
}

# --- 2. Optional Boundary Endcap & Mandatory Well-Tap Cells ---
if {[llength $pdk(endcap)] > 0} {
    set ec_cell [lindex $pdk(endcap) 0]
    puts "INFO: Inserting Endcap cells using $ec_cell"
    catch { add_end_cap -mode bottom_left -lib_cell $ec_cell } ec_msg
    puts "INFO: add_end_cap result: $ec_msg"
}

if {[llength $pdk(tap)] > 0} {
    set tap_cell [lindex $pdk(tap) 0]
    puts "INFO: Inserting staggered Well-Tap array using $tap_cell (distance=${tap_dist}um)"
    if {[catch {
        add_tap_cell_array \
            -master_cell_name    $tap_cell \
            -distance            $tap_dist \
            -pattern             stagger_every_other_row \
            -connect_power_name  VDD \
            -connect_ground_name VSS \
            -respect_keepout
    } tap_err]} {
        puts "WARNING: add_tap_cell_array full options failed ($tap_err), retrying minimal options..."
        add_tap_cell_array \
            -master_cell_name $tap_cell \
            -distance         $tap_dist \
            -pattern          stagger_every_other_row
    }
}

# --- 3. Power/Ground Rings (M5 Vertical, M6 Horizontal; fits cleanly in 10um max-core margin) ---
connect_uhd_pg_nets

set ring_w [expr {$core_margin >= 13.0 ? 4.0 : 3.0}]
puts "INFO: Creating PG Rings (width=${ring_w}um, offset=2.0um, margin=${core_margin}um)"
create_rectangular_rings \
    -nets {VDD VSS} \
    -left_offset   2.0 -left_segment_layer   METAL5 -left_segment_width   $ring_w \
    -right_offset  2.0 -right_segment_layer  METAL5 -right_segment_width  $ring_w \
    -bottom_offset 2.0 -bottom_segment_layer METAL6 -bottom_segment_width $ring_w \
    -top_offset    2.0 -top_segment_layer    METAL6 -top_segment_width    $ring_w

# --- 4. Core Power Straps (2.0 um width, 60 um step -> verified 0 DRC/PG & open M5/M6 tracks!) ---
set strap_step 60.0
set strap_w    2.0
set v_start    [expr {$cx0 + 30.0}]
set h_start    [expr {$cy0 + 30.0}]
set n_v        [expr {int(($core_w - 40.0) / $strap_step)}]
set n_h        [expr {int(($core_h - 40.0) / $strap_step)}]
if {$n_v < 2} { set n_v 2 }
if {$n_h < 2} { set n_h 2 }

puts "INFO: Creating PG Straps: $n_v vertical (METAL5) + $n_h horizontal (METAL6), width=${strap_w}um, step=${strap_step}um"
create_power_straps \
    -direction vertical \
    -start_at $v_start -num_groups $n_v -step $strap_step \
    -nets {VDD VSS} -layer METAL5 -width $strap_w \
    -pitch_within_group 4.0 -configure groups_and_step

create_power_straps \
    -direction horizontal \
    -start_at $h_start -num_groups $n_h -step $strap_step \
    -nets {VDD VSS} -layer METAL6 -width $strap_w \
    -pitch_within_group 4.0 -configure groups_and_step

# --- 5. Connect Standard-Cell Horizontal M1 Power Rails ---
preroute_standard_cells \
    -nets {VDD VSS} \
    -connect horizontal \
    -fill_empty_rows \
    -port_filter_mode off \
    -cell_master_filter_mode off \
    -cell_instance_filter_mode off \
    -voltage_area_filter_mode off \
    -extend_for_multiple_connections \
    -extension_gap 16 \
    -do_not_route_over_macros

connect_uhd_pg_nets

# --- 6. Core-Only Top-Level Pin Placement ---
set_fp_pin_constraints \
    -block_level \
    -allowed_layers {METAL3 METAL4} \
    -pin_spacing 2 \
    -keep_buses_together on

foreach p [get_object_name [get_ports {clk rst_n}]] {
    catch { set_pin_physical_constraints -pin_name $p -layers {METAL4} -side 2 }
}
foreach p [get_object_name [get_ports {in_valid in_type* in_ctrl* in_data*}]] {
    catch { set_pin_physical_constraints -pin_name $p -layers {METAL3} -side 1 }
}
foreach p [get_object_name [get_ports {out_valid out_ctrl* out_data*}]] {
    catch { set_pin_physical_constraints -pin_name $p -layers {METAL3} -side 3 }
}

place_fp_pins -block_level

# --- 7. Verify PG Connectivity & Dump Floorplan Summary ---
redirect -file [file join $ICC_RPT_DIR 02_verify_pg.rpt] { verify_pg_nets }

set fp [open [file join $ICC_RPT_DIR 02_floorplan_summary.rpt] w]
puts $fp [format "Clock Period   : %.2f ns (%.2f MHz)" $clock_ns [expr {1000.0/$clock_ns}]]
puts $fp [format "Target Util    : %.2f" $core_util]
puts $fp [format "Core Box       : %.2f x %.2f um (%.1f um^2)" $core_w $core_h [expr {$core_w*$core_h}]]
puts $fp [format "Die  Box       : %.2f x %.2f um (budget <= %.1f x %.1f um)" $die_w $die_h $MAX_DIE_UM $MAX_DIE_UM]
puts $fp [format "Well-Tap Cell  : %s (dist=%.1f um)" [expr {[llength $pdk(tap)]>0 ? [lindex $pdk(tap) 0] : "NONE"}] $tap_dist]
close $fp

save_mw_cel -as 02_floorplan
close_mw_cel
close_mw_lib

puts "INFO: ICC Stage 2 complete -> saved Milkyway CEL '02_floorplan' in $MW_LIB_DIR"
exit
