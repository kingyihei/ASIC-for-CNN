# =============================================================================
# icc_03_place_cts_route.tcl — ICC Stage 3: Place -> CTS -> Route -> Post-Route STA
#
# Checkpoints saved inside Milkyway library:
#   03_placed  -> after congestion-aware place_opt
#   04_cts     -> after clock_opt (SMIC UHD CLKBUF/CLKIN) + clock routing + hold fix
#   05_routed  -> after Zroute, post-route opt, Decap/Filler insertion, DRC/LVS
#
# Exports in reports/icc_18mac_<T>ns/:
#   - Post-route STA (Setup/Hold/QoR/Area/Power/Violators) & Zroute DRC/LVS reports
#   - cnn_top_postroute.v, cnn_top_postroute_pg.v, cnn_top_postroute.sdf,
#     cnn_top_postroute.spef, cnn_top_postroute.sdc, cnn_top_postroute.def
#
# Usage (from rtl_18mac/):
#   CLOCK_NS=8.0 icc_shell -f scripts/icc_03_place_cts_route.tcl | tee logs/icc_03_pr_8.0ns.log
#   CLOCK_NS=7.0 icc_shell -f scripts/icc_03_place_cts_route.tcl | tee logs/icc_03_pr_7.0ns.log
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

if {![file exists $MW_LIB_DIR]} {
    error "Milkyway library not found: $MW_LIB_DIR (run icc_01_init.tcl & icc_02_floorplan.tcl first)"
}
file mkdir $ICC_RPT_DIR

set_app_var target_library [list $SS_LIB]
set_app_var link_library   [list "*" $SS_LIB]
set_min_library $SS_LIB -min_version $FF_LIB

open_mw_lib $MW_LIB_DIR
foreach cel {03_placed 04_cts 05_routed} {
    catch { remove_mw_cel -all_versions $cel }
}
copy_mw_cel -from 02_floorplan -to 03_placed
open_mw_cel 03_placed
load_uhd_tluplus

array set pdk [discover_pdk_cells $MW_REF]

# --- Routing Layer & Tie-Cell Controls (1P6M: METAL1..METAL6) ---
set_ignored_layers -min_routing_layer METAL1 -max_routing_layer METAL6
set_fix_multiple_port_nets -all -buffer_constants

foreach tc [concat $pdk(tie_hi) $pdk(tie_lo)] {
    catch {
        set_attribute [get_lib_cells */$tc] dont_use   false
        set_attribute [get_lib_cells */$tc] dont_touch false
    }
}

# =============================================================================
# Phase 3A: Congestion-Aware Placement (6-track UHD friendly)
# =============================================================================
puts "=== (Phase 3A) Placement (place_opt) ==="
set_app_var placer_max_cell_density_threshold 0.75

place_opt -effort medium -congestion -area_recovery
connect_uhd_pg_nets

redirect -file [file join $ICC_RPT_DIR 03a_place_qor.rpt]        { report_qor }
redirect -file [file join $ICC_RPT_DIR 03a_place_congestion.rpt] { report_congestion -grc_based }
redirect -file [file join $ICC_RPT_DIR 03a_place_timing_max.rpt] { report_timing -delay_type max -max_paths 15 }
redirect -file [file join $ICC_RPT_DIR 03a_place_area.rpt]       { report_area -hierarchy }

save_mw_cel -as 03_placed

# =============================================================================
# Phase 3B: Clock Tree Synthesis (CTS) + Hold Fixing
# =============================================================================
puts "=== (Phase 3B) Clock Tree Synthesis (clock_opt) ==="
copy_mw_cel -from 03_placed -to 04_cts
close_mw_cel
open_mw_cel 04_cts
load_uhd_tluplus

if {[llength $pdk(clk_refs)] > 0} {
    puts "INFO: Using SMIC180 UHD clock tree references: $pdk(clk_refs)"
    set_clock_tree_references -references $pdk(clk_refs)
} else {
    puts "WARNING: No CLKBUF/CLKIN cells auto-discovered; letting ICC choose default clock cells."
}

set_clock_tree_options \
    -target_skew    0.15 \
    -max_transition 0.35 \
    -max_fanout     32

set_fix_hold [all_clocks]

clock_opt -fix_hold_all_clocks -no_clock_route
route_zrt_group -all_clock_nets -reuse_existing_global_route true
clock_opt -only_psyn -fix_hold_all_clocks -no_clock_route

set_propagated_clock [all_clocks]
connect_uhd_pg_nets

redirect -file [file join $ICC_RPT_DIR 03b_cts_qor.rpt]        { report_qor }
redirect -file [file join $ICC_RPT_DIR 03b_cts_clock_tree.rpt] { report_clock_tree -summary }
redirect -file [file join $ICC_RPT_DIR 03b_cts_skew.rpt]       { report_clock_timing -type skew }
redirect -file [file join $ICC_RPT_DIR 03b_cts_violators.rpt]  { report_constraint -all_violators }

save_mw_cel -as 04_cts

# =============================================================================
# Phase 3C: Signal Detail Routing, Antenna Rules, Post-Route Opt & Fillers
# =============================================================================
puts "=== (Phase 3C) Detail Routing, Antenna Fixing & Post-Route Opt ==="
copy_mw_cel -from 04_cts -to 05_routed
close_mw_cel
open_mw_cel 05_routed
load_uhd_tluplus
load_uhd_antenna_rules
redirect -file [file join $ICC_RPT_DIR 05_antenna_rules.rpt] { report_antenna_rules }

