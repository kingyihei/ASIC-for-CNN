#!/usr/bin/env bash
# =============================================================================
# run_vcs_sim.sh — Unified VCS Verification + SAIF Activity Dump (rtl_54mac_mode1)
#
# Modes:
#   bash scripts/run_vcs_sim.sh rtl            [CLK_NS]
#   bash scripts/run_vcs_sim.sh gate           [CLK_NS]  (DC mapped netlist, 0-delay)
#   bash scripts/run_vcs_sim.sh saif           [CLK_NS]  (DC netlist + 20-frame SAIF)
#   bash scripts/run_vcs_sim.sh postroute      [CLK_NS]  (ICC post-route + SS MAX SDF)
#   bash scripts/run_vcs_sim.sh postroute_min  [CLK_NS]  (ICC post-route + FF MIN SDF Hold)
#   bash scripts/run_vcs_sim.sh postroute_all  [CLK_NS]  (Runs BOTH SS MAX + FF MIN SDF!)
#
# Optional env overrides:
#   MAX_FRAMES=100   FAST_ONLY=0   SAIF=1   PDK_ROOT=...
# =============================================================================
set -euo pipefail

MODE="${1:-gate}"
CLK_RAW="${2:-10.0}"

CLK_TAG=$(python3 -c "v=float('${CLK_RAW}'); s=f'{v:.1f}'; print(s if abs(v-float(s))<1e-4 else f'{v:.2f}')" 2>/dev/null || echo "${CLK_RAW}")

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RTL_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PDK="${PDK_ROOT:-/public/digital_LIB/lib/std/SCC018UG_UHD_RVT_V0.4a}"
STD_VERILOG="${PDK}/verilog/scc018ug_uhd_rvt.v"
VEC_DIR="${RTL_DIR}/sim_vectors"
SIM_WORK="${RTL_DIR}/sim_work/${MODE}_${CLK_TAG}ns"
LOG_DIR="${RTL_DIR}/logs"

mkdir -p "${SIM_WORK}" "${LOG_DIR}"

if [[ ! -f "${VEC_DIR}/pub_conv_w.hex" ]]; then
    echo "ERROR: Missing ${VEC_DIR}/pub_conv_w.hex! Copy sim_vectors/ alongside rtl_54mac_mode1/."
    exit 1
fi

DC_DIR="${RTL_DIR}/reports/dc_54mac_m1_${CLK_TAG}ns"
if [[ ! -f "${DC_DIR}/cnn_top_mapped.v" ]]; then
    ALT_TAG="${CLK_TAG%.0}"
    if [[ -f "${RTL_DIR}/reports/dc_54mac_m1_${ALT_TAG}ns/cnn_top_mapped.v" ]]; then
        DC_DIR="${RTL_DIR}/reports/dc_54mac_m1_${ALT_TAG}ns"
    fi
fi
ICC_DIR="${RTL_DIR}/reports/icc_54mac_m1_${CLK_TAG}ns"

TB_FILE="${SCRIPT_DIR}/tb_cnn_top_gate.sv"
VCS_FLAGS=(-full64 -sverilog +v2k -timescale=1ns/1ps "+define+CLK_PERIOD=${CLK_TAG}")
SIM_ARGS=("+VEC_DIR=${VEC_DIR}")
MAX_FRAMES="${MAX_FRAMES:-100}"
FAST_ONLY="${FAST_ONLY:-0}"
SAIF_EN="${SAIF:-0}"
SAIF_OUT="${SIM_WORK}/cnn_m1_${MODE}_${CLK_TAG}ns.saif"

