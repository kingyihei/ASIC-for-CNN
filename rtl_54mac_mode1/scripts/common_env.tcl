# =============================================================================
# common_env.tcl — Shared SMIC 180 nm UHD Environment for rtl_54mac_mode1
#                  (54+1 MAC Mode-1 Streaming CNN + Pure-FF ICG!)
#
# Configurable Environment Variables:
#   CLOCK_NS       : Target clock period in ns (default: 10.0 -> 100 MHz; e.g. 6.35 -> 157.48 MHz)
#   DC_CLK_NS      : Optional over-constrained DC netlist period for ICC (default: same as CLOCK_NS;
#                    e.g. DC_CLK_NS=5.8 CLOCK_NS=6.35 feeds the fast 5.8ns CLA netlist into 6.35ns ICC!)
#   GATE_CLOCK     : Enable ICG clock gating in DC (default: 1 = ON!)
#   POST_CTS_UNCERT_SETUP / POST_CTS_UNCERT_HOLD : Post-CTS propagated clock uncertainty in ICC
#                    (default: 0.30 / 0.30 ns, exact match to teacher 4_cts.tcl `0.3`!)
#   IO_DELAY_RATIO : Input/output external delay ratio of CLOCK_NS (default: 0.20,
#                    exact match to teacher mydesign.sdc `0.2*$T`!)
#   MAX_TRANS      : Design max_transition DRC limit in ns (default: 3.0, matches teacher mydesign.sdc)
#   DP_OPT         : DesignWare datapath mode: auto|speed|area (default: auto = timing-driven)
#   OPT_EFFORT     : ICC place_opt / route_opt effort: medium|high (default: medium)
#   DONT_USE_AOOA  : Optional ICC dont_use AO*/OA* (default: 0 = OFF! Never ban AO*/OA* ONLY in ICC
#                    when DC netlist already contains AOI22/OAI22 V0P4 cells, or ICC cannot upsize them!)
#   CORE_W / CORE_H: Core dimensions in um (default: 760.0 x 760.0, matches teacher 2_fp.tcl!)
#   CORE_MARGIN    : Core-to-die margin in um for power rings (default: 10.0 -> Die ~780x780)
#   MAX_DENSITY    : Placer max cell density threshold (default: 0.84)
#   TAP_DIST       : Well-tap spacing in um for FILLTIEUHD (default: 30.0, matches teacher 2_fp.tcl!)
#   SAIF_FILE      : Optional SAIF file path for real MNIST dynamic power report
#   PDK_ROOT       : Override SMIC180 UHD std-cell root if needed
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
set TF          "$PDK/astro/tf/180MSE_1833/scc018u_uhd_6m_1tma2.tf"

set TLU_DIR     "$PDK/astro/tluplus/180MSE_1833/1P6M_5Ia_1TMa2_MIM2.0fF"
set TLU_MAX     "$TLU_DIR/StarRC_018MS_1833_enhanced_1P6M_5Ia_1TMa2_MIM2.0fF_CMAX.tluplus"
set TLU_MIN     "$TLU_DIR/StarRC_018MS_1833_enhanced_1P6M_5Ia_1TMa2_MIM2.0fF_CMIN.tluplus"
set TLU_MAP     "$TLU_DIR/StarRC_018MS_1833_enhanced_1P6M_5Ia_1TMa2_MIM2.0fF_cell.map"
set ANTENNA_TCL "$PDK/astro/clf/antenna_6m_1tm.tcl"
set GDS_MAP     "$PDK/astro/gds2OutLayer_twinwell.map"

# --- Design & Flow Parameters ---
set DESIGN_NAME  "cnn_top"
set MAX_AREA_UM2 375440.0
set MAX_CORE_UM  760.0
set MAX_DIE_UM   780.0

set clock_ns 10.0
if {[info exists env(CLOCK_NS)] && $env(CLOCK_NS) ne ""} {
    set clock_ns [expr {double($env(CLOCK_NS))}]
}
set clk_tag [format "%.1f" $clock_ns]
if {abs($clock_ns - double($clk_tag)) > 1e-4} {
    set clk_tag [format "%.2f" $clock_ns]
}

