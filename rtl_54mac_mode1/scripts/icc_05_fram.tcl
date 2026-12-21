# =============================================================================
# icc_05_fram.tcl — ICC Stage 5: Generate Macro Block Abstraction & FRAM View
#                   for Top-Level Multi-Macro Integration (matches teacher 7_fram.tcl)
#
# Usage (from rtl_54mac_mode1/):
#   CLOCK_NS=6.35 icc_shell -f scripts/icc_05_fram.tcl | tee logs/icc_05_fram.log
# =============================================================================

source [file join [file dirname [file normalize [info script]]] common_env.tcl]

if {![file exists $MW_LIB_DIR]} {
    error "Milkyway library not found: $MW_LIB_DIR (run icc_01..04 first)"
}

open_mw_lib $MW_LIB_DIR
open_mw_cel $DESIGN_NAME

create_block_abstraction
save_mw_cel -as $DESIGN_NAME
close_mw_lib

open_mw_lib $MW_LIB_DIR
open_mw_cel $DESIGN_NAME

create_macro_fram
puts "INFO: FRAM done -> [file join $MW_LIB_DIR FRAM]"
close_mw_lib
exit
