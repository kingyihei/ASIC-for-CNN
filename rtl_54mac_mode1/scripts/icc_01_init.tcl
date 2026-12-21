# =============================================================================
# icc_01_init.tcl — ICC Stage 1: Milkyway Init, TLU+, Netlist/SDC Import & Audit
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

set mapped_v [file join $DC_OUT_DIR cnn_top_mapped.v]
set sdc_file [file join $DC_OUT_DIR cnn_top.sdc]

if {![file exists $mapped_v]} {
    error "DC mapped netlist not found: $mapped_v\nRun: CLOCK_NS=$clk_tag dc_shell -f scripts/dc_synth.tcl"
}
if {![file exists $sdc_file]} {
    error "DC SDC file not found: $sdc_file"
}

file mkdir $ICC_WORK_DIR
file mkdir $ICC_RPT_DIR

if {[file exists $MW_LIB_DIR]} {
    puts "INFO: Removing existing Milkyway library $MW_LIB_DIR"
    file delete -force $MW_LIB_DIR
}

set_app_var target_library [list $SS_LIB]
set_app_var link_library   [list "*" $SS_LIB]
set_min_library $SS_LIB -min_version $FF_LIB

create_mw_lib \
    -technology $TF \
    -mw_reference_library [list $MW_REF] \
    -bus_naming_style {[%d]} \
    -open $MW_LIB_DIR

load_uhd_tluplus

read_verilog $mapped_v
current_design $DESIGN_NAME
link
uniquify_fp_mw_cel

catch { remove_unconnected_ports -blast_buses [get_cells -hierarchical *] }

read_sdc $sdc_file
set_fix_multiple_port_nets -all -buffer_constants

# Support over-constrained DC -> target ICC flow seamlessly (e.g. DC_CLK_NS=5.8 CLOCK_NS=6.35)
# and honor CLK_UNCERT_SETUP / CLK_UNCERT_HOLD / IO_DELAY_RATIO / MAX_TRANS overrides!
if {abs($dc_clk_ns - $clock_ns) > 1e-4} {
    puts "INFO: Over-constrained DC flow: loading ${dc_clk_tag}ns netlist -> re-targeting ICC to ${clk_tag}ns!"
    set io_max_dly [expr {round($io_delay_ratio * $clock_ns * 1000.0) / 1000.0}]
    create_clock -name clk -period $clock_ns [get_ports clk]
    set_dont_touch_network [get_clocks clk]
    set_clock_transition 0.3 [get_clocks clk]
    set data_inputs [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
    set_input_delay  $io_max_dly -clock clk $data_inputs
    set_output_delay $io_max_dly -clock clk [all_outputs]
}
set_clock_uncertainty -setup $icc_pre_uncert_setup [get_clocks clk]
set_clock_uncertainty -hold  $clk_uncert_hold      [get_clocks clk]
set_max_transition $max_trans [current_design]
set_load           $out_load  [all_outputs]
set_uhd_bc_wc_opcond
set_app_var enable_recovery_removal_arcs true

# Align with TA opt_ctrl.tcl: 5% early clock derate on Setup + I/O path groups
set_timing_derate -max -early 0.95
group_path -name INPUTS  -from [all_inputs]
group_path -name OUTPUTS -to   [all_outputs]
group_path -name COMBO   -from [all_inputs] -to [all_outputs]

# Align with TA 1_data_setup.tcl: explicit VDD/VSS power nets + top PG ports
catch { create_net -power VDD }
catch { create_net -ground VSS }
catch { derive_pg_connection -cells [get_flat_cells *] -power_net VDD -power_pin VDD -ground_net VSS -ground_pin VSS -create_ports top }
connect_uhd_pg_nets

array set pdk [discover_pdk_cells $MW_REF]
set fp [open [file join $ICC_RPT_DIR 01_pdk_cells.rpt] w]
puts $fp "=== Auto-Discovered SMIC180 UHD Physical, Clock & ICG Cells ($MW_REF/FRAM) ==="
foreach k {clk_refs icg tap endcap tie_hi tie_lo decap filler antenna delay} {
    puts $fp [format "%-10s (%2d): %s" $k [llength $pdk($k)] $pdk($k)]
    puts     [format "PDK %-10s (%2d): %s" $k [llength $pdk($k)] $pdk($k)]
}
close $fp

redirect -file [file join $ICC_RPT_DIR 01_check_lib.rpt]    { check_lib }
redirect -file [file join $ICC_RPT_DIR 01_check_design.rpt] { check_design }
redirect -file [file join $ICC_RPT_DIR 01_check_timing.rpt] { check_timing }
redirect -file [file join $ICC_RPT_DIR 01_clocks.rpt]       { report_clock }
redirect -file [file join $ICC_RPT_DIR 01_qor.rpt]          { report_qor }
redirect -file [file join $ICC_RPT_DIR 01_violators.rpt]    { report_constraint -all_violators }

save_mw_cel -as 01_init
close_mw_cel
close_mw_lib

puts "INFO: ICC Stage 1 complete -> saved Milkyway CEL '01_init' in $MW_LIB_DIR"
exit
