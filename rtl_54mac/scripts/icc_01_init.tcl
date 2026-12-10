# =============================================================================
# icc_01_init.tcl — ICC Stage 1: Milkyway Init, TLU+, Netlist/SDC Import & Audit
#
# Usage (from rtl_18mac/):
#   CLOCK_NS=8.0 icc_shell -f scripts/icc_01_init.tcl | tee logs/icc_01_init_8.0ns.log
#   CLOCK_NS=7.0 icc_shell -f scripts/icc_01_init.tcl | tee logs/icc_01_init_7.0ns.log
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

# Clean stale Milkyway library for deterministic Stage-1 rebuild
if {[file exists $MW_LIB_DIR]} {
    puts "INFO: Removing existing Milkyway library $MW_LIB_DIR"
    file delete -force $MW_LIB_DIR
}

# --- Timing Libraries (SS for Setup/Max, FF for Hold/Min) ---
set_app_var target_library [list $SS_LIB]
set_app_var link_library   [list "*" $SS_LIB]
set_min_library $SS_LIB -min_version $FF_LIB

# --- Create & Open Milkyway Design Library ---
create_mw_lib \
    -technology $TF \
    -mw_reference_library [list $MW_REF] \
    -bus_naming_style {[%d]} \
    -open $MW_LIB_DIR

# --- Parasitic TLU+ Files (1P6M_5Ia_1TMa4_MIM2.0fF) ---
load_uhd_tluplus

# --- Import Gate-Level Netlist & SDC ---
read_verilog $mapped_v
current_design $DESIGN_NAME
link
uniquify_fp_mw_cel

# Remove any harmless boundary-opt unconnected stub ports if DC didn't strip them
catch { remove_unconnected_ports -blast_buses [get_cells -hierarchical *] }

read_sdc $sdc_file
set_fix_multiple_port_nets -all -buffer_constants

# --- Connect PG Nets (4-rail Tapless SMIC180 UHD) ---
connect_uhd_pg_nets

# --- Auto-Discover & Record PDK Physical / Clock Cells ---
array set pdk [discover_pdk_cells $MW_REF]
set fp [open [file join $ICC_RPT_DIR 01_pdk_cells.rpt] w]
puts $fp "=== Auto-Discovered SMIC180 UHD Physical & Clock Cells ($MW_REF/FRAM) ==="
foreach k {clk_refs tap endcap tie_hi tie_lo decap filler antenna delay} {
    puts $fp [format "%-10s (%2d): %s" $k [llength $pdk($k)] $pdk($k)]
    puts     [format "PDK %-10s (%2d): %s" $k [llength $pdk($k)] $pdk($k)]
}
close $fp

# --- Stage-1 Sanity Reports ---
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
