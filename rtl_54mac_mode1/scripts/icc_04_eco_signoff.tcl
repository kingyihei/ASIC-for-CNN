# =============================================================================
# icc_04_eco_signoff.tcl - Targeted Post-Route ECO Closure (Setup + Hold -> 0)
#                          on saved Milkyway CEL (rtl_54mac_mode1)
#
# Optional env vars:
#   ECO_MARGIN   : Temporary extra setup margin in ns during ECO (default 0.16)
#   ECO_FROM_CEL : Source CEL name (default 05_routed)
#   ECO_TO_CEL   : Target CEL name (default 06_signoff)
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

if {![file exists $MW_LIB_DIR]} {
    error "Milkyway library not found: $MW_LIB_DIR"
}
file mkdir $ICC_RPT_DIR

set_app_var target_library [list $SS_LIB]
set_app_var link_library   [list "*" $SS_LIB]
set_min_library $SS_LIB -min_version $FF_LIB

set eco_margin 0.12
if {[info exists env(ECO_MARGIN)] && $env(ECO_MARGIN) ne ""} {
    set eco_margin [expr {double($env(ECO_MARGIN))}]
}
set eco_from_cel "05_routed"
if {[info exists env(ECO_FROM_CEL)] && $env(ECO_FROM_CEL) ne ""} {
    set eco_from_cel $env(ECO_FROM_CEL)
}
set eco_to_cel "06_signoff"
if {[info exists env(ECO_TO_CEL)] && $env(ECO_TO_CEL) ne ""} {
    set eco_to_cel $env(ECO_TO_CEL)
}

open_mw_lib $MW_LIB_DIR
catch { remove_mw_cel -all_versions $eco_to_cel }
copy_mw_cel -from $eco_from_cel -to $eco_to_cel
open_mw_cel $eco_to_cel
load_uhd_tluplus
load_uhd_antenna_rules

array set pdk [discover_pdk_cells $MW_REF]

set_ignored_layers -min_routing_layer METAL1 -max_routing_layer METAL6
set_fix_multiple_port_nets -all -buffer_constants

foreach tc [concat $pdk(tie_hi) $pdk(tie_lo)] {
    catch {
        set_attribute [get_lib_cells */$tc] dont_use   false
        set_attribute [get_lib_cells */$tc] dont_touch false
    }
}

# Unlock compact DEL1*/DEL2* across BOTH SS and FF libs (keep giant DEL4* disabled!)
foreach_in_collection c [get_lib_cells -quiet */DEL*] {
    set cname [get_attribute $c name]
    if {![regexp -nocase {^DEL4} $cname]} {
        catch { set_attribute $c dont_use   false }
        catch { set_attribute $c dont_touch false }
    }
}

# Remove any old fillers to open clean sites before DFM spread/widen & ECO polish
puts "=== (Finish Step 1) Setting Post-CTS signoff constraints & pure layer-hopping antenna ==="
catch { remove_stdcell_filler -stdcell }
connect_uhd_pg_nets

set_propagated_clock [all_clocks]
set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]
set_max_transition $max_trans [current_design]
set_uhd_bc_wc_opcond
set_app_var timing_remove_clock_reconvergence_pessimism true
set_app_var enable_recovery_removal_arcs true
set_auto_disable_drc_nets -constant false
set_timing_derate -max -early 0.95
group_path -name INPUTS  -from [all_inputs]
group_path -name OUTPUTS -to   [all_outputs]
group_path -name COMBO   -from [all_inputs] -to [all_outputs]
apply_teacher_icc_dont_use
if {$use_si} {
    set_si_options -delta_delay true -static_noise false
    puts "INFO: SI crosstalk delta delay ENABLED (USE_SI=1)"
} else {
    set_si_options -delta_delay false -static_noise false
    puts "INFO: SI crosstalk delta delay disabled (default USE_SI=0 per TA)"
}
catch { remove_clock_gating_check [current_design] }
set_fix_hold [all_clocks]

set_route_zrt_common_options \
    -connect_floating_shapes true \
    -post_detail_route_redundant_via_insertion medium
set_route_zrt_detail_options \
    -antenna true \
    -insert_diodes_during_routing false \
    -optimize_wire_via_effort_level medium

