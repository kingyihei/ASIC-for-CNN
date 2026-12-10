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

set eco_margin 0.16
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

# Unlock compact DEL1*/DEL2* ONLY (keep giant DEL4* disabled!)
foreach dc $pdk(delay) {
    if {![regexp -nocase {^DEL4} $dc]} {
        catch {
            set_attribute [get_lib_cells */$dc] dont_use   false
            set_attribute [get_lib_cells */$dc] dont_touch false
        }
    }
}

# Remove stdcell fillers to open clean sites for tiny ECO sizing & hold cells
puts "=== (ECO Step 1) Removing fillers & setting propagated Post-CTS constraints ==="
catch { remove_stdcell_filler -stdcell }
connect_uhd_pg_nets

set_propagated_clock [all_clocks]
set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]
catch { set_clock_gating_check -setup 0.0 -hold 0.0 [current_design] }
set_fix_hold [all_clocks]

set_route_zrt_common_options -connect_floating_shapes true
set_route_zrt_detail_options -antenna true -optimize_wire_via_effort_level medium
if {[llength $pdk(antenna)] > 0} {
    set ant_cell [lindex $pdk(antenna) 0]
    set_route_zrt_detail_options \
        -insert_diodes_during_routing true \
        -diode_libcell_names [list $ant_cell]
}

# Targeted ECO Pass 1: Apply temporary +$eco_margin ns setup margin during focal_opt/route_opt
# so coupling-cap / Arnoldi delta delay never pulls final signoff slack below +0.000 ns!
puts "=== (ECO Step 2) Over-constrained focal_opt Setup (+${eco_margin}ns) + Hold + DRC closure ==="
set eco_setup_uncert [expr {$post_cts_uncert_setup + $eco_margin}]
set_clock_uncertainty -setup $eco_setup_uncert [get_clocks clk]
extract_rc -coupling_cap
catch { focal_opt -drc_nets all -effort high }
catch { focal_opt -setup_endpoints all -effort high }
catch { focal_opt -hold_endpoints  all -effort high }

# Clean incremental detail route + xtalk reduction + full ECO polish
puts "=== (ECO Step 3) Incremental Zroute, xtalk reduction & full Setup/Hold/DRC polish ==="
route_zrt_detail -incremental true -initial_drc_from_input true
extract_rc -coupling_cap
catch { route_opt -incremental -effort high -xtalk_reduction }
catch { focal_opt -drc_nets all -effort high }
catch { focal_opt -setup_endpoints all -effort high }
catch { focal_opt -hold_endpoints  all -effort high }
route_zrt_detail -incremental true -initial_drc_from_input true

# Restore exact official Post-CTS uncertainty (0.60 / 0.36 ns) before final signoff STA!
set_clock_uncertainty -setup $post_cts_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $post_cts_uncert_hold  [get_clocks clk]

# Re-insert standard-cell fillers & final DRC cleanup
puts "=== (ECO Step 4) Re-inserting Fillers & final DRC cleanup ==="
set all_fillers [concat $pdk(decap) $pdk(filler)]
if {[llength $all_fillers] > 0} {
    if {[catch {
        insert_stdcell_filler \
            -cell_with_metal $all_fillers \
            -connect_to_power VDD \
            -connect_to_ground VSS
    } f_err1]} {
        catch {
            insert_stdcell_filler \
                -cell_without_metal $all_fillers \
                -connect_to_power VDD \
                -connect_to_ground VSS
        }
    }
}
connect_uhd_pg_nets
catch { route_zrt_detail -incremental true -initial_drc_from_input true }

# Final Signoff RC Extraction, Reports & Exports (overwrites 05_* with ECO-closed signoff!)
puts "=== (ECO Step 5) Final Post-Route Extraction, Signoff STA & Exports ==="
extract_rc -coupling_cap

if {$saif_file ne "" && [file exists $saif_file]} {
    catch { read_saif -input $saif_file -instance_name tb_cnn_top/dut }
}

redirect -file [file join $ICC_RPT_DIR 05_postroute_qor.rpt]        { report_qor }
redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_max.rpt] { report_timing -delay_type max -max_paths 25 -capacitance -transition_time -nets }
redirect -file [file join $ICC_RPT_DIR 05_postroute_timing_min.rpt] { report_timing -delay_type min -max_paths 25 -capacitance -transition_time -nets }
redirect -file [file join $ICC_RPT_DIR 05_postroute_violators.rpt]  { report_constraint -all_violators }
redirect -file [file join $ICC_RPT_DIR 05_postroute_area.rpt]       { report_area -hierarchy }
redirect -file [file join $ICC_RPT_DIR 05_postroute_power.rpt]      { report_power -hierarchy }
redirect -file [file join $ICC_RPT_DIR 05_drc_zrt.rpt]              { verify_zrt_route -antenna true }
redirect -file [file join $ICC_RPT_DIR 05_lvs.rpt]                  { verify_lvs -ignore_floating_port -ignore_min_area }
redirect -file [file join $ICC_RPT_DIR 05_pg_verify.rpt]            { verify_pg_nets }

change_names -rules verilog -hierarchy

write_verilog -no_physical_only_cells \
    [file join $ICC_RPT_DIR cnn_top_postroute.v]

write_verilog -pg -no_corner_pad_cells -no_pad_filler_cells \
    [file join $ICC_RPT_DIR cnn_top_postroute_pg.v]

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
puts "INFO: SDF COND operator alignment (=== -> == for SMIC _neg.v) updated $cond_fixed lines -> $vcs_sdf"

write_parasitics -format SPEF \
    -output [file join $ICC_RPT_DIR cnn_top_postroute.spef]

write_sdc [file join $ICC_RPT_DIR cnn_top_postroute.sdc]
write_def -output [file join $ICC_RPT_DIR cnn_top_postroute.def]

save_mw_cel -as $eco_to_cel
close_mw_cel
close_mw_lib

puts "======================================================================"
puts " ICC Stage 4 ECO SIGNOFF COMPLETE -> $ICC_RPT_DIR"
puts "======================================================================"
exit