case "${MODE}" in
    rtl)
        SRC_FILES=(
            "${RTL_DIR}/mac9_s0_54.v"
            "${RTL_DIR}/mac_core_54_m1.v"
            "${RTL_DIR}/param_regfile_m1.v"
            "${RTL_DIR}/input_linebuf_sr.v"
            "${RTL_DIR}/post_pool_buf_m1.v"
            "${RTL_DIR}/fc_pipe_1mac.v"
            "${RTL_DIR}/out_nibble_tx.v"
            "${RTL_DIR}/ctrl_fsm_m1.v"
            "${RTL_DIR}/cnn_top.v"
            "${TB_FILE}"
        )
        ;;
    gate)
        NETLIST="${DC_DIR}/cnn_top_mapped.v"
        [[ -f "${NETLIST}" ]] || { echo "ERROR: Missing ${NETLIST}"; exit 1; }
        VCS_FLAGS+=(+nospecify +notimingchecks +delay_mode_zero)
        SRC_FILES=(-v "${STD_VERILOG}" "${NETLIST}" "${TB_FILE}")
        ;;
    saif)
        NETLIST="${DC_DIR}/cnn_top_mapped.v"
        [[ -f "${NETLIST}" ]] || { echo "ERROR: Missing ${NETLIST}"; exit 1; }
        SAIF_EN=1
        MAX_FRAMES="${MAX_FRAMES:-20}"
        FAST_ONLY=1
        VCS_FLAGS+=(+nospecify +notimingchecks +delay_mode_zero)
        SRC_FILES=(-v "${STD_VERILOG}" "${NETLIST}" "${TB_FILE}")
        ;;
    postroute)
        NETLIST="${ICC_DIR}/cnn_top_postroute.v"
        SDF_FILE="${ICC_DIR}/cnn_top_postroute.sdf"
        [[ -f "${NETLIST}" ]]  || { echo "ERROR: Missing ${NETLIST}"; exit 1; }
        [[ -f "${SDF_FILE}" ]] || { echo "ERROR: Missing ${SDF_FILE}"; exit 1; }
        NEG_VERILOG="${PDK}/verilog/scc018ug_uhd_rvt_neg.v"
        [[ -f "${NEG_VERILOG}" ]] && POST_STD_V="${NEG_VERILOG}" || POST_STD_V="${STD_VERILOG}"
        VCS_FLAGS+=(+delay_mode_path -diag=sdf:verbose +sdfverbose +neg_tchk -negdelay -sdf "max:tb_cnn_top.dut:${SDF_FILE}")
        SRC_FILES=(-v "${POST_STD_V}" "${NETLIST}" "${TB_FILE}")
        ;;
    postroute_min)
        NETLIST="${ICC_DIR}/cnn_top_postroute.v"
        SDF_FILE="${ICC_DIR}/cnn_top_postroute.sdf"
        [[ -f "${NETLIST}" ]]  || { echo "ERROR: Missing ${NETLIST}"; exit 1; }
        [[ -f "${SDF_FILE}" ]] || { echo "ERROR: Missing ${SDF_FILE}"; exit 1; }
        NEG_VERILOG="${PDK}/verilog/scc018ug_uhd_rvt_neg.v"
        [[ -f "${NEG_VERILOG}" ]] && POST_STD_V="${NEG_VERILOG}" || POST_STD_V="${STD_VERILOG}"
        VCS_FLAGS+=(+delay_mode_path -diag=sdf:verbose +sdfverbose +neg_tchk -negdelay -sdf "min:tb_cnn_top.dut:${SDF_FILE}")
        SRC_FILES=(-v "${POST_STD_V}" "${NETLIST}" "${TB_FILE}")
        ;;
    postroute_all)
        echo "=== Running BOTH Post-Route SS (MAX) and FF (MIN) SDF Simulations ==="
        bash "${SCRIPT_DIR}/run_vcs_sim.sh" postroute     "${CLK_RAW}"
        bash "${SCRIPT_DIR}/run_vcs_sim.sh" postroute_min "${CLK_RAW}"
        exit 0
        ;;
    *)
        echo "Usage: bash scripts/run_vcs_sim.sh {rtl|gate|saif|postroute|postroute_min|postroute_all} [CLOCK_NS]"
        exit 1
        ;;
esac

if [[ "${SAIF_EN}" == "1" ]]; then
    VCS_FLAGS+=(+define+DUMP_SAIF -debug_acc+pp)
    SIM_ARGS+=("+SAIF_OUT=${SAIF_OUT}")
fi

SIM_ARGS+=("+MAX_FRAMES=${MAX_FRAMES}" "+FAST_ONLY=${FAST_ONLY}")

echo "======================================================================"
echo " VCS Mode=${MODE} | CLK=${CLK_TAG}ns | MAX_FRAMES=${MAX_FRAMES} | SAIF=${SAIF_EN}"
echo " WorkDir : ${SIM_WORK}"
echo "======================================================================"

cd "${SIM_WORK}"
rm -f sdfAnnotateInfo
vcs "${VCS_FLAGS[@]}" -o simv "${SRC_FILES[@]}" -l "${LOG_DIR}/vcs_compile_${MODE}_${CLK_TAG}ns.log"
if [[ "${MODE}" == "postroute" || "${MODE}" == "postroute_min" ]]; then
    echo "=== SDF Back-Annotation Summary (${MODE}) ==="
    grep -E "SDF file:|Total errors:|Total warnings:" "${LOG_DIR}/vcs_compile_${MODE}_${CLK_TAG}ns.log" | tail -n 6 || true
    if [[ -f sdfAnnotateInfo ]]; then
        echo "=== sdfAnnotateInfo (${MODE}) ==="
        head -n 36 sdfAnnotateInfo
    fi
fi
./simv "${SIM_ARGS[@]}" -l "${LOG_DIR}/vcs_run_${MODE}_${CLK_TAG}ns.log"

echo "INFO: VCS ${MODE} simulation finished! Log -> ${LOG_DIR}/vcs_run_${MODE}_${CLK_TAG}ns.log"
if [[ "${SAIF_EN}" == "1" && -f "${SAIF_OUT}" ]]; then
    echo "INFO: SAIF ready -> ${SAIF_OUT}"
    echo "      Feed to power report: SAIF_FILE=${SAIF_OUT} CLOCK_NS=${CLK_TAG} ..."
fi