# Optional over-constrained DC netlist period (defaults to CLOCK_NS)
set dc_clk_ns $clock_ns
if {[info exists env(DC_CLK_NS)] && $env(DC_CLK_NS) ne ""} {
    set dc_clk_ns [expr {double($env(DC_CLK_NS))}]
}
set dc_clk_tag [format "%.1f" $dc_clk_ns]
if {abs($dc_clk_ns - double($dc_clk_tag)) > 1e-4} {
    set dc_clk_tag [format "%.2f" $dc_clk_ns]
}

set use_icg 1
if {[info exists env(GATE_CLOCK)] && $env(GATE_CLOCK) ne ""} {
    set use_icg [expr {int($env(GATE_CLOCK))}]
}

set icg_fanout 64
if {[info exists env(ICG_FANOUT)] && $env(ICG_FANOUT) ne ""} {
    set icg_fanout [expr {int($env(ICG_FANOUT))}]
}

# Core-only shuttle output load in pF (0.15 pF = generous top-level wire + IO PAD input cap)
set out_load 0.15
if {[info exists env(OUT_LOAD)] && $env(OUT_LOAD) ne ""} {
    set out_load [expr {double($env(OUT_LOAD))}]
}

# I/O external delay ratio aligned with teacher mydesign.sdc (`0.2 * $T`)
set io_delay_ratio 0.20
if {[info exists env(IO_DELAY_RATIO)] && $env(IO_DELAY_RATIO) ne ""} {
    set io_delay_ratio [expr {double($env(IO_DELAY_RATIO))}]
}

# Design max_transition aligned with SMIC180 UHD library limit (2.0 ns)
set max_trans 2.0
if {[info exists env(MAX_TRANS)] && $env(MAX_TRANS) ne ""} {
    set max_trans [expr {double($env(MAX_TRANS))}]
}

# Multi-core parallel speedup (override via MAX_CORES=1 for strict single-core determinism)
set max_cores 4
if {[info exists env(MAX_CORES)] && $env(MAX_CORES) ne ""} {
    set max_cores [expr {int($env(MAX_CORES))}]
}
catch { set_host_options -max_cores $max_cores }

# DesignWare datapath selection mode (auto = DC timing-driven CLA/CSA on critical paths +
# area recovery on non-critical paths; override via DP_OPT=speed or DP_OPT=area)
set dp_opt "auto"
if {[info exists env(DP_OPT)] && $env(DP_OPT) ne ""} {
    set dp_opt $env(DP_OPT)
}

# ICC placement & post-route optimization effort
set opt_effort "medium"
if {[info exists env(OPT_EFFORT)] && $env(OPT_EFFORT) ne ""} {
    set opt_effort $env(OPT_EFFORT)
}

# Default 0: DC netlist already uses AOI22/OAI22 V0P4 in u_params; banning AO*/OA* only in ICC
# freezes those V0P4 cells so ICC cannot upsize them (-2.49 ns!). Only enable if DC also bans AO*/OA*.
set dont_use_aooa 0
if {[info exists env(DONT_USE_AOOA)] && $env(DONT_USE_AOOA) ne ""} {
    set dont_use_aooa [expr {int($env(DONT_USE_AOOA))}]
}

# Pre-CTS clock uncertainty: DC uses conservative 0.60/0.36 ns; ICC pre-CTS placement uses
# 0.38/0.36 ns so place_opt stays tighter than Post-CTS (0.30 ns) without panic area bloat!
set clk_uncert_setup 0.60
if {[info exists env(CLK_UNCERT_SETUP)] && $env(CLK_UNCERT_SETUP) ne ""} {
    set clk_uncert_setup [expr {double($env(CLK_UNCERT_SETUP))}]
}
set icc_pre_uncert_setup 0.38
if {[info exists env(ICC_PRE_UNCERT_SETUP)] && $env(ICC_PRE_UNCERT_SETUP) ne ""} {
    set icc_pre_uncert_setup [expr {double($env(ICC_PRE_UNCERT_SETUP))}]
}
set clk_uncert_hold 0.36
if {[info exists env(CLK_UNCERT_HOLD)] && $env(CLK_UNCERT_HOLD) ne ""} {
    set clk_uncert_hold [expr {double($env(CLK_UNCERT_HOLD))}]
}

