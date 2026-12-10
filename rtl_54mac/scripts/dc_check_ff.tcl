# =============================================================================
# dc_check_ff.tcl — Fast-Corner (FF 1.98V, -40C) Hold/Setup STA Check on DC Netlist
# Does NOT re-synthesize; verifies mapped netlist directly in FF corner.
#
# Usage:
#   CLOCK_NS=8.0 dc_shell -f scripts/dc_check_ff.tcl | tee logs/dc_ff_8.0ns.log
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

set mapped_v [file join $DC_OUT_DIR cnn_top_mapped.v]
set sdc_file [file join $DC_OUT_DIR cnn_top.sdc]

if {![file exists $mapped_v]} {
    error "Mapped netlist not found: $mapped_v (run dc_synth.tcl first)"
}

set_app_var target_library [list $FF_LIB]
set_app_var link_library   [list "*" $FF_LIB]

read_verilog $mapped_v
current_design $DESIGN_NAME
link
read_sdc $sdc_file

report_qor                                   > [file join $DC_OUT_DIR ff_qor.rpt]
report_timing -delay_type min -max_paths 30  > [file join $DC_OUT_DIR ff_timing_min.rpt]
report_timing -delay_type max -max_paths 10  > [file join $DC_OUT_DIR ff_timing_max.rpt]
report_constraint -all_violators             > [file join $DC_OUT_DIR ff_violations.rpt]

puts "INFO: FF Corner STA complete -> $DC_OUT_DIR/ff_*.rpt"
exit
