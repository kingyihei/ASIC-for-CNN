# SMIC180 UHD 后端全流程一键执行手册（`linuxapp6`）

> 所有命令均在 `~/work/rtl_54mac/` 目录下执行，执行前请确保已运行：
> ```bash
> source /public/bashsoft/digital.sh
> mkdir -p logs
> ```

---

## 一、推荐执行顺序（先跑 `8.0 ns / 125 MHz` 绿灯全闭环，再切 `7.0 ns / 142.86 MHz` 探极限）

### 第 1 步：DC 洁净综合 + FF 角 Hold 复核（约 1 分钟）
> 相比旧版脚本，新版 `dc_synth.tcl` 会自动清理跨层次空壳死线头（消除 63 条 `LINT-5`），并自动导出 `ddc / sdf / power`。
```bash
CLOCK_NS=8.0 dc_shell -f scripts/dc_synth.tcl    > logs/dc_8.0ns.log 2>&1
CLOCK_NS=8.0 dc_shell -f scripts/dc_check_ff.tcl > logs/dc_ff_8.0ns.log 2>&1
```

### 第 2 步：DC 门级网表 VCS 验证 + 生成真实 MNIST 活动率 SAIF（约 30 秒）
> 实锤门级网表 100% 零错误，同时导出真实 20 帧 MNIST 推理翻转率 `.saif`，供功耗报告使用。
```bash
bash scripts/run_vcs_sim.sh gate 8.0
bash scripts/run_vcs_sim.sh saif 8.0
```

### 第 3 步：ICC 全流程（Init → Floorplan/Tap/PG/Pins → Place/CTS/Route/Post-Route STA）
> 分 3 阶段保存 Milkyway 检查点（`01_init`、`02_floorplan`、`03_placed`、`04_cts`、`05_routed`），任意阶段可直接重跑。
```bash
CLOCK_NS=8.0 icc_shell -f scripts/icc_01_init.tcl            > logs/icc_01_8.0ns.log 2>&1
CLOCK_NS=8.0 icc_shell -f scripts/icc_02_floorplan.tcl       > logs/icc_02_8.0ns.log 2>&1
SAIF_FILE=sim_work/saif_8.0ns/cnn_saif_8.0ns.saif \
CLOCK_NS=8.0 icc_shell -f scripts/icc_03_place_cts_route.tcl > logs/icc_03_8.0ns.log 2>&1
```

### 第 4 步：布线后带 SDF 反标的后仿真（Post-Route Timing Sim）
```bash
MAX_FRAMES=20 FAST_ONLY=1 bash scripts/run_vcs_sim.sh postroute 8.0
# 确认无违例后可跑满 100 帧 + 压力测试：
# bash scripts/run_vcs_sim.sh postroute 8.0
```

### 第 5 步：一键汇总 PPA 记分板（贴文本回传即可）
```bash
python3 scripts/parse_summary.py
```

---

## 二、一键切换频率探极限（例如 `7.0 ns` / `7.5 ns` / `10.0 ns`）
只需改 `CLOCK_NS`，其余完全不变：
```bash
CLOCK_NS=7.0 dc_shell  -f scripts/dc_synth.tcl               > logs/dc_7.0ns.log 2>&1
CLOCK_NS=7.0 icc_shell -f scripts/icc_01_init.tcl            > logs/icc_01_7.0ns.log 2>&1
CLOCK_NS=7.0 icc_shell -f scripts/icc_02_floorplan.tcl       > logs/icc_02_7.0ns.log 2>&1
CLOCK_NS=7.0 icc_shell -f scripts/icc_03_place_cts_route.tcl > logs/icc_03_7.0ns.log 2>&1
python3 scripts/parse_summary.py
```

---

## 三、常用可调环境变量
| 变量 | 默认值 | 说明 |
| :--- | :---: | :--- |
| `CLOCK_NS` | `8.0` | 目标时钟周期（ns），自动对齐 `reports/dc_54mac_*` 与 `reports/icc_54mac_*` |
| `CORE_UTIL` | `0.62` | Floorplan 初始利用率（6-track UHD 建议 `0.58~0.65`） |
| `CORE_MARGIN` | `15.0` | Core 到 Die 边缘宽度（µm），容纳 M5/M6 电源环 |
| `TAP_DIST` | `40.0` | Tapless UHD 库 Well-Tap 交错最大间距（µm） |
| `SAIF_FILE` | 空 | 传入 VCS 生成的 `.saif` 文件，用于真实动态功耗报告 |
