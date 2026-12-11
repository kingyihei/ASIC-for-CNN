# =============================================================================
# fm_check.tcl — Synopsys Formality RTL vs DC/ICC Netlist Equivalence Check
#                (Configured for ICG Clock Gating + SVF Guidance!)
#
# Usage (from rtl_54mac_mode1/):
#   CLOCK_NS=10.0 fm_shell -f scripts/fm_check.tcl | tee logs/fm_10.0ns.log
#   CLOCK_NS=10.0 CHECK_POSTROUTE=1 fm_shell -f scripts/fm_check.tcl
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

set check_postroute 0
if {[info exists env(CHECK_POSTROUTE)] && $env(CHECK_POSTROUTE) eq "1"} {
    set check_postroute 1
}

# Required BEFORE set_svf for ICG clock-gating equivalence checking!
set_app_var synopsys_auto_setup true
set_app_var verification_clock_gate_hold_mode low

set svf_file [file join $DC_OUT_DIR cnn_top.svf]
if {[file exists $svf_file]} {
    set_svf $svf_file
    puts "INFO: Loaded SVF guidance -> $svf_file"
}

# --- Reference Design (Golden RTL) ---
read_db -r $SS_LIB
set rtl_paths [list]
foreach f $RTL_FILES {
    lappend rtl_paths [file join $RTL_DIR $f]
}
read_verilog -r $rtl_paths
set_top r:/WORK/$DESIGN_NAME

# --- Implementation Design (DC Mapped or ICC Post-Route Netlist) ---
read_db -i $SS_LIB
if {$check_postroute} {
    set fm_rpt_dir $ICC_RPT_DIR
    set impl_v [file join $ICC_RPT_DIR cnn_top_postroute.v]
    puts "INFO: Verifying RTL vs ICC Post-Route Netlist -> $impl_v"
} else {
    set fm_rpt_dir $DC_OUT_DIR
    set impl_v [file join $DC_OUT_DIR cnn_top_mapped.v]
    puts "INFO: Verifying RTL vs DC Mapped Netlist -> $impl_v"
}
if {![file exists $impl_v]} {
    error "Implementation netlist not found: $impl_v"
}
read_verilog -i $impl_v
set_top i:/WORK/$DESIGN_NAME

# Match & Verify
match
report_unmatched_points > [file join $fm_rpt_dir fm_unmatched.rpt]
set ok [verify]
report_passing_points   > [file join $fm_rpt_dir fm_passing.rpt]
report_failing_points   > [file join $fm_rpt_dir fm_failing.rpt]

if {$ok} {
    puts "======================================================================"
    puts " FORMALITY PASS: 100% EQUIVALENT (ICG Clock Gating Verified!)"
    puts "======================================================================"
    exit 0
} else {
    puts "ERROR: Formality verification FAILED! Check $fm_rpt_dir/fm_failing.rpt"
    exit 1
}
