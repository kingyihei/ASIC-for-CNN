# =============================================================================
# dc_synth.tcl — Clean Design Compiler Synthesis Script (SMIC180 UHD SS Corner)
# Features:
#   - Auto-loads SMIC180 UHD SS library via common_env.tcl (no manual export needed)
#   - Cleans unconnected boundary-optimized stub ports (eliminates 63 LINT-5 warnings)
#   - Supports optional SAIF_FILE for real MNIST inference dynamic power
#   - Outputs mapped Verilog, DDC, SDC, SDF, QoR, Area, Power, Timing, Violations
#
# Usage (from rtl_18mac/):
#   CLOCK_NS=8.0 dc_shell -f scripts/dc_synth.tcl | tee logs/dc_8.0ns.log
#   CLOCK_NS=7.0 dc_shell -f scripts/dc_synth.tcl | tee logs/dc_7.0ns.log
#   CLOCK_NS=8.0 SAIF_FILE=sim_work/cnn_activity.saif dc_shell -f scripts/dc_synth.tcl
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

file mkdir $DC_OUT_DIR
file mkdir [file join $DC_OUT_DIR work]
define_design_lib WORK -path [file join $DC_OUT_DIR work]

# Record SVF guidance for Formality equivalence checking (important for -retime!)
set_svf [file join $DC_OUT_DIR cnn_top.svf]

set_app_var target_library [list $SS_LIB]
set_app_var link_library   [list "*" $SS_LIB]
set_app_var verilogout_no_tri true
set_app_var bus_naming_style {%s[%d]}

set sources [list]
foreach f $RTL_FILES {
    lappend sources [file join $RTL_DIR $f]
}

analyze -format verilog $sources
elaborate $DESIGN_NAME
current_design $DESIGN_NAME
link

# --- Timing & Design Constraints (Strict Course Template) ---
create_clock -name clk -period $clock_ns [get_ports clk]
set_clock_uncertainty 0.2 [get_clocks clk]
set_clock_transition  0.2 [get_clocks clk]

set data_inputs [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
set_input_delay      2.0 -clock clk $data_inputs
set_input_transition 0.2 $data_inputs
set_output_delay     2.0 -clock clk [all_outputs]
set_load             0.02 [all_outputs]
set_false_path -from [get_ports rst_n]

# Drive maximum area recovery in DC (actual 375,440 um^2 redline checked in parse_summary.py!)
set_max_area 0
set_fix_multiple_port_nets -all -buffer_constants

check_design > [file join $DC_OUT_DIR check_design_pre.rpt]

# Preserve manually replicated low-fanout Stage-0 selector flip-flops (one-hot weights + act MUX)!
catch {
    set rep_regs [get_cells -hier -filter "full_name =~ *s0_w_oh_co* || full_name =~ *s0_is_c2_* || full_name =~ *s0_c2_k_*"]
    if {[sizeof_collection $rep_regs] > 0} {
        set_register_merging $rep_regs false
        puts "INFO: Preserved [sizeof_collection $rep_regs] replicated Stage-0 selector FFs"
    }
}

# Surgical Retiming (v3A): lock ALL registers EXCEPT u_mac's 2-stage datapath PipeRegs!
# Allows DC compile_ultra -retime to move pipe_*_d1 right into the middle of all 6 fused
# 9-term CSA trees (~3.3 ns + ~3.3 ns), eliminating high-frequency cell-upsizing bloat!
set_dont_retime [all_registers] true
set mac_pipe_regs [get_cells -hier -filter "full_name =~ u_mac/pipe_*_reg*"]
if {[sizeof_collection $mac_pipe_regs] > 0} {
    set_dont_retime $mac_pipe_regs false
    puts "INFO: Unlocked [sizeof_collection $mac_pipe_regs] u_mac PipeRegs for surgical -retime"
}
catch { set_ungroup [get_cells u_mac/u_eng_*] true }

# --- High-Effort Retimed PPA Compile (non-ICG by default; optional GATE_CLOCK=1) ---
set use_icg 0
if {[info exists env(GATE_CLOCK)] && $env(GATE_CLOCK) eq "1"} {
    set use_icg 1
}
if {$use_icg} {
    puts "INFO: Compiling with ICG clock gating (-gate_clock -retime)"
    compile_ultra -retime -gate_clock -area_high_effort_script
} else {
    puts "INFO: Compiling with surgical adaptive retiming (-retime, 0 ICG)"
    compile_ultra -retime -area_high_effort_script
}

# --- Clean Netlist Naming & Boundary-Opt Dead Stubs Before Export ---
catch { remove_unconnected_ports -blast_buses [get_cells -hierarchical *] }
set_fix_multiple_port_nets -all -buffer_constants
change_names -rules verilog -hierarchy

# --- Optional Real Switching Activity (SAIF) for Accurate Dynamic Power ---
if {$saif_file ne "" && [file exists $saif_file]} {
    puts "INFO: Reading SAIF switching activity from $saif_file"
    if {[catch { read_saif -input $saif_file -instance_name tb_cnn_top/dut } saif_err]} {
        puts "WARNING: read_saif failed ($saif_err); using default switching activity."
    } else {
        puts "INFO: read_saif succeeded!"
    }
}

# --- Reports ---
check_design                                 > [file join $DC_OUT_DIR check_design.rpt]
check_timing                                 > [file join $DC_OUT_DIR check_timing.rpt]
report_qor                                   > [file join $DC_OUT_DIR qor.rpt]
report_timing -delay_type max -max_paths 20  > [file join $DC_OUT_DIR timing_max.rpt]
report_timing -delay_type min -max_paths 15  > [file join $DC_OUT_DIR timing_min.rpt]
report_area -hierarchy                       > [file join $DC_OUT_DIR area.rpt]
report_resources -hierarchy                  > [file join $DC_OUT_DIR resources.rpt]
report_power -hierarchy                      > [file join $DC_OUT_DIR power.rpt]
report_constraint -all_violators             > [file join $DC_OUT_DIR violations.rpt]

# --- Outputs for Gate-Sim & ICC ---
write -format verilog -hierarchy -output     [file join $DC_OUT_DIR cnn_top_mapped.v]
write -format ddc     -hierarchy -output     [file join $DC_OUT_DIR cnn_top_mapped.ddc]
write_sdc                                    [file join $DC_OUT_DIR cnn_top.sdc]
write_sdf -version 2.1 -context verilog      [file join $DC_OUT_DIR cnn_top_dc.sdf]

set_svf -off
puts "INFO: DC Synthesis complete -> $DC_OUT_DIR"
exit
