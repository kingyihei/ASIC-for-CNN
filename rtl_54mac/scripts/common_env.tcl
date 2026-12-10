# =============================================================================
# common_env.tcl — Shared SMIC 180 nm UHD (SCC018UG_UHD_RVT_V0.4a) Environment
# Used by dc_synth.tcl, dc_check_ff.tcl, and icc_01/02/03 scripts on linuxapp6.
#
# Configurable Environment Variables:
#   CLOCK_NS    : Target clock period in ns (default: 8.0 -> 125 MHz)
#   CORE_UTIL   : Floorplan initial core utilization (default: 0.62)
#   CORE_MARGIN : Core-to-die margin in um for power rings (default: 15.0)
#   TAP_DIST    : Max well-tap spacing in um for Tapless UHD lib (default: 40.0)
#   SAIF_FILE   : Optional SAIF file path for real MNIST dynamic power report
#   PDK_ROOT    : Override SMIC180 UHD std-cell root if needed
# =============================================================================

set SCRIPT_DIR [file dirname [file normalize [info script]]]
set RTL_DIR    [file normalize [file join $SCRIPT_DIR ..]]

# --- PDK & Library Paths (linuxapp6 verified) ---
set PDK "/public/digital_LIB/lib/std/SCC018UG_UHD_RVT_V0.4a"
if {[info exists env(PDK_ROOT)] && $env(PDK_ROOT) ne ""} {
    set PDK $env(PDK_ROOT)
}

set SS_LIB      "$PDK/liberty/1.8v/scc018ug_uhd_rvt_ss_v1p62_125c_basic.db"
set FF_LIB      "$PDK/liberty/1.8v/scc018ug_uhd_rvt_ff_v1p98_-40c_basic.db"
set VERILOG_LIB "$PDK/verilog/scc018ug_uhd_rvt.v"
set MW_REF      "$PDK/astro/scc018ug_uhd_rvt"
set TF          "$PDK/astro/tf/180MSE_1833/scc018u_uhd_6m_1tma4.tf"

set TLU_DIR     "$PDK/astro/tluplus/180MSE_1833/1P6M_5Ia_1TMa4_MIM2.0fF"
set TLU_MAX     "$TLU_DIR/StarRC_018MS_1833_enhanced_1P6M_5Ia_1TMa4_MIM2.0fF_CMAX.tluplus"
set TLU_MIN     "$TLU_DIR/StarRC_018MS_1833_enhanced_1P6M_5Ia_1TMa4_MIM2.0fF_CMIN.tluplus"
set TLU_MAP     "$TLU_DIR/StarRC_018MS_1833_enhanced_1P6M_5Ia_1TMa4_MIM2.0fF_cell.map"
set ANTENNA_TCL "$PDK/astro/clf/antenna_6m_1tm.tcl"

# --- Design & Flow Parameters ---
set DESIGN_NAME "cnn_top"
set MAX_AREA_UM2 375440.0
set MAX_DIE_UM   760.0

set clock_ns 8.0
if {[info exists env(CLOCK_NS)] && $env(CLOCK_NS) ne ""} {
    set clock_ns [expr {double($env(CLOCK_NS))}]
}
# Normalized tag (e.g., 8.0ns, 7.0ns, 10.0ns)
set clk_tag [format "%.1f" $clock_ns]
if {abs($clock_ns - double($clk_tag)) > 1e-4} {
    set clk_tag [format "%.2f" $clock_ns]
}

set core_util 0.62
if {[info exists env(CORE_UTIL)] && $env(CORE_UTIL) ne ""} {
    set core_util [expr {double($env(CORE_UTIL))}]
}

set core_margin 15.0
if {[info exists env(CORE_MARGIN)] && $env(CORE_MARGIN) ne ""} {
    set core_margin [expr {double($env(CORE_MARGIN))}]
}

set tap_dist 40.0
if {[info exists env(TAP_DIST)] && $env(TAP_DIST) ne ""} {
    set tap_dist [expr {double($env(TAP_DIST))}]
}

set saif_file ""
if {[info exists env(SAIF_FILE)] && $env(SAIF_FILE) ne ""} {
    set saif_file [file normalize $env(SAIF_FILE)]
}

# --- Output Directories (auto-match both e.g. 7.0ns and 7ns if DC already ran) ---
set DC_OUT_DIR [file join $RTL_DIR reports "dc_54mac_${clk_tag}ns"]
if {![file exists [file join $DC_OUT_DIR cnn_top_mapped.v]]} {
    set alt_tag [string trimright [string trimright $clk_tag "0"] "."]
    set alt_dir [file join $RTL_DIR reports "dc_54mac_${alt_tag}ns"]
    if {[file exists [file join $alt_dir cnn_top_mapped.v]]} {
        set DC_OUT_DIR $alt_dir
    }
}

set ICC_WORK_DIR [file join $RTL_DIR icc_work]
set MW_LIB_DIR   [file join $ICC_WORK_DIR "cnn_${clk_tag}ns_mw"]
set ICC_RPT_DIR  [file join $RTL_DIR reports "icc_54mac_${clk_tag}ns"]

set RTL_FILES [list \
    mac9_s0_54.v \
    mac_core_54.v \
    param_regfile_54.v \
    input_linebuf_sr.v \
    post_pool_buf_54.v \
    fc_stream_unit_54.v \
    out_nibble_tx.v \
    ctrl_fsm_54.v \
    cnn_top.v \
]

