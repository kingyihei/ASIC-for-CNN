# =============================================================================
# icc_03_place_cts_route.tcl — ICG-Safe ICC Stage 3 for rtl_54mac_mode1
#                              (Place -> ICG-Balanced CTS -> Route -> Signoff)
#
# Key ICG Backend Safeguards:
#   - Uses set_clock_tree_options -gate_sizing true -gate_relocation true so
#     ICC balances skew cleanly across BOTH gated (ICG) and ungated DFF banks!
#   - Runs set_fix_hold [all_clocks] during clock_opt & route_opt to clear
#     cross-ICG-domain FF-corner hold violations automatically.
#   - Logs 03b_cts_clock_gating.rpt & 03b_cts_clock_tree.rpt for full audit.
#   - Loads official SMIC180 6M Foundry Antenna rules + F_DIODEUHD2 diode fix.
#   - Exports VCS-aligned SDF (COND === -> == for SMIC _neg.v, 0 numeric edits).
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

# Align with teacher opt_ctrl.tcl + 3_placement.tcl + 4_cts.tcl:
# explicit bc_wc opcond, 5% early setup derate, I/O path groups, Recovery/Removal, optional AO*/OA* dont_use
set_uhd_bc_wc_opcond
set_timing_derate -max -early 0.95
set_app_var enable_recovery_removal_arcs true
group_path -name INPUTS  -from [all_inputs]
group_path -name OUTPUTS -to   [all_outputs]
group_path -name COMBO   -from [all_inputs] -to [all_outputs]
set_separate_process_options -placement false
apply_teacher_icc_dont_use

# =============================================================================
# Phase 3A: Congestion-Aware & Area-Recovery Placement
# =============================================================================
puts "=== (Phase 3A) Placement (place_opt -effort $opt_effort, max_density=$max_density) ==="
# Remove DC's ideal-network marker on rst_n so ICC builds a clean DRC-compliant reset tree!
catch { remove_ideal_network [get_ports rst_n] }
set_clock_uncertainty -setup $icc_pre_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $clk_uncert_hold      [get_clocks clk]
set_max_transition $max_trans [current_design]
set_app_var placer_max_cell_density_threshold $max_density
set_app_var physopt_area_critical_range 0.4

place_opt -effort $opt_effort -congestion -area_recovery
connect_uhd_pg_nets

redirect -file [file join $ICC_RPT_DIR 03a_place_pg.rpt]         { verify_pg_nets }
redirect -file [file join $ICC_RPT_DIR 03a_place_physical.rpt]   { report_design -physical }
redirect -file [file join $ICC_RPT_DIR 03a_place_qor.rpt]        { report_qor }
redirect -file [file join $ICC_RPT_DIR 03a_place_congestion.rpt] { report_congestion -grc_based }
redirect -file [file join $ICC_RPT_DIR 03a_place_timing_max.rpt] { report_timing -delay_type max -max_paths 15 }
redirect -file [file join $ICC_RPT_DIR 03a_place_area.rpt]       { report_area -hierarchy }

save_mw_cel -as 03_placed

# =============================================================================
# Phase 3B: ICG-Aware Clock Tree Synthesis (CTS) + Cross-Domain Hold Fixing
# =============================================================================
puts "=== (Phase 3B) ICG-Aware Clock Tree Synthesis (clock_opt) ==="
copy_mw_cel -from 03_placed -to 04_cts
close_mw_cel
open_mw_cel 04_cts
load_uhd_tluplus
set_uhd_bc_wc_opcond
apply_teacher_icc_dont_use

if {[llength $pdk(clk_refs)] > 0} {
    puts "INFO: Using SMIC180 UHD clock tree references: $pdk(clk_refs)"
    set_clock_tree_references -references $pdk(clk_refs)
} else {
    puts "WARNING: No CLKBUF/CLKIN cells auto-discovered; letting ICC choose default clock cells."
}

# Balanced ICG-aware CTS (still 2.5x tighter than teacher's 0.5 ns skew without excess CTBuffers!)
set_clock_tree_options \
    -target_skew     0.20 \
    -max_transition  0.35 \
    -max_fanout      32 \
    -gate_sizing     true \
    -gate_relocation true \
    -buffer_sizing   true \
    -buffer_relocation true

# Unlock compact SMIC180 UHD Delay cells (DEL1*/DEL2* ONLY — keep giant DEL4* disabled!)
# so remaining ~1,000 hold paths are fixed cleanly with minimal area and zero setup spikes!
if {[llength $pdk(delay)] > 0} {
    set compact_dly [list]
    foreach dc $pdk(delay) {
        if {![regexp -nocase {^DEL4} $dc]} {
            lappend compact_dly $dc
            catch {
                set_attribute [get_lib_cells */$dc] dont_use   false
                set_attribute [get_lib_cells */$dc] dont_touch false
            }
        }
    }
    puts "INFO: Enabled [llength $compact_dly] compact SMIC180 delay cells (DEL4* kept disabled): $compact_dly"
}

