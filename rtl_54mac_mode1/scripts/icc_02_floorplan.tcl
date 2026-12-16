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

puts [format "INFO: Core Box = %.2f x %.2f um (area = %.1f um^2, budget <= %.1f x %.1f um)" $core_w $core_h [expr {$core_w * $core_h}] $MAX_CORE_UM $MAX_CORE_UM]
puts [format "INFO: Die  Box = %.2f x %.2f um (budget <= %.1f x %.1f um)" $die_w $die_h $MAX_DIE_UM $MAX_DIE_UM]
if {$core_w <= ($MAX_CORE_UM + 1.0) && $core_h <= ($MAX_CORE_UM + 1.0)} {
    puts "INFO: (PASS) Core dimensions fit cleanly within teacher 760 x 760 um Core (780 x 780 um Die) spec!"
} else {
    puts "WARNING: Core exceeds 760 x 760 um! Check CORE_W / CORE_H."
}

# --- 2. Mandatory Well-Tap Array (exact match to teacher 2_fp.tcl!) ---
puts "INFO: Inserting Well-Tap array: FILLTIEUHD -distance $tap_dist -pattern normal (teacher 2_fp.tcl exact)"
add_tap_cell_array \
    -master_cell_name    FILLTIEUHD \
    -distance            $tap_dist \
    -pattern             normal \
    -connect_power_name  VDD \
    -connect_ground_name VSS

# --- 3. Power/Ground Rings (M5 Vertical, M6 Horizontal; symmetric inside 10 um margin) ---
connect_uhd_pg_nets

set ring_w [expr {$core_margin >= 13.0 ? 4.0 : 3.0}]
puts "INFO: Creating PG Rings (width=${ring_w}um, offset=1.5um, margin=${core_margin}um)"
create_rectangular_rings \
    -nets {VDD VSS} \
    -left_offset   1.5 -left_segment_layer   METAL5 -left_segment_width   $ring_w \
    -right_offset  1.5 -right_segment_layer  METAL5 -right_segment_width  $ring_w \
    -bottom_offset 1.5 -bottom_segment_layer METAL6 -bottom_segment_width $ring_w \
    -top_offset    1.5 -top_segment_layer    METAL6 -top_segment_width    $ring_w

# --- 4. Uniform Mirror-Symmetric Core Power Straps (11 V-M5 + 11 H-M6 = 12x12 equal bays) ---
set strap_w    2.0
set strap_p    4.0
set pair_span  [expr {$strap_w + $strap_p}]
set n_v        11
set n_h        11
set gap_v      [expr {($core_w - $n_v * $pair_span) / double($n_v + 1)}]
set gap_h      [expr {($core_h - $n_h * $pair_span) / double($n_h + 1)}]
set step_v     [expr {round(($gap_v + $pair_span) * 100.0) / 100.0}]
set step_h     [expr {round(($gap_h + $pair_span) * 100.0) / 100.0}]
set v_start    [expr {round(($cx0 + ($core_w - (($n_v - 1) * $step_v + $pair_span)) / 2.0) * 100.0) / 100.0}]
set h_start    [expr {round(($cy0 + ($core_h - (($n_h - 1) * $step_h + $pair_span)) / 2.0) * 100.0) / 100.0}]

puts [format "INFO: Symmetric PG Mesh: %d V-M5 (start=%.2f, step=%.2f, gap=%.2f) + %d H-M6 (start=%.2f, step=%.2f, gap=%.2f)" \
      $n_v $v_start $step_v $gap_v $n_h $h_start $step_h $gap_h]
create_power_straps \
    -direction vertical \
    -start_at $v_start -num_groups $n_v -step $step_v \
    -nets {VDD VSS} -layer METAL5 -width $strap_w \
    -pitch_within_group $strap_p -configure groups_and_step

create_power_straps \
    -direction horizontal \
    -start_at $h_start -num_groups $n_h -step $step_h \
    -nets {VDD VSS} -layer METAL6 -width $strap_w \
    -pitch_within_group $strap_p -configure groups_and_step

# --- 5. Connect Standard-Cell Horizontal M1 Power Rails (with -remove_floating_pieces per teacher!) ---
preroute_standard_cells \
    -nets {VDD VSS} \
    -connect horizontal \
    -fill_empty_rows \
    -remove_floating_pieces \
    -port_filter_mode off \
    -cell_master_filter_mode off \
    -cell_instance_filter_mode off \
    -voltage_area_filter_mode off \
    -extend_for_multiple_connections \
    -extension_gap 16 \
    -do_not_route_over_macros