# Step 2: DFM Critical Area Reduction (spread + widen while sites are open!)
puts "=== (Finish Step 2) DFM spread/widen + over-constrained size_only ECO (+${eco_margin}ns) ==="
spread_zrt_wires
widen_zrt_wires

set eco_setup_uncert [expr {$post_cts_uncert_setup + $eco_margin}]
set_clock_uncertainty -setup $eco_setup_uncert      [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]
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

# Restore exact official Post-CTS uncertainty (0.30 / 0.30 ns) before final signoff STA!
set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]

# Backup pre-ECO QoR report once so ECO gain stays auditable
if {[file exists [file join $ICC_RPT_DIR 05_postroute_qor.rpt]] && ![file exists [file join $ICC_RPT_DIR 05_pre_eco_qor.rpt]]} {
    catch { file copy -force [file join $ICC_RPT_DIR 05_postroute_qor.rpt] [file join $ICC_RPT_DIR 05_pre_eco_qor.rpt] }
}

# Step 3: Insert Pure F_FILLUHD32..1 ONLY (NO FDCAPUHD metal decaps!) + Redundant Vias
puts "=== (Finish Step 3) Pure F_FILLUHD fillers, PG Rails, Redundant Vias & DRC cleanup ==="
set pure_fillers "F_FILLUHD32 F_FILLUHD16 F_FILLUHD8 F_FILLUHD4 F_FILLUHD2 F_FILLUHD1"
insert_stdcell_filler \
    -respect_keepout \
    -cell_with_metal $pure_fillers \
    -connect_to_power VDD \
    -connect_to_ground VSS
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
insert_zrt_redundant_vias -effort medium
route_zrt_detail -incremental true
connect_uhd_pg_nets

# Step 4: Case-Insensitive LVS Naming -> RC Extraction -> Signoff STA & Final IR-Drop
puts "=== (Finish Step 4) Case-Safe LVS Naming, Extraction, Signoff STA, IR-Drop & Exports ==="
define_name_rules lvs_nocase -case_insensitive -type net
change_names -rules lvs_nocase -hierarchy
change_names -rules verilog -hierarchy
extract_rc -coupling_cap

if {$saif_file ne "" && [file exists $saif_file]} {
    catch { read_saif -input $saif_file -instance_name tb_cnn_top/dut }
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
redirect -file [file join $ICC_RPT_DIR 06_route_physical.rpt]       { report_design_physical -route }

catch {
    analyze_fp_rail \
        -nets {VDD VSS} \
        -voltage_supply 1.62 \
        -power_budget 30 \
        -use_pins_as_pads \
        -output_directory [file join $ICC_RPT_DIR pna_macro_final]
}

write_verilog -no_physical_only_cells -supply_statement none \
    [file join $ICC_RPT_DIR cnn_top_postroute.v]

write_verilog -diode_ports -pg -no_physical_only_cells \
    [file join $ICC_RPT_DIR cnn_top_lvs.v]

write_verilog -pg -no_core_filler_cells -no_pad_filler_cells -no_corner_pad_cells \
    [file join $ICC_RPT_DIR cnn_top_postroute_pg.v]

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

save_mw_cel -as $eco_to_cel
catch { remove_mw_cel -all_versions $DESIGN_NAME }
save_mw_cel -as $DESIGN_NAME

# Export GDSII stream-out with teacher's full tape-out options (Top Cell = cnn_top, no -flatten_via)
if {[file exists $GDS_MAP]} {
    set gds_out [file join $ICC_RPT_DIR cnn_top.gds]
    if {[catch {
        set_write_stream_options \
            -child_depth 255 \
            -map_layer $GDS_MAP \
            -output_filling fill \
            -output_outdated_fill \
            -keep_data_type \
            -max_name_length 255 \
            -output_net_name_as_property 1 \
            -output_instance_name_as_property 1 \
            -output_pin {geometry text} \
            -output_polygon_pin \
            -output_design_intent
        write_stream -format gds -cells [list $DESIGN_NAME] $gds_out
    } gds_err]} {
        puts "WARNING: GDSII write_stream notice: $gds_err"
    } else {
        puts "INFO: Exported signoff GDSII layout (Top=$DESIGN_NAME) -> $gds_out"
    }
}

close_mw_cel
close_mw_lib

puts "======================================================================"
puts " ICC Stage 4 ECO SIGNOFF COMPLETE -> $ICC_RPT_DIR"
puts "======================================================================"
exit