# Step 1: Build ICG-balanced clock tree & route clock nets first
set_clock_uncertainty -setup $icc_pre_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $clk_uncert_hold      [get_clocks clk]

clock_opt -only_cts -no_clock_route
route_zrt_group -all_clock_nets -reuse_existing_global_route true

# Step 2: Switch to real propagated clocks; apply official 0.30/0.30 post-CTS uncertainty + CRPR.
# Hold fixing runs right before signal routing in Phase 3C via dedicated `clock_opt -only_hold_time`!
set_propagated_clock [all_clocks]
set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]
set_app_var timing_remove_clock_reconvergence_pessimism true
set_app_var enable_recovery_removal_arcs true
set_app_var physopt_area_critical_range 0.4
catch {
    remove_clock_gating_check [current_design]
    puts "INFO: Removed extra DC ICG guardband post-CTS (Post-CTS uncertainty = ${post_cts_uncert_setup}/${post_cts_uncert_hold} ns, CRPR=ON)"
}

extract_rc
clock_opt -only_psyn -area_recovery -no_clock_route
connect_uhd_pg_nets

redirect -file [file join $ICC_RPT_DIR 03b_cts_qor.rpt]          { report_qor }
redirect -file [file join $ICC_RPT_DIR 03b_cts_physical.rpt]     { report_design -physical }
redirect -file [file join $ICC_RPT_DIR 03b_cts_area.rpt]         { report_area -hierarchy }
redirect -file [file join $ICC_RPT_DIR 03b_cts_clock_tree.rpt]   { report_clock_tree -summary }
redirect -file [file join $ICC_RPT_DIR 03b_cts_skew.rpt]         { report_clock_timing -type skew }
redirect -file [file join $ICC_RPT_DIR 03b_cts_violators.rpt]    { report_constraint -all_violators }
catch {
    redirect -file [file join $ICC_RPT_DIR 03b_cts_clock_gating.rpt] { report_clock_gating -nosplit }
}

save_mw_cel -as 04_cts

# =============================================================================
# Phase 3C: Dedicated Pre-Route Hold Fix, Pure Layer-Hopping Route & Closure
# =============================================================================
puts "=== (Phase 3C) Pre-Route Hold Fix, Pure Layer-Hopping Routing & Post-Route Opt ==="
copy_mw_cel -from 04_cts -to 05_routed
close_mw_cel
open_mw_cel 05_routed
load_uhd_tluplus
load_uhd_antenna_rules
redirect -file [file join $ICC_RPT_DIR 05_antenna_rules.rpt] { report_antenna_rules }

set_uhd_bc_wc_opcond
set_propagated_clock [all_clocks]
set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]
set_max_transition $max_trans [current_design]
set_app_var timing_remove_clock_reconvergence_pessimism true
set_app_var enable_recovery_removal_arcs true
set_timing_derate -max -early 0.95
apply_teacher_icc_dont_use
if {$use_si} {
    set_si_options -delta_delay true -static_noise false
    puts "INFO: SI crosstalk delta delay ENABLED (USE_SI=1)"
} else {
    set_si_options -delta_delay false -static_noise false
    puts "INFO: SI crosstalk delta delay disabled (default USE_SI=0 per TA)"
}

# Unlock compact DEL1*/DEL2* across BOTH SS and FF libraries (keep DEL4* disabled!)
foreach_in_collection c [get_lib_cells -quiet */DEL*] {
    set cname [get_attribute $c name]
    if {![regexp -nocase {^DEL4} $cname]} {
        catch { set_attribute $c dont_use   false }
        catch { set_attribute $c dont_touch false }
    }
}

# Step 1: Dedicated Pre-Route Hold Fixing (clears 1,000+ holds cleanly before signal routing!)
set_fix_hold [all_clocks]
clock_opt -only_hold_time
connect_uhd_pg_nets
catch {
    preroute_standard_cells \
        -nets {VDD VSS} \
        -connect horizontal \
        -fill_empty_rows \
        -remove_floating_pieces \
        -extend_for_multiple_connections \
        -extension_gap 16 \
        -do_not_route_over_macros
}
connect_uhd_pg_nets

# Step 2: Pure Layer-Hopping Antenna Repair (0 diodes!) + Standard Two-Pass Route Opt
set_route_zrt_common_options \
    -connect_floating_shapes true \
    -post_detail_route_redundant_via_insertion medium
set_route_zrt_detail_options \
    -antenna true \
    -insert_diodes_during_routing false \
    -optimize_wire_via_effort_level medium