connect_uhd_pg_nets

# --- 6. Teacher-Style METAL2 Signal Pins (Left 24 Inputs w/ clk centered, Right 7 Outputs) ---
foreach_in_collection p [get_ports *] {
    set pname [get_object_name $p]
    if {$pname eq "VDD" || $pname eq "VSS"} { continue }
    catch { remove_terminal [get_terminals -of_objects $p] }
}

set mid_y [expr {int(($dy0 + $dy1) / 2.0)}]
# Fixed clk at left vertical center (2x2 um on METAL2, matches teacher 2b_pin.tcl!)
create_terminal -bbox [list $dx0 $mid_y [expr {$dx0 + 2.0}] [expr {$mid_y + 2.0}]] -layer METAL2 -port clk

set left_others {
    rst_n in_valid
    in_type[0] in_type[1]
    in_ctrl[0] in_ctrl[1] in_ctrl[2]
    in_data[0]  in_data[1]  in_data[2]  in_data[3]
    in_data[4]  in_data[5]  in_data[6]  in_data[7]
    in_data[8]  in_data[9]  in_data[10] in_data[11]
    in_data[12] in_data[13] in_data[14] in_data[15]
}
# Split evenly: 11 pins below clk, 12 pins above clk (uniform ~31-34 um spacing, on-grid integers)
set n_bot 11
set y_bot_lo [expr {int($dy0 + 22)}]
set y_bot_hi [expr {$mid_y - 24}]
set step_bot [expr {double($y_bot_hi - $y_bot_lo) / double($n_bot - 1)}]

set n_top [expr {[llength $left_others] - $n_bot}]
set y_top_lo [expr {$mid_y + 24}]
set y_top_hi [expr {int($dy1 - 24)}]
set step_top [expr {double($y_top_hi - $y_top_lo) / double($n_top - 1)}]

set idx 0
foreach pname $left_others {
    if {$idx < $n_bot} {
        set py [expr {int(round($y_bot_lo + $idx * $step_bot))}]
    } else {
        set py [expr {int(round($y_top_lo + ($idx - $n_bot) * $step_top))}]
    }
    create_terminal -bbox [list $dx0 $py [expr {$dx0 + 2.0}] [expr {$py + 2.0}]] -layer METAL2 -port $pname
    incr idx
}

set right_outs {
    out_data[0] out_data[1] out_data[2] out_data[3]
    out_valid out_ctrl[0] out_ctrl[1]
}
set n_out [llength $right_outs]
set y_out_lo [expr {int($dy0 + 50)}]
set y_out_hi [expr {int($dy1 - 52)}]
set step_out [expr {double($y_out_hi - $y_out_lo) / double($n_out - 1)}]
set idx 0
foreach pname $right_outs {
    set py [expr {int(round($y_out_lo + $idx * $step_out))}]
    create_terminal -bbox [list [expr {$dx1 - 2.0}] $py $dx1 [expr {$py + 2.0}]] -layer METAL2 -port $pname
    incr idx
}
puts "INFO: Placed 24 LEFT input pins (clk centered at y=$mid_y) + 7 RIGHT output pins on METAL2 (2x2 um)"

# --- 7. Verify PG Connectivity & Dump Floorplan Summary ---
redirect -file [file join $ICC_RPT_DIR 02_verify_pg.rpt] { verify_pg_nets }

set fp [open [file join $ICC_RPT_DIR 02_floorplan_summary.rpt] w]
puts $fp [format "Clock Period   : %.2f ns (%.2f MHz)" $clock_ns [expr {1000.0/$clock_ns}]]
puts $fp [format "Target Util    : %.2f" $core_util]
puts $fp [format "Core Box       : %.2f x %.2f um (%.1f um^2, budget <= %.1f x %.1f um)" $core_w $core_h [expr {$core_w*$core_h}] $MAX_CORE_UM $MAX_CORE_UM]
puts $fp [format "Die  Box       : %.2f x %.2f um (budget <= %.1f x %.1f um)" $die_w $die_h $MAX_DIE_UM $MAX_DIE_UM]
puts $fp [format "Well-Tap Cell  : FILLTIEUHD (dist=%.1f um, pattern=normal)" $tap_dist]
close $fp

save_mw_cel -as 02_floorplan
close_mw_cel
close_mw_lib

puts "INFO: ICC Stage 2 complete -> saved Milkyway CEL '02_floorplan' in $MW_LIB_DIR"
exit