set_route_zrt_common_options -connect_floating_shapes true
set_route_zrt_detail_options \
    -antenna true \
    -optimize_wire_via_effort_level medium

if {[llength $pdk(antenna)] > 0} {
    set ant_cell [lindex $pdk(antenna) 0]
    puts "INFO: Enabling Zroute antenna check + diode fixing with $ant_cell (all: $pdk(antenna))"
    set_route_zrt_detail_options \
        -insert_diodes_during_routing true \
        -diode_libcell_names [list $ant_cell]
} else {
    puts "WARNING: No antenna diode cell found; Zroute will fix antenna via layer hopping only."
}

route_zrt_auto

# Post-route setup + hold + DRC + antenna optimization
set_fix_hold [all_clocks]
route_opt -incremental -effort medium

# Insert Decap + Standard-Cell Fillers (widest to narrowest)
set all_fillers [concat $pdk(decap) $pdk(filler)]
if {[llength $all_fillers] > 0} {
    puts "INFO: Inserting Fillers/Decaps: $all_fillers"
    if {[catch {
        insert_stdcell_filler \
            -cell_with_metal $all_fillers \
            -connect_to_power VDD \
            -connect_to_ground VSS
    } f_err1]} {
        puts "INFO: -cell_with_metal notice ($f_err1); trying -cell_without_metal fallback..."
        catch {
            insert_stdcell_filler \
                -cell_without_metal $all_fillers \
                -connect_to_power VDD \
                -connect_to_ground VSS
        } f_err2
        puts "INFO: -cell_without_metal result: $f_err2"
    }
} else {
    puts "WARNING: No Filler/Decap cells auto-discovered! Check $ICC_RPT_DIR/01_pdk_cells.rpt."
}

connect_uhd_pg_nets

# Clean up any filler-induced DRC shorts if present
catch { route_zrt_detail -incremental true -initial_drc_from_input true }

# =============================================================================
# Phase 3D: RC Extraction, Post-Route Signoff STA, DRC/LVS & Exports
# =============================================================================
puts "=== (Phase 3D) Post-Route Extraction, Signoff STA & Exports ==="
extract_rc -coupling_cap

if {$saif_file ne "" && [file exists $saif_file]} {
    puts "INFO: Reading SAIF switching activity for post-route power: $saif_file"
    if {[catch { read_saif -input $saif_file -instance_name tb_cnn_top/dut } saif_err]} {
        puts "WARNING: read_saif failed ($saif_err); power report will use default activity."
    } else {
        puts "INFO: read_saif succeeded!"
    }
}

redirect -file [file join $ICC_RPT_DIR 05_postroute_qor.rpt]        { report_qor }
redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_max.rpt] { report_timing -delay_type max -max_paths 20 -capacitance -transition_time -nets }
redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_min.rpt] { report_timing -delay_type min -max_paths 20 -capacitance -transition_time -nets }
redirect -file [file join $ICC_RPT_DIR 05_postroute_violators.rpt]  { report_constraint -all_violators }
redirect -file [file join $ICC_RPT_DIR 05_postroute_area.rpt]       { report_area -hierarchy }
redirect -file [file join $ICC_RPT_DIR 05_postroute_power.rpt]      { report_power -hierarchy }
redirect -file [file join $ICC_RPT_DIR 05_drc_zrt.rpt]              { verify_zrt_route -antenna true }
redirect -file [file join $ICC_RPT_DIR 05_lvs.rpt]                  { verify_lvs -ignore_floating_port -ignore_min_area }
redirect -file [file join $ICC_RPT_DIR 05_pg_verify.rpt]            { verify_pg_nets }

# --- Export Post-Route Signoff Collateral ---
change_names -rules verilog -hierarchy

write_verilog -no_physical_only_cells \
    [file join $ICC_RPT_DIR cnn_top_postroute.v]

write_verilog -pg -no_corner_pad_cells -no_pad_filler_cells \
    [file join $ICC_RPT_DIR cnn_top_postroute_pg.v]

# Export untouched raw ICC SDF + SMIC Verilog-aligned SDF (COND === -> == only; 0 numeric edits)
set raw_sdf [file join $ICC_RPT_DIR cnn_top_postroute_raw.sdf]
set vcs_sdf [file join $ICC_RPT_DIR cnn_top_postroute.sdf]
write_sdf -version 2.1 -context verilog $raw_sdf

set fin  [open $raw_sdf r]
set fout [open $vcs_sdf w]
set cond_fixed 0
while {[gets $fin line] >= 0} {
    if {[string first "(COND " $line] >= 0} {
        set n1 [regsub -all {===} $line {==} line]
        set n2 [regsub -all {!==} $line {!=} line]
        if {$n1 > 0 || $n2 > 0} { incr cond_fixed }
    }
    puts $fout $line
}
close $fin
close $fout
puts "INFO: SDF COND operator alignment (=== -> == for SMIC _neg.v) updated $cond_fixed lines -> $vcs_sdf (raw preserved at $raw_sdf)"

write_parasitics -format SPEF \
    -output [file join $ICC_RPT_DIR cnn_top_postroute.spef]

write_sdc [file join $ICC_RPT_DIR cnn_top_postroute.sdc]

write_def -output [file join $ICC_RPT_DIR cnn_top_postroute.def]

save_mw_cel -as 05_routed
close_mw_cel
close_mw_lib

puts "======================================================================"
puts " ICC Stage 3 COMPLETE -> Reports & Post-Route Exports in $ICC_RPT_DIR"
puts "======================================================================"
exit