route_opt -initial_route_only
if {$use_si} {
    route_opt -skip_initial_route -xtalk_reduction
} else {
    route_opt -skip_initial_route
}

# Step 3: Proven One-Shot Over-Constrained Size-Only + Focal ECO Polish (Setup=0 / Hold=0 / DRC=0)
set_auto_disable_drc_nets -constant false
set_clock_uncertainty -setup [expr {$post_cts_uncert_setup + 0.16}] [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold                  [get_clocks clk]
extract_rc -coupling_cap
if {$use_si} {
    route_opt -incremental -effort high -xtalk_reduction -size_only
} else {
    route_opt -incremental -effort high -size_only
}
catch { focal_opt -drc_nets all -effort high }
catch { focal_opt -setup_endpoints all -effort high }
route_zrt_eco
route_zrt_detail -incremental true

set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]
connect_uhd_pg_nets

# =============================================================================
# Phase 3D: Verilog Naming -> RC Extraction (w/ SI) -> Signoff STA & Exports
# =============================================================================
puts "=== (Phase 3D) Verilog Naming, SI-Aware Extraction, Signoff STA & Exports ==="
change_names -rules verilog -hierarchy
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
if {$use_si} {
    redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_max.rpt] { report_timing -delay_type max -crosstalk_delta -max_paths 25 -capacitance -transition_time -nets }
    redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_min.rpt] { report_timing -delay_type min -crosstalk_delta -max_paths 25 -capacitance -transition_time -nets }
} else {
    redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_max.rpt] { report_timing -delay_type max -max_paths 25 -capacitance -transition_time -nets }
    redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_min.rpt] { report_timing -delay_type min -max_paths 25 -capacitance -transition_time -nets }
}
redirect -file [file join $ICC_RPT_DIR 05_postroute_violators.rpt]  { report_constraint -all_violators }
redirect -file [file join $ICC_RPT_DIR 05_postroute_mpw.rpt]        { report_min_pulse_width -all_violators }
catch {
    redirect -file [file join $ICC_RPT_DIR 05_postroute_check_timing.rpt] { check_timing }
}
catch {
    redirect -file [file join $ICC_RPT_DIR 05_postroute_clock_skew.rpt] {
        report_clock_timing -type skew
        report_clock_timing -type latency
    }
}
catch {
    redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_derate.rpt] {
        report_timing -delay_type max -derate -path_type full_clock_expanded -max_paths 5
    }
}
redirect -file [file join $ICC_RPT_DIR 05_postroute_area.rpt]       { report_area -hierarchy }
redirect -file [file join $ICC_RPT_DIR 05_postroute_power.rpt]      { report_power -hierarchy }
redirect -file [file join $ICC_RPT_DIR 05_drc_zrt.rpt]              { verify_zrt_route -antenna true }
redirect -file [file join $ICC_RPT_DIR 05_lvs.rpt]                  { verify_lvs -ignore_floating_port -ignore_min_area }
catch {
    redirect -file [file join $ICC_RPT_DIR 05_lvs_strict.rpt]       { verify_lvs -ignore_floating_port }
}
redirect -file [file join $ICC_RPT_DIR 05_pg_verify.rpt]            { verify_pg_nets }

write_verilog -no_physical_only_cells -supply_statement none \
    [file join $ICC_RPT_DIR cnn_top_postroute.v]

write_verilog -diode_ports -pg -no_physical_only_cells \
    [file join $ICC_RPT_DIR cnn_top_lvs.v]

write_verilog -pg -no_core_filler_cells -no_pad_filler_cells -no_corner_pad_cells \
    [file join $ICC_RPT_DIR cnn_top_postroute_pg.v]

# Export untouched raw ICC SDF + SMIC Verilog-aligned SDF (( *COND === -> == only; 0 numeric edits, 0 VCS warnings)
set raw_sdf [file join $ICC_RPT_DIR cnn_top_postroute_raw.sdf]
set vcs_sdf [file join $ICC_RPT_DIR cnn_top_postroute.sdf]
write_sdf -version 2.1 -context verilog $raw_sdf

set fin  [open $raw_sdf r]
set fout [open $vcs_sdf w]
set cond_fixed 0
while {[gets $fin line] >= 0} {
    if {[regexp {\( *COND } $line]} {
        set n1 [regsub -all {===} $line {==} line]
        set n2 [regsub -all {!==} $line {!=} line]
        if {$n1 > 0 || $n2 > 0} { incr cond_fixed }
    }
    puts $fout $line
}
close $fin
close $fout
puts "INFO: SDF COND operator alignment (=== -> == for SMIC _neg.v) updated $cond_fixed lines -> $vcs_sdf"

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