# --- Helper: Sort cell names by trailing numeric width descending (e.g. FILL64 -> FILL1) ---
proc sort_cells_by_width_desc {cell_list} {
    set keyed [list]
    foreach c $cell_list {
        set w 0
        if {[regexp {([0-9]+)(?:[^0-9]*)$} $c -> num]} {
            set w [scan $num %d]
        }
        lappend keyed [list $w $c]
    }
    set sorted [lsort -decreasing -integer -index 0 $keyed]
    set out [list]
    foreach item $sorted {
        lappend out [lindex $item 1]
    }
    return $out
}

# --- Helper: Auto-discover physical & clock cell names from SMIC180 FRAM ---
proc discover_pdk_cells {mw_ref_dir} {
    array set info {
        tap      {}
        endcap   {}
        tie_hi   {}
        tie_lo   {}
        decap    {}
        filler   {}
        antenna  {}
        delay    {}
        clk_refs {}
    }

    set fram_dir [file join $mw_ref_dir FRAM]
    set raw_cells [list]
    if {[file isdirectory $fram_dir]} {
        foreach f [glob -nocomplain -tails -directory $fram_dir *] {
            regsub {:[0-9]+$} $f "" cname
            if {$cname ne ""} { lappend raw_cells $cname }
        }
    }
    set all_cells [lsort -unique $raw_cells]

    # Preferred clock tree buffer/inverter candidates (verified in SMIC180 UHD FRAM)
    set preferred_clk {
        CLKBUFUHDV2 CLKBUFUHDV3 CLKBUFUHDV4 CLKBUFUHDV6 CLKBUFUHDV8 CLKBUFUHDV16
        CLKINUHDV2  CLKINUHDV3  CLKINUHDV4  CLKINUHDV6  CLKINUHDV8  CLKINUHDV16
    }

    foreach c $all_cells {
        if {[regexp -nocase {^(WELLTAP|WTAP|TAPCELL|F_TAP|TAP|FILLTIE|F_FILLTIE)} $c]} {
            lappend info(tap) $c
        } elseif {[regexp -nocase {^(ENDCAP|F_END|BOUND|DCAP_END|CAP_END)} $c]} {
            lappend info(endcap) $c
        } elseif {[regexp -nocase {^(TIE|F_TIE)(H|HI|1)|^PULLUHD1} $c]} {
            lappend info(tie_hi) $c
        } elseif {[regexp -nocase {^(TIE|F_TIE)(L|LO|0)|^PULLUHD0} $c]} {
            lappend info(tie_lo) $c
        } elseif {[regexp -nocase {^(DCAP|DECAP|F_DCAP|F_DECAP|FILLCAP|FCAP)} $c]} {
            lappend info(decap) $c
        } elseif {[regexp -nocase {^(FILL|F_FILL)} $c]} {
            lappend info(filler) $c
        } elseif {[regexp -nocase {^(ANT|F_ANT|F_DIODE|DIODE)} $c]} {
            lappend info(antenna) $c
        } elseif {[regexp -nocase {^(DLY|DEL)} $c]} {
            lappend info(delay) $c
        }
    }

    foreach p $preferred_clk {
        if {[lsearch -exact $all_cells $p] >= 0} {
            lappend info(clk_refs) $p
        }
    }

    set info(decap)  [sort_cells_by_width_desc $info(decap)]
    set info(filler) [sort_cells_by_width_desc $info(filler)]
    # Prefer standard F_DIODEUHD2 first if present
    set idx_d [lsearch -exact $info(antenna) "F_DIODEUHD2"]
    if {$idx_d > 0} {
        set info(antenna) [linsert [lreplace $info(antenna) $idx_d $idx_d] 0 "F_DIODEUHD2"]
    }

    return [array get info]
}

# --- Helper: Load SMIC180 6M Foundry Antenna Rules onto current Milkyway lib ---
proc load_uhd_antenna_rules {} {
    global ANTENNA_TCL
    if {![file exists $ANTENNA_TCL]} {
        error "Official SMIC antenna rule file not found: $ANTENNA_TCL"
    }
    source $ANTENNA_TCL
    puts "INFO: Loaded SMIC180 6M antenna rules -> $ANTENNA_TCL"
}

# --- Helper: Load & verify TLU+ parasitic models (must be called in EVERY icc_shell session!) ---
proc load_uhd_tluplus {} {
    global TLU_MAX TLU_MIN TLU_MAP
    set_tlu_plus_files \
        -max_tluplus  $TLU_MAX \
        -min_tluplus  $TLU_MIN \
        -tech2itf_map $TLU_MAP
    set tlu_ok [check_tlu_plus_files]
    puts "INFO: TLU+ loaded (check_tlu_plus_files = $tlu_ok)"
    if {$tlu_ok != 1} {
        error "TLU+ check failed! Cannot proceed with placement/extraction."
    }
}

# --- Helper: Connect PG nets for 4-rail Tapless SMIC180 UHD (VDD/VSS + VNW/VPW) ---
proc connect_uhd_pg_nets {} {
    derive_pg_connection -power_net VDD -ground_net VSS -power_pin VDD -ground_pin VSS
    catch {
        derive_pg_connection -power_net VDD -ground_net VSS -power_pin VNW -ground_pin VPW
    }
    derive_pg_connection -power_net VDD -ground_net VSS -tie
}

puts "======================================================================"
puts " SMIC180 UHD Flow Config : DESIGN=$DESIGN_NAME | CLOCK=${clk_tag}ns ([format %.2f [expr {1000.0/$clock_ns}]] MHz)"
puts " CORE_UTIL=$core_util | CORE_MARGIN=${core_margin}um | TAP_DIST=${tap_dist}um"
puts " DC_OUT_DIR  = $DC_OUT_DIR"
puts " ICC_RPT_DIR = $ICC_RPT_DIR"
puts "======================================================================"