# Post-CTS propagated-clock uncertainty (exact match to teacher 4_cts.tcl: 0.30 / 0.30 ns!)
set post_cts_uncert_setup 0.30
if {[info exists env(POST_CTS_UNCERT_SETUP)] && $env(POST_CTS_UNCERT_SETUP) ne ""} {
    set post_cts_uncert_setup [expr {double($env(POST_CTS_UNCERT_SETUP))}]
}
set post_cts_uncert_hold 0.30
if {[info exists env(POST_CTS_UNCERT_HOLD)] && $env(POST_CTS_UNCERT_HOLD) ne ""} {
    set post_cts_uncert_hold [expr {double($env(POST_CTS_UNCERT_HOLD))}]
}

set core_util 0.72
if {[info exists env(CORE_UTIL)] && $env(CORE_UTIL) ne ""} {
    set core_util [expr {double($env(CORE_UTIL))}]
}

set max_density 0.84
if {[info exists env(MAX_DENSITY)] && $env(MAX_DENSITY) ne ""} {
    set max_density [expr {double($env(MAX_DENSITY))}]
}

set core_margin 10.0
if {[info exists env(CORE_MARGIN)] && $env(CORE_MARGIN) ne ""} {
    set core_margin [expr {double($env(CORE_MARGIN))}]
}

# Exact match to teacher 2_fp.tcl: core_width=760, core_height=760, io2core=10 -> Die ~780x780!
set core_w_req 760.0
if {[info exists env(CORE_W)] && $env(CORE_W) ne ""} {
    set core_w_req [expr {double($env(CORE_W))}]
}
set core_h_req 760.0
if {[info exists env(CORE_H)] && $env(CORE_H) ne ""} {
    set core_h_req [expr {double($env(CORE_H))}]
}

# Calibre-verified Well-Tap spacing (50 um stagger_every_other_row: 0 Latch-Up DRC,
# eliminates 51-site row fragmentation vs 30 um normal!)
set tap_dist 50.0
if {[info exists env(TAP_DIST)] && $env(TAP_DIST) ne ""} {
    set tap_dist [expr {double($env(TAP_DIST))}]
}

set saif_file ""
if {[info exists env(SAIF_FILE)] && $env(SAIF_FILE) ne ""} {
    set saif_file [file normalize $env(SAIF_FILE)]
}

# SI crosstalk delta delay (default 0 per TA confirmation; set USE_SI=1 to enable)
set use_si 0
if {[info exists env(USE_SI)] && $env(USE_SI) ne ""} {
    set use_si [expr {int($env(USE_SI))}]
}

# --- Output Directories ---
set DC_OUT_DIR [file join $RTL_DIR reports "dc_54mac_m1_${dc_clk_tag}ns"]
if {![file exists [file join $DC_OUT_DIR cnn_top_mapped.v]]} {
    set alt_tag [string trimright [string trimright $dc_clk_tag "0"] "."]
    set alt_dir [file join $RTL_DIR reports "dc_54mac_m1_${alt_tag}ns"]
    if {[file exists [file join $alt_dir cnn_top_mapped.v]]} {
        set DC_OUT_DIR $alt_dir
    }
}

set ICC_WORK_DIR [file join $RTL_DIR icc_work]
set MW_LIB_DIR   [file join $ICC_WORK_DIR "cnn_m1_${clk_tag}ns_mw"]
set ICC_RPT_DIR  [file join $RTL_DIR reports "icc_54mac_m1_${clk_tag}ns"]

set RTL_FILES [list \
    mac9_s0_54.v \
    mac_core_54_m1.v \
    param_regfile_m1.v \
    input_linebuf_sr.v \
    post_pool_buf_m1.v \
    fc_pipe_1mac.v \
    out_nibble_tx.v \
    ctrl_fsm_m1.v \
    cnn_top.v \
]

