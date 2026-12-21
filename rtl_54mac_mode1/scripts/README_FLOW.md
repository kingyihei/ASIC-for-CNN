# `rtl_54mac_mode1` Linux Server Flow (DC + ICG + Formality + VCS + ICC)

## 1. Quick Overview
- **Architecture**: `54` Conv MACs (`2×27` fused 9-term CSA SOP) + **`1` Pipelined Mode-1 FC MAC** (`fc_pipe_1mac`)
- **Mode 1 Full Weight Storage (`394 B = 3,152 bit`)**:
  - `in_type = 2'b01`: `57` words (`114 B` = `w_conv1 + b_conv1 + w_conv2 + b_conv2`)
  - `in_type = 2'b10`: `140` words (`270 B w_fc + 10 B b_fc`)
  - `in_type = 2'b00`: Continuous `392` words/img streaming (**`392.30` cycles/img** steady state with Zero-Skip ON; **`419.01`** cycles/img with Zero-Skip OFF!)
- **ICG Clock Gating**: Enabled by default (`GATE_CLOCK=1`, `-minimum_bitwidth 12 -max_fanout 96` → `68` Foundry `CLKLANQUHDV1` cells, `95.5%` gated registers, `+0.35 ns` setup / `+0.05 ns` hold guardband). Pass 2 protects genuine `rst_n` FFs and remaps all ~4,900 non-reset FFs to compact `DQUHDV0P7` (`39.51 µm²`).

## 1.5 Verified Signoff Benchmark (SMIC 180 nm UHD, `392.30 cyc/img`, Tape-Out Ready)
- **Final Signed-Off Tape-Out Point (`DC 6.00 ns -> ICC 6.35 ns` / `157.48 MHz`, Core `760 × 760 µm`, Die `779.92 × 779.36 µm`)**:
  - **DC (`6.00 ns`, ICG ON)**: `WNS = 0.00 / TNS = 0.00`, `451,296 µm²`, `153` ICG (`83.89%` gated), `lvs_nocase` clean
  - **ICC (`6.35 ns`)**: Setup **`0.00 / 0`**, Hold **`0.00 / 0`**, **0 Open / 0 DRC / 0 Antenna** (pure layer-hopping, 0 diodes), **0 PG Errors**, **96 boundary PG pins** (`0.48 mV` / `0.06%` IR-drop), **31 on-track M2 pins**, pure `F_FILLUHD32..1` + DFM + redundant vias, `FRAM` view exported
  - **VCS Post-Route Dual-Corner SDF (`MAX` + `MIN`)**: **`0 errors / 0 warnings`**, **`100.00%` Pathdelays (`113,119/113,119`)**, **`98.35%` Tchecks** (only 153 ICG tied-off `TE=0`), **`9,548 / 9,548` nibbles 0 errors**
  - **Calibre Foundry DRC (424 checks) & LVS**: **0 real physical DRC errors** (only 7 full-chip metal-density/border waivers), **LVS `CORRECT` (green smiley)**

| Target | Freq (MHz) | Cell Area (µm²) | Budget (`375.4k`) | ICGs / Gated% | Latency (µs/img) | FPS |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `15.0 ns` | 66.67 | **`382,704.3`** | `101.93%` | `68 / 95.5%` | `5.88` | `169,938` |
| `12.0 ns` | 83.33 | **`385,521.0`** | `102.69%` | `68 / 95.5%` | `4.71` | `212,422` |
| `10.0 ns` | 100.00 | **`390,381.2`** | `103.98%` | `68 / 95.5%` | `3.92` | `254,907` |
| `9.0 ns` | 111.11 | **`390,627.7`** | `104.05%` | `68 / 95.5%` | `3.53` | `283,230` |
| `8.0 ns` | 125.00 | **`397,448.5`** | `105.86%` | `68 / 95.5%` | `3.14` | `318,634` |
| **`6.0 ns` (DC)** | **166.67** | **`451,296.1`** | — | **`153 / 83.9%`** | **`2.35`** | **`424,845`** |
| **`6.35 ns` (ICC Signoff)** | **157.48** | **`531,781.6`** | **`92.1%` of `760×760`** | **`153 / 83.9%`** | **`2.49`** | **`401,428`** |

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

### Step 3: ICC Physical Implementation, Chip Finish & FRAM (`6.0 ns DC -> 6.35 ns ICC` Golden Signoff)
```bash
export DC_CLK_NS=6.0
export CLOCK_NS=6.35

icc_shell -f scripts/icc_01_init.tcl             > logs/icc_01_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_02_floorplan.tcl        > logs/icc_02_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_03_place_cts_route.tcl  > logs/icc_03_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_04_eco_signoff.tcl      > logs/icc_04_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_05_fram.tcl             > logs/icc_05_${CLOCK_NS}ns.log 2>&1
python3 scripts/parse_summary.py
```

### Step 4: Dual-Corner Post-Route SDF Simulation + `sdfAnnotateInfo` (`MAX` + `MIN`)
```bash
bash scripts/run_vcs_sim.sh postroute_all 6.35
```
