# `rtl_54mac_mode1` Linux Server Flow (DC + ICG + Formality + VCS + ICC)

## 1. Quick Overview
- **Architecture**: `54` Conv MACs (`2×27` fused 9-term CSA SOP) + **`1` Pipelined Mode-1 FC MAC** (`fc_pipe_1mac`)
- **Mode 1 Full Weight Storage (`394 B = 3,152 bit`)**:
  - `in_type = 2'b01`: `57` words (`114 B` = `w_conv1 + b_conv1 + w_conv2 + b_conv2`)
  - `in_type = 2'b10`: `140` words (`270 B w_fc + 10 B b_fc`)
  - `in_type = 2'b00`: Continuous `392` words/img streaming (**`392.30` cycles/img** steady state with Zero-Skip ON; **`419.01`** cycles/img with Zero-Skip OFF!)
- **ICG Clock Gating**: Enabled by default (`GATE_CLOCK=1`, `-minimum_bitwidth 12 -max_fanout 96` → `68` Foundry `CLKLANQUHDV1` cells, `95.5%` gated registers, `+0.35 ns` setup / `+0.05 ns` hold guardband). Pass 2 protects genuine `rst_n` FFs and remaps all ~4,900 non-reset FFs to compact `DQUHDV0P7` (`39.51 µm²`).

## 1.5 Verified DC Benchmark (SMIC 180 nm UHD, `392.30 cyc/img`, 0 Violations)
| Target | Freq (MHz) | Cell Area (µm²) | Budget (`375.4k`) | ICGs / Gated% | Latency (µs/img) | FPS |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `15.0 ns` | 66.67 | **`382,704.3`** | `101.93%` | `68 / 95.5%` | `5.88` | `169,938` |
| `12.0 ns` | 83.33 | **`385,521.0`** | `102.69%` | `68 / 95.5%` | `4.71` | `212,422` |
| `10.0 ns` | 100.00 | **`390,381.2`** | `103.98%` | `68 / 95.5%` | `3.92` | `254,907` |
| `9.0 ns` | 111.11 | **`390,627.7`** | `104.05%` | `68 / 95.5%` | `3.53` | `283,230` |
| `8.0 ns` | 125.00 | **`397,448.5`** | `105.86%` | `68 / 95.5%` | `3.14` | `318,634` |

---

## 2. Step-by-Step Server Commands (`linuxapp6`)

Upload `ASIC-for-CNN/rtl_54mac_mode1` to `~/jhupload/rtl_54mac_mode1`, then run:

```bash
source /public/bashsoft/digital.sh
rm -rf ~/work/rtl_54mac_mode1
cp -r ~/jhupload/rtl_54mac_mode1 ~/work/rtl_54mac_mode1
cd ~/work/rtl_54mac_mode1
mkdir -p logs
sed -i 's/\r$//' scripts/*.sh scripts/*.tcl scripts/*.py
chmod +x scripts/run_vcs_sim.sh scripts/parse_summary.py
```

### Step 1: DC Multi-Frequency Sweep (15.0 / 12.0 / 10.0 / 9.0 / 8.0 ns, ICG ON)
```bash
for T in 15.0 12.0 10.0 9.0 8.0; do
  echo "=== [Mode1+ICG] Synthesizing CLOCK_NS=${T} ns ==="
  CLOCK_NS=$T dc_shell -f scripts/dc_synth.tcl    < /dev/null > logs/dc_${T}ns.log 2>&1
  CLOCK_NS=$T dc_shell -f scripts/dc_check_ff.tcl < /dev/null > logs/dc_ff_${T}ns.log 2>&1
done

python3 scripts/parse_summary.py
grep -E "Protecting|Sequential Audit" logs/dc_*.log
```

### Step 2: Gate-Level VCS Verification + SAIF Activity Dump (e.g. `10.0 ns`)
```bash
bash scripts/run_vcs_sim.sh gate 10.0
bash scripts/run_vcs_sim.sh saif 10.0
# Optional Formality RTL-vs-Gate equivalence check (verifies ICG!)
CLOCK_NS=10.0 fm_shell -f scripts/fm_check.tcl > logs/fm_10.0ns.log 2>&1
tail -n 15 logs/fm_10.0ns.log
```

### Step 3: ICC Physical Implementation (adjust `CORE_UTIL` / `CLOCK_NS` based on DC area!)
> Note: For `760 × 760 µm` Die (Core `730 × 730 = 532,900 µm²`), pick `CORE_UTIL = DC_Area / 528,000` (e.g., if DC area is `385k`, use `CORE_UTIL=0.73`; if `400k`, use `CORE_UTIL=0.76 MAX_DENSITY=0.82`).

```bash
export CLOCK_NS=10.0
export CORE_UTIL=0.73
export MAX_DENSITY=0.80
export SAIF_FILE=~/work/rtl_54mac_mode1/sim_work/saif_10.0ns/cnn_m1_saif_10.0ns.saif

icc_shell -f scripts/icc_01_init.tcl             > logs/icc_01_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_02_floorplan.tcl        > logs/icc_02_${CLOCK_NS}ns.log 2>&1
cat reports/icc_54mac_m1_${CLOCK_NS}ns/02_floorplan_summary.rpt

icc_shell -f scripts/icc_03_place_cts_route.tcl  > logs/icc_03_${CLOCK_NS}ns.log 2>&1
python3 scripts/parse_summary.py
```

### Step 4: Post-Route SDF Timing Simulation
```bash
bash scripts/run_vcs_sim.sh postroute 10.0
```