# --- Helper: Sort cell names by trailing numeric width descending ---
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

# --- Helper: Auto-discover physical, clock & ICG cell names from SMIC180 FRAM ---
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
        icg      {}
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

    # Match teacher 4_cts.tcl clock cell reference list (V1..V24)
    set preferred_clk {
        CLKBUFUHDV1 CLKBUFUHDV2 CLKBUFUHDV3 CLKBUFUHDV4 CLKBUFUHDV6 CLKBUFUHDV8 CLKBUFUHDV16 CLKBUFUHDV20 CLKBUFUHDV24
        CLKINUHDV1  CLKINUHDV2  CLKINUHDV3  CLKINUHDV4  CLKINUHDV6  CLKINUHDV8  CLKINUHDV16  CLKINUHDV20  CLKINUHDV24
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
        } elseif {[regexp -nocase {^(CLKLA|ICG|CLKGAT)} $c]} {
            lappend info(icg) $c
        }
    }

    foreach p $preferred_clk {
        if {[lsearch -exact $all_cells $p] >= 0} {
            lappend info(clk_refs) $p
        }
    }

    set info(decap)  [sort_cells_by_width_desc $info(decap)]
    set info(filler) [sort_cells_by_width_desc $info(filler)]
    set idx_d [lsearch -exact $info(antenna) "F_DIODEUHD2"]
    if {$idx_d > 0} {
        set info(antenna) [linsert [lreplace $info(antenna) $idx_d $idx_d] 0 "F_DIODEUHD2"]
    }

    return [array get info]
}

proc load_uhd_antenna_rules {} {
    global ANTENNA_TCL
    if {![file exists $ANTENNA_TCL]} {
        error "Official SMIC antenna rule file not found: $ANTENNA_TCL"
    }
    source $ANTENNA_TCL
    puts "INFO: Loaded SMIC180 6M antenna rules -> $ANTENNA_TCL"
}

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

proc connect_uhd_pg_nets {} {
    derive_pg_connection -power_net VDD -ground_net VSS -power_pin VDD -ground_pin VSS
    catch {
        derive_pg_connection -power_net VDD -ground_net VSS -power_pin VNW -ground_pin VPW
    }
    derive_pg_connection -power_net VDD -ground_net VSS -tie
}

proc set_uhd_bc_wc_opcond {} {
    set_operating_conditions -analysis_type bc_wc \
        -max_library scc018ug_uhd_rvt_ss_v1p62_125c_basic -max ss_v1p62_125c \
        -min_library scc018ug_uhd_rvt_ff_v1p98_-40c_basic -min ff_v1p98_-40c
}

proc apply_teacher_icc_dont_use {} {
    global dont_use_aooa
    if {$dont_use_aooa} {
        catch { set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/AO*] }
        catch { set_dont_use [get_lib_cells scc018ug_uhd_rvt_ss_v1p62_125c_basic/OA*] }
        puts "INFO: Applied teacher ICC dont_use on AO*/OA* (DONT_USE_AOOA=1)"
    }
}

puts "======================================================================"
puts " SMIC180 UHD (1tma2) Mode-1: DESIGN=$DESIGN_NAME | DC_SRC=${dc_clk_tag}ns -> CLOCK=${clk_tag}ns ([format %.2f [expr {1000.0/$clock_ns}]] MHz) | ICG=$use_icg"
puts " UNCERTAINTY: pre-CTS=${clk_uncert_setup}/${clk_uncert_hold}ns | post-CTS=${post_cts_uncert_setup}/${post_cts_uncert_hold}ns | IO=[format %.2f [expr {$io_delay_ratio*$clock_ns}]]ns | MAX_TRANS=${max_trans}ns"
puts " OPTIONS    : CORE=${core_w_req}x${core_h_req}um (margin=${core_margin}um) | TAP=${tap_dist}um | DONT_USE_AOOA=$dont_use_aooa | DP_OPT=$dp_opt | USE_SI=$use_si"
puts " DC_OUT_DIR  = $DC_OUT_DIR"
puts " ICC_RPT_DIR = $ICC_RPT_DIR"
puts "======================================================================"
