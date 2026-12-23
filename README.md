# StreamMNIST-55: 54+1 MAC High-Throughput Streaming CNN Inference ASIC (SMIC 180 nm)

![Process](https://img.shields.io/badge/Process-SMIC%20180nm%20UHD%201P6M-blue)
![Architecture](https://img.shields.io/badge/Architecture-54%2B1%20MAC%20%7C%200%20SRAM-informational)
![Throughput](https://img.shields.io/badge/Throughput-392.34%20cyc%2Fimg%20(~401k%20FPS)-brightgreen)
![MAC Utilization](https://img.shields.io/badge/MAC%20Util-99.35%25%20Eff.%20%7C%2093.03%25%20Dense-orange)
![Signoff](https://img.shields.io/badge/Signoff-157.48%20MHz%20%7C%20Calibre%20DRC%2FLVS%20%7C%20PT%20ETM%20%7C%204--Macro%20MPW-success)

**StreamMNIST-55**（仓库目录：`rtl_54mac_mode1`，顶层硬核模块：`cnn_top`）是一款面向手写数字识别（MNIST 0–9）的**纯寄存器、零 SRAM、极限带宽流式卷积神经网络（CNN）推理 ASIC**，源自电子科技大学（UESTC）2026《IC综合实验II（IC设计）》流片级芯片设计项目。

本设计在严格的 **SMIC 180 nm `760 × 760 µm` Core** 面积与 **16-bit 输入总线** 约束下，将计算吞吐率推进至物理带宽极限（I/O Roofline）：稳态单图推理仅需 **392.34 cycles/image**（理论输入下限 392 cycles/image）。项目完整走通了**工业界标准 Bottom-Up 流片全流程**——覆盖 **RTL 架构与仿真（ModelSim / VCS）→ 逻辑综合与门控时钟（DC + ICG）→ 形式验证（Formality）→ 布局布线、供电网与 DFM（ICC）→ 双角 SDF 后仿（VCS）→ 晶圆厂物理签核（Virtuoso + Calibre nmDRC / nmLVS / ERC）→ 硬核时序与物理抽象建模（PrimeTime ETM + Library Compiler + Milkyway FRAM）→ 四合一 MPW 全芯片顶层拼版（`ic_chip_top` + IO Pad 环 + 层次化后仿）**，最终在 **157.48 MHz（`6.35 ns`）** 下实现零违例签核，推理吞吐突破 **40.1 万 FPS**。

---

## 目录

- [1. 核心指标与全流程签核总览](#1-核心指标与全流程签核总览)
- [2. 网络拓扑与定点量化规格](#2-网络拓扑与定点量化规格)
- [3. 微架构设计与关键工程优化](#3-微架构设计与关键工程优化)
- [4. 乘法器利用率分析](#4-乘法器利用率分析)
- [5. 顶层接口与 Mode-1 通信协议](#5-顶层接口与-mode-1-通信协议)
- [6. 全流程后端实现、签核与四合一 MPW 拼版](#6-全流程后端实现签核与四合一-mpw-拼版)
- [7. 仓库目录结构](#7-仓库目录结构)
- [8. 仿真验证与 ASIC 全流程复现指南](#8-仿真验证与-asic-全流程复现指南)
- [9. 声明与致谢](#9-声明与致谢)

---

## 1. 核心指标与全流程签核总览

| 维度 | 设计规格 / 实测签核指标 |
| :--- | :--- |
| **工艺与库体系** | SMIC 180 nm UHD RVT (`1P6M`, `SS 1.62 V / 125 °C`, `FF 1.98 V / -40 °C`)；顶层拼版 IO 库 `SP018WP_V1p1` (3.3 V IO / 1.8 V Core) |
| **Hard Macro 尺寸** | Core `760 × 760 µm`（`577,600 µm²`），Macro Die **`779.92 × 779.36 µm`**（含 `10 µm` PG Ring 走廊）；最终物理利用率 **`92.1%`**（`531,781.6 µm²`） |
| **端口与供电接口** | **31 个 on-track `METAL2` 信号脚**（左 24 输入 `clk` 居中，右 7 输出）+ **96 个四边 `METAL5/6` 边界 PG Pin**（Calibre LVS 共 33 端口） |
| **计算阵列** | **55 个 `7u × 8s` 乘法器** = **54-MAC 卷积核心**（Conv1/Conv2 时分复用）+ **1-MAC 独立流式全连接单元** |
| **片上存储架构** | **0 SRAM、0 手动锁存器**；`394 B (3,152 bit)` Hold-Free 分组直写参数堆 + `1,714 bit` 层间流式行/部分和缓存 |
| **网络识别精度** | 8-bit 定点量化 CNN，MNIST 官方独立测试集准确率 **94.64%**（9,464 / 10,000），硬件与参考模型 100% 逐比特一致 |
| **稳态吞吐率** | **392.34 cycles/img**（Zero-Skip ON，100 图实测，I/O 带宽利用率 **99.91%**）<br>**419.00 cycles/img**（Zero-Skip OFF，确定性满算，无数据依赖） |
| **乘法器利用率** | 空间利用率 **100%**；稳态等效算力利用率 **99.35%**（卷积 **99.91%**）；满算物理忙碌率 **93.03%**（卷积 **93.56%**） |
| **最终签核主频与 FPS** | `DC 6.00 ns (166.67 MHz)` → `ICC 6.35 ns` (**`157.48 MHz`**)：单图延迟 **`2.49 µs`**，吞吐率 **`401,387 FPS`**（~40.1 万图/秒） |
| **物理与供电签核** | ICC Setup **`0.00 / 0`**、Hold **`0.00 / 0`**、**0 DRC / 0 Open / 0 Antenna**（纯跳层、0 二极管）、**75.1% 双通孔**、最大静态 IR-Drop **`0.487 mV`（0.06%）** |
| **验证与晶圆厂签核** | Formality `RTL == DC` **5,915/5,915 (100% PASS)**；VCS SS/FF 双角 SDF **100.00% Pathdelay（113,119/113,119）**、`9,548` Nibble 0 误差；Calibre **424 项 DRC 0 实质违例**、**LVS `CORRECT`**、**ERC `NOFLOAT = 0`** |
| **硬核建模与拼版** | **PrimeTime (`pt_shell`) + Library Compiler (`lc_shell`)** 提取双角 ETM（`.lib/.db`）+ **ICC `FRAM`** 物理抽象视图 + **`1620 × 1620 µm` 四合一 MPW 全芯片拼版**（52 信号 IO Pad + 4 × Hard Macro） |

---

## 2. 网络拓扑与定点量化规格

网络包含 2 层卷积、2 层最大池化与 1 层全连接。输入为 `28×28` 8-bit 无符号灰度图，进入 Conv1 前舍去 LSB 并高位补 0（映射至 `0..127`）；全部权重与偏置均为 8-bit 有符号补码，硬件通过精确算术移位与饱和限幅完成量化，无浮点与除法器开销。

| 网络层 | 输入维度 | 算子规格 | 输出维度 | 偏置 / 量化 / 激活 | 理论 MAC 数 | 参数量 |
| :--- | :---: | :---: | :---: | :--- | :---: | :---: |
| **Input** | `28×28×1` (U8) | `pix >> 1`（取高 7 位） | `28×28×1` (U7) | — | — | — |
| **Conv1** | `28×28×1` | `3×3×1`, stride=1, valid, 3 ch | `26×26×3` | `b1 << 3`, S20 `>>> 8` + Sat + ReLU | `18,252` | `27B + 3B` |
| **Pool1** | `26×26×3` | `2×2` MaxPool, stride=2 | `13×13×3` | 无符号 7-bit 最大值 | — | — |
| **Conv2** | `13×13×3` | `3×3×3`, stride=2, valid, 3 ch | `6×6×3` | `b2 << 2`, S21 `>>> 8` + Sat + ReLU | `2,916` | `81B + 3B` |
| **Pool2** | `6×6×3` | `2×2` MaxPool, stride=2 | `3×3×3` (27) | 无符号 7-bit 最大值 | — | — |
| **FC** | `27` | `27 → 10` 全连接 | `10` 类分数 | `b_fc << 1`, S21 → Argmax & `>>> 9` (S12) | `270` | `270B + 10B` |
| **总计** | — | — | 31 × 4-bit 串行 | — | **21,438** | **394 B** |

---

## 3. 微架构设计与关键工程优化

### 3.1 总体数据流与流水线架构

![StreamMNIST-55 总体硬件架构](images/README/1797678252954.png)

> **图 1**：StreamMNIST-55 顶层微架构与 `MAC9` 对称 `3+3+3` 部分和点积树内部结构。输入弹性缓冲与 30 级前瞻跳零行缓存为共享 54-MAC 核心供数，Pool1 行缓存回环复用实现 Conv2 无阻塞插缝，Pool2 特征流式送入独立 1-MAC FC 流水线与 4-bit 串行输出器。

### 3.2 架构探索与四代演进

在进入物理实现前，项目围绕 **I/O 带宽下限（Mode 1: `392 cyc/img` vs. Mode 2: `527 cyc/img`）**、**乘法器并行度**与 **SMIC 180 nm 面积预算** 进行了四代完整迭代：

| 迭代版本 | 数据供给模式 | 计算阵列配置 | 稳态拍数 (cyc/img) | 关键权衡与演进动因 |
| :---: | :---: | :---: | :---: | :--- |
| **v1** | Mode 2（每帧重传 FC 权重） | `18 MAC`（按卷积核分组） | `898.87` | 面积极小（DC `~263k µm²`），但算力受限、吞吐不足 |
| **v2** | Mode 2 | `27 MAC`（3 输出通道并行） | — | 单拍并行 3 输出通道，输入像素复用率提升 |
| **v3** | Mode 2 | `54 MAC`（双引擎 A/B） | `~527.2` | 触及 Mode-2 I/O 下限（最高冲至 `196 MHz`），但每帧 135 拍 FC 权重传输形成硬瓶颈 |
| **v4（终版）** | **Mode 1（启动一次加载 394 B）** | **`54 + 1 MAC`（StreamMNIST-55）** | **`392.34`** | 突破 Mode-2 I/O 墙；54-MAC 与 392 拍卷积算力精确对齐，1-MAC 完全隐藏 FC，综合吞吐反超 v3 |

### 3.3 核心硬件创新与 PPA 协同优化

1. **精确对齐 I/O Roofline 的 54-MAC 时分复用与“双跳 + 早触发”调度（`ctrl_fsm_m1`）**
   * **数学精确对齐**：16-bit 总线每拍送入 2 个像素，单图传输下限为 $784 / 2 = 392$ 拍；双引擎（Engine A 偶/左列 + Engine B 奇/右列）× 3 输出通道 × 9-MAC 构成 54-MAC 阵列，Conv1 理论需 $18,252 / 54 = 338$ 拍、Conv2 理论需 $2,916 / 54 = 54$ 拍，**$338 + 54 = 392$ 拍，恰好为吃满 392 拍带宽极限的理论最小精确乘法器数**。
   * **Lookahead Zero-Skip（前瞻全零跳窗）**：30 级输入行缓存 `input_linebuf_sr`（`30 × 15 bit`，每级含 `2×7b` 像素 + `1b pair_nz` 非零标志，较整图缓存节省 **91%+** 寄存器）通过 6 输入 NOR 提前 1 拍判定下一个 `3×4` 窗口是否全零；命中时直接旁路 54-MAC（由 `bias_only_c1` 直通输出）并释放当拍供 Conv2 插缝。
   * **Line-Skip（换行空拍）+ 帧间空隙 + 里程碑早触发**：每行首拍（`in_col = 0`）因滑窗跨行天然空出 1 拍（26 拍/帧），帧间填充前两行缓存空出 28 拍；同时当 `p1_row_buf` 写满列 `4 / 8 / 12` 时立即拉高 `p1_milestone`，无需等待整行池化完成即唤醒 Conv2 抢占空拍。100 图实测每帧 54 拍 Conv2 中有 **46.25 拍**直接与 Conv1 跳零并发，输入反压从 27 拍骤降至 **0.34 拍/帧**。

2. **极简流式特征缓存与 Conv2 拆核行同构复用（`post_pool_buf_m1`）**
   * **Pool1 双级缓存（仅 `546 bit`）**：双引擎单拍产出同一行相邻两列 Conv1 结果，天然对齐 `2×2` 横向池化，无需缓存 `26×26×3` 原始特征图；奇数行与 `p1_half_buf`（`273 bit`）当拍完成纵向取大并写入单行缓存 `p1_row_buf`（`273 bit`，较存整张 `13×13×3` 特征图省 **92.3%** 寄存器）。
   * **Conv2 按核行拆分（`kr = 0 / 1 / 2`）**：每来 1 行 `p1_row_buf` 即刻按 `1×3×3(C_in) = 9` 项同构映射到 54-MAC（双引擎按 stride=2 共享中间列 `2/6/10`），部分和在 `360 bit` 纯移位寄存器 `c2_psum`（`3 槽 × 6 × 20b`）中跨 3 行累加；对 5 个偶数共享行按先 `kr=2` 后 `kr=0` 两阶段连续复用，兼顾极小面积与 **100% 空间利用率**。

3. **面向 SMIC 180 nm 157+ MHz 的对称 `3+3+3` 点积拆分与四级均衡流水**
   * **`Stage-0M`（`mac_core_54_m1`）**：将跨模块激活 MUX 与共享权重先捕获进 `342 bit` 无复位 `plain DQ` 寄存器，彻底隔离长连线与乘法器关键路径。
   * **`Stage-0C`（`mac9_s0_54`）**：将每个 9-MAC 点积对称拆分为 3 组 3 项部分和（`s3_0, s3_1, s3_2`，精确 17-bit 有符号），压平 Wallace/CSA 压缩树深度。
   * **`Stage-1A` / `Stage-1B`（`post_pool_buf_m1`）**：`Stage-1A` 将 3 路部分和与 Bias / `c2_psum` 合入单一 4 输入 20-bit CSA+CPA 加法器完成量化与 ReLU；`Stage-1B` 切出 42-bit 流水级独立运行 7-bit MaxPool 与写回。
   * **手工复制低扇出控制寄存器**：显式复制 `s0_w_oh_co0/1/2`、`s0_is_c2_a/b`、`s0_c2_k_a/b`、`s1_use_psum_a/b`、`s1_use_b2_a/b` 并在 DC 中 `set_register_merging false`，将扇出严格控在 $\le 64$，避免后端 `place_opt` 触发高扇出 Buffer 风暴。

4. **独立 1-MAC 流式 FC、Hold-Free 直写参数堆与面向后端的 RTL 风格**
   * **1-MAC 流式全连接（`fc_pipe_1mac`）**：通过 3 槽（`63 bit`）极简 FIFO 承接 Pool2 特征流，单乘法器 5 级流水 + `200 bit` 零 MUX 轮转累加器 `fc_acc_sr[0:9]`，270 拍计算完全隐藏在 392 拍图像流与帧间空隙中。
   * **Hold-Free 32-bit 分组直写参数堆（`param_regfile_m1`）**：将 `394 B` 参数组织为 100 个 `32b / 16b` 并行直写 ICG Bank，替代 `3,152 bit` 移位链——一次性消除 **3,152 条短路径 Hold 违例**，且推理全程权重 FF 保持 **0% 翻转**；FC 权重读出在片内切分为两级（`10×27:1` → `80b plain DQ` → `10:1`）。
   * **1-Stage Skid Buffer + 无异步复位数据寄存器**：前端防滑缓冲安全承接反压并彻底隔离外部 `input_delay` 与 `in_valid`，确保全片 **153 个 Foundry ICG** 使能端 100% 由纯内部 FF 驱动；全芯片仅对 `~98` 个控制/有效标志 FF 加异步复位（`DR*UHD`），约 `4,900+` 数据 FF 无复位并经 DC Pass-2 重映射为最紧凑的 `DQUHDV0P7`。

---

## 4. 乘法器利用率分析

本设计在 Conv1、Conv2 与 FC 全层均实现 **100% 空间利用率**。基于 ModelSim 对 100 张公开 MNIST 测试图的周期精确统计，区分以下两种工程口径：

* **等效算力利用率（算法口径）**：$\text{Util}_{\text{algo}} = \dfrac{\text{理论总 MAC 数}}{\text{乘法器数} \times \text{统计周期数}}$
* **物理忙碌率（硬件有效激活口径）**：扣除 Zero-Skip 旁路的 Conv1 窗口，仅统计乘法器实际执行有效乘法的周期占比。

| 工作模式 / 统计窗口 | 总周期数（每帧均值） | 54-MAC 有效拍/帧 | 等效算力利用率<br>*(54卷积 / 1-FC / 55综合)* | 物理忙碌率<br>*(54卷积 / 1-FC / 55综合)* |
| :--- | :---: | :---: | :---: | :---: |
| **100 图 Zero-Skip ON（稳态流式）** | 39,234 (**392.34**) | 191.68 | **99.91% / 68.82% / 99.35%** | **48.86% / 68.82% / 49.22%** |
| 100 图 Zero-Skip ON（含末帧排空） | 39,362 (393.62) | 191.68 | 99.59% / 68.59% / 99.02% | 48.70% / 68.59% / 49.06% |
| 100 图 Zero-Skip ON（含 197 拍权重 + 排空） | 39,559 (395.59) | 191.68 | 99.09% / 68.25% / 98.53% | 48.45% / 68.25% / 48.81% |
| **100 图 Zero-Skip OFF（稳态满算）** | 41,900 (**419.00**) | 392.00 | **93.56% / 64.44% / 93.03%** | **93.56% / 64.44% / 93.03%** |
| 单图独立推理（图 0，Skip ON 含排空） | 520 (520.00) | 197.00 | 75.38% / 51.92% / 74.96% | 37.88% / 51.92% / 38.14% |

> **解读**：关闭跳零（或全非零最稠密输入）时，硬件调度本身即可实现 **93.56% 卷积物理利用率（全芯片 93.03%）**；开启 Zero-Skip 后，Conv1 平均跳过 **59.27%**（200.32/338）的冗余全零窗口，在显著降低动态翻转功耗的同时，将稳态等效算力利用率推至 **99.35%**（卷积阵列 **99.91%**）。

---

## 5. 顶层接口与 Mode-1 通信协议

硬核顶层模块为 [cnn_top.v](rtl_54mac_mode1/cnn_top.v)，共 **9 组端口 / 31 个信号引脚**（24 Input + 7 Output），物理版图四周另设 96 个 `VDD/VSS` 边界 PG Pin（Calibre LVS 总计 33 端口）：

| 端口名 | 方向 | 位宽 | 物理边缘 | 功能说明 |
| :--- | :---: | :---: | :---: | :--- |
| `clk` | Input | 1 | Left (居中) | 系统主时钟 |
| `rst_n` | Input | 1 | Left | 低有效异步复位（复位后进入权重加载状态） |
| `in_valid` | Input | 1 | Left | 输入数据有效握手（与 `out_ctrl[0]` 组成 Valid/Ready） |
| `in_type` | Input | 2 | Left | 数据类型：`2'b01` = Conv 参数，`2'b10` = FC 参数，`2'b00` = 图像像素 |
| `in_ctrl` | Input | 3 | Left | `in_ctrl[1]` = `disable_zero_skip`（`0` 开启，`1` 关闭）；`[2],[0]` 保留 |
| `in_data` | Input | 16 | Left | 每拍 2 字节小端打包输入：`{byte_hi[15:8], byte_lo[7:0]}` |
| `out_data` | Output | 4 | Right | 4-bit 串行输出（第 0 拍数字编号，第 1–30 拍 10 类 S12 分数） |
| `out_valid` | Output | 1 | Right | 输出有效标志（每帧连续有效 31 拍，拍间无空拍） |
| `out_ctrl` | Output | 2 | Right | `out_ctrl[0]` = `in_ready`（外部反压就绪）；`out_ctrl[1]` = `img_mode_ready`（参数就绪） |

### Mode-1 运行协议

1. **一次性参数加载（197 拍，全程零反压 `in_ready = 1`）**：先发 **57 words**（`in_type = 2'b01`，114 B：`w_conv1 → b_conv1 → w_conv2 → b_conv2`），再发 **140 words**（`in_type = 2'b10`，280 B：`w_fc → b_fc`）；第 197 拍握手后 `img_mode_ready` 立即拉高。
2. **连续流式图像推理（392 words/img，`in_type = 2'b00`）**：帧间无需重传权重，可背靠背连续送入多帧；若局部稠密区触发 Conv2 反压，芯片通过 `in_ready = 0` 自动握手暂停。
3. **无空拍结果输出（31 拍/帧）**：第 0 拍输出 `best_digit`（4-bit 无符号 `0..9`，平局取小编号）；随后按类别 `0..9` 依次输出 S21 算术右移 9 位后的 12-bit 有符号分数，每类按 `[11:8] → [7:4] → [3:0]` 发送 3 拍。

---

## 6. 全流程后端实现、签核与四合一 MPW 拼版

本项目采用工业界标准 **Bottom-Up（自底向上）层次化 ASIC 设计方法学**：先将 `cnn_top` 收敛并签核为高密度 **Hard Macro**，再提取 PrimeTime 时序模型（ETM）与 Milkyway `FRAM` 物理抽象视图，最终集成至带 IO Pad 环的四合一全芯片顶层 `ic_chip_top`。

```mermaid
flowchart LR
    RTL["RTL + TB<br/>(Verilog-2001)"] --> DC["DC Synthesis<br/>6.00 ns + 153 ICG<br/>lvs_nocase + SVF"]
    DC --> FM["Formality<br/>RTL vs Gate<br/>5,915/5,915 PASS"]
    DC --> ICC["ICC P&R + Finish<br/>6.35 ns (157.48 MHz)<br/>0 DRC/Setup/Hold/Ant"]
    ICC --> SIM["VCS Dual-Corner SDF<br/>MAX+MIN 100% Path<br/>9,548 Nibbles 0 Err"]
    ICC --> PHY["Virtuoso + Calibre<br/>424 DRC Clean<br/>LVS CORRECT / ERC 0"]
    ICC --> PT["PrimeTime + LC<br/>ETM macro_max/min<br/>.lib & .db"]
    ICC --> FRAM["ICC Stage 5<br/>Block Abstraction<br/>Milkyway FRAM"]
    PT --> TOP["4-Macro MPW Top<br/>ic_chip_top (1620x1620)<br/>52 IO Pads + 5-SDF Sim"]
    FRAM --> TOP
```

### 6.1 逻辑综合（DC）频点探索与过约束策略

在 SMIC 180 nm UHD SS 工艺角（`1.62 V / 125 °C`，Pre-CTS `setup/hold = 0.60/0.36 ns`，`IO delay = 0.20×T`，`max_transition = 2.0 ns`，`max_fanout = 64`）下执行三遍面积压缩（Pass-1 `-gate_clock` + 展平 `mac9` 优化 CSA 共享 → Pass-2 保护真复位 FF 并禁用 `DR*/DS*` 重映射 `DQUHDV0P7` → Pass-3 `optimize_netlist -area`），并在导出前强制施加 `lvs_nocase` 大小写无关命名规则，从源头杜绝后端 Calibre LVS 线名冲突：

| 流程阶段 / 目标周期 | 频率 (MHz) | Cell Area (µm²) | ICG / 门控率 | 单帧延迟 (µs/img) | 稳态吞吐率 (FPS) |
| :--- | :---: | :---: | :---: | :---: | :---: |
| DC `12.00 ns` | 83.33 | `375,400` | `68 / 95.5%` | `4.71` | `212,401` |
| DC `10.00 ns` | 100.00 | `379,900` | `68 / 95.5%` | `3.92` | `254,881` |
| DC `8.00 ns` | 125.00 | `395,200` | `68 / 95.5%` | `3.14` | `318,601` |
| DC `7.00 ns` | 142.86 | `419,000` | — | `2.75` | `364,116` |
| **DC `6.00 ns`（最终投料网表）** | **166.67** | **`451,296.1`** | **`153 / 83.9%`** | **`2.35`** | **`424,802`** |
| **ICC `6.35 ns`（最终流片签核）** | **157.48** | **`531,781.6`** (`92.1%` Core) | **`153 / 83.9%`** | **`2.49`** | **`401,387`** |

> **工程技巧**：最终流片点采用 **DC 适度过约束（`DC_CLK_NS=6.0`）喂入 ICC（`CLOCK_NS=6.35`）** 的协同策略，使 DC 在关键卷积乘加链上优先生成高速 CLA/CSA 拓扑，同时在 ICC 中留足布线与 Post-CTS 收敛余量，避免 `place_opt` 过度膨胀。

### 6.2 物理实现、供电网（IR-Drop）优化与 DFM Chip Finishing（ICC）

* **Floorplan、Well-Tap 与 On-Track Pin 规划（`icc_02_floorplan.tcl`）**：
  * Core `760 × 760 µm` + `10 µm` 四周 PG 环走廊 → 最终 Macro Die **`779.92 × 779.36 µm`**。
  * Well-Tap 采用 Calibre 验证通过的 `FILLTIEUHD`（`50 µm` `stagger_every_other_row`），既满足 0 Latch-Up DRC，又消除了 `30 µm normal` 带来的行碎片化问题。
  * 全部 **31 个信号端口** 严格对齐 `METAL2` 走线网格（`y = 0.760 + k × 0.560 µm`），彻底消除边缘 `M2_2` 间距 DRC 违例。
* **PG 电源网格与静态 IR-Drop 迭代优化（PNA）**：
  * 早期稀疏供电方案（8 个虚拟 Pad）最大压降为 `1.775 mV` 且上下边缘存在热点；重构为 **`12 × 12` 对称 `METAL5/METAL6` 核心电源条并延伸至芯片四边（生成 96 个边界 PG Pin）** 后，在 `1.62 V` 恶劣电压下最大静态 IR-Drop 压降至 **`0.487 mV`（仅占供电电压 0.06%）**，呈规整中心对称分布。
* **高密度布局、ICG-Aware CTS 与零二极管抗天线绕线（`icc_03_place_cts_route.tcl`）**：
  * 最终 Cell Density 分布均匀（Core 物理利用率 **`92.1%`**，无任何 `> 1.0` 拥塞红区）。
  * CTS 针对 153 个 Foundry ICG 开启 `gate_sizing` / `gate_relocation`（目标 Skew `0.20 ns`），在信号绕线前先执行专用 `clock_opt -only_hold_time` 并仅解锁紧凑 `DEL1*/DEL2*`（禁用大面积 `DEL4*`）清零千余条跨时钟门控域 Hold 违例；随后在 Zroute 中加载 SMIC 6M 天线规则并采用**纯跳层修复（`-insert_diodes_during_routing false`）**达成 **0 天线违例、0 二极管**。
* **Post-Route Focal ECO 与 DFM 收尾（`icc_04_eco_signoff.tcl`）**：
  * 通过过约束 `route_opt -size_only` + `focal_opt` + `route_zrt_eco` 达成 **Setup `WNS=0.00 / 0`、Hold `WNS=0.00 / 0`、Max Cap `0`、DRC `0`、Open `0`、PG Errors `0`**。
  * 插入纯 `F_FILLUHD32..1` 填充单元，执行 DFM 线距/线宽优化（`spread_zrt_wires` / `widen_zrt_wires`）与冗余通孔插入（**Double-Via 覆盖率达 `75.1%`**），规范导出三类专用网表（后仿/PT 用 `cnn_top_postroute.v`、Calibre 用 `cnn_top_lvs.v`、备份 `cnn_top_postroute_pg.v`）、双份 SDF、SPEF、DEF 及流片级 `cnn_top.gds`。

### 6.3 形式验证、双角 SDF 后仿与晶圆厂物理签核

| 签核项目 | 使用工具 | 最终验证结果 |
| :--- | :--- | :--- |
| **形式等价性验证** | Synopsys Formality (`fm_shell`) | 加载 DC `cnn_top.svf` 与 `verification_clock_gate_hold_mode low`，`RTL vs. DC Gate` **5,915 / 5,915 (100% PASS)**（含 153 个 ICG） |
| **Post-Route 双角 SDF 后仿** | Synopsys VCS (`-negdelay +neg_tchk`) | SS-MAX（Setup）与 FF-MIN（Hold）双角均 **`0 errors / 0 warnings`**；Pathdelays **`100.00%`（`113,119 / 113,119`）**，Tchecks **`98.35%`（`36,516 / 37,128`）**（差值精确为 `153 ICG × 4` 条绑死扫描端 `TE=0` 弧）；全回归 **`9,548 / 9,548` Nibble 0 误差** |
| **版图审查与流片导入** | Cadence Virtuoso | `cnn_top.gds` 完整导入 Virtuoso Layout 视图，顶层单元名、引脚标签与层次化通孔核验无误 |
| **Foundry 物理 DRC** | Mentor Calibre `nmDRC` | 通过 SMIC 180 nm 官方全部 **424 项**检查：核心区逻辑、金属走线与 31 个边缘引脚 **0 项实质物理违例**（仅 6–7 项硬核级无封环/全片金属密度豁免项） |
| **Foundry 物理 LVS / ERC** | Mentor Calibre `nmLVS` / `ERC` | LVS **`CORRECT`（绿脸通过）**：**33 端口**（31 信号 + `VDD/VSS`）、**`74,595` 条网络**、**`133,537` 个提取器件**与网表 100% 匹配；ERC **`LABELED NOFLOAT = 0`** |

### 6.4 Hard Macro 建模（PrimeTime ETM / FRAM）与四合一 MPW 全芯片拼版

为对接多团队流片组版需求，项目完成了从单模块 Hard Macro 到全芯片顶层集成的完整工业级交付闭环：

1. **PrimeTime (`pt_shell`) + Library Compiler (`lc_shell`) 双角时序模型提取（ETM）**：
   * 读入 Post-Route 门级网表（`cnn_top_postroute.v`）、ICC 原生 SDF（`cnn_top_postroute_raw.sdf`，`read_sdf` 报 **`0 error(s)`**，全量反标 `122,549` 单元弧 + `56,313` 线延迟弧 + `24,446` 时序检查 + `12,070` 约束）及 Post-CTS 传播时钟约束（开启 CRPR、`0.30 / 0.30 ns` uncertainty）。
   * 分别在 **SS 慢角（`1.62 V / 125 °C`）** 与 **FF 快角（`1.98 V / -40 °C`）** 下通过 `extract_model` 生成标准 Liberty 时序模型（`macro_max.lib` / `macro_min.lib`），再经 `lc_shell` 编译为 **`macro_max.db` / `macro_min.db`** 供顶层 DC/ICC 黑盒链接（快角 Hold 直接满足 `MET +0.02 ns`）。
2. **Milkyway Block Abstraction & FRAM 物理抽象视图（`icc_05_fram.tcl`）**：
   * 在签核后的 `cnn_top` Milkyway 单元上执行 `create_block_abstraction` 与 `create_macro_fram`，导出包含 `779.92 × 779.36 µm` 外框、31 个 M2 信号端口、96 个四边 M5/M6 电源端口与内部金属阻挡信息的 `FRAM` 视图，作为顶层物理拼版的标准硬核积木块。
3. **四合一 MPW 全芯片顶层拼版与层次化后仿（`ic_chip_top` / `ai_chip_4merge`）**：
   * **芯片顶层集成架构**：核心区 `1620 × 1620 µm`，按 **2×2 网格**放置 4 个 `780 × 780 µm` Hard Macro（宏块间留 `55 µm` 走线走廊）；外围环绕 **52 个 SMIC `SP018WP_V1p1` 信号 IO Pad**（24 个输入 Pad 供 4 个硬核并联共享，28 个输出 Pad 按每组 7 脚独立引出）及 1.8 V Core / 3.3 V IO 电源地 Pad 环。
   * **黑盒顶层 DC & ICC 实现**：顶层 DC 读入 `macro_max.db / macro_min.db` 并对 4 个硬核实例施加 `set_dont_touch` 仅综合 IO Pad 互联；顶层 ICC 引用 `cnn_top.mw` 的 `FRAM` 视图，完成 IO Pad 排布、Pad Filler、顶层 PG 环互联与 Macro-to-Pad 全芯片布线收尾。
   * **顶层 + 硬核 5-SDF 层次化后仿体系**：编写/适配顶层 SDF 过滤脚本（自动剥离顶层 SDF 中重复的 `(CELLTYPE "cnn_top")` 宏边界弧以避免延迟双计，并对齐 `COND` 语法），在 VCS 中对顶层 `ic_chip_top` 与内部 4 个展开硬核 `u_m1..u_m4` 并行反标 5 份 SDF，实现四通道同步逐拍校验。

---

## 7. 仓库目录结构

```text
ASIC-for-CNN/
├── README.md                              # 项目技术文档（本文档）
├── images/README/                         # README 配图（顶层硬件架构图等）
└── rtl_54mac_mode1/                       # StreamMNIST-55 主工程目录（纯 Verilog-2001 RTL）
    ├── cnn_top.v                          # 硬核顶层：1-Stage 弹性 Skid Buffer + 全模块互联
    ├── ctrl_fsm_m1.v                      # Mode-1 全局状态机、32b 参数写入调度与 Stage-0 时分调度器
    ├── param_regfile_m1.v                 # 394B Hold-Free 32b/16b ICG 直写参数堆 + 2 级 FC 权重读取
    ├── input_linebuf_sr.v                 # 30×14b 纯移位输入行缓存 + 30b 前瞻全零检测链
    ├── mac_core_54_m1.v                   # 54-MAC 卷积核心（Stage-0M 预寄存 + Stage-0C 双引擎 6×9-MAC）
    ├── mac9_s0_54.v                       # 9-MAC 对称 3+3+3 拆分部分和点积单元（7u × 8s）
    ├── post_pool_buf_m1.v                 # Stage-1A 4 输入 20b 加法/量化/ReLU + Stage-1B Pool1/Pool2 与行缓存
    ├── fc_pipe_1mac.v                     # 3 槽 FIFO + 5 级单乘法器流式 FC 流水线 + 200b 移位累加器 + Argmax
    ├── out_nibble_tx.v                    # 31 拍连续无空拍 4-bit Nibble 发送器
    ├── tb_cnn_top.sv                      # 完整自检 RTL Testbench（公测集、气泡、极限压力、复位恢复）
    ├── run_modelsim_verify.py             # ModelSim 自动化编译与回归脚本
    ├── sim_vectors/                       # 100 帧公开测试集与 7 组定向压力测试 HEX 向量
    │   ├── pub_{conv_w,fc_w,imgs,exp_nib}.hex
    │   └── str_{conv_w,fc_w,imgs,exp_nib}.hex
    └── scripts/                           # Synopsys 全流程自动化脚本（DC / FM / VCS / ICC / FRAM）
        ├── common_env.tcl                 # 公共工艺库路径、多核/约束变量与 PDK 单元自动发现
        ├── dc_synth.tcl                   # DC 三遍面积压缩 + ICG + DQUHDV0P7 重映射 + lvs_nocase 命名
        ├── dc_check_ff.tcl                # FF 工艺角 Hold 预检脚本
        ├── fm_check.tcl                   # Formality ICG 等价性验证（含 SVF 引导）
        ├── icc_01_init.tcl                # ICC Milkyway 初始化与 TLU+ 加载
        ├── icc_02_floorplan.tcl           # 760×760 Core、50µm 错位 Well-Tap、96 边界 PG Pin、31 On-Track M2 Pin & IR-Drop
        ├── icc_03_place_cts_route.tcl     # 拥塞感知布局、ICG 感知 CTS、绕线前 Hold 修复与纯跳层抗天线 Zroute
        ├── icc_04_eco_signoff.tcl         # Focal ECO、纯 F_FILLUHD、DFM、冗余通孔、PNA IR-Drop、LVS 网表与 GDSII 导出
        ├── icc_05_fram.tcl                # Block Abstraction & Milkyway FRAM 硬核抽象视图导出（供顶层拼版）
        ├── run_vcs_sim.sh                 # VCS 统一仿真入口（rtl / gate / saif / postroute / postroute_min / postroute_all）
        ├── tb_cnn_top_gate.sv             # 兼容 RTL / 门级 / 双角 SDF 后仿与 SAIF 采集的统一 Testbench
        ├── parse_summary.py               # 自动汇总 DC/ICC 报告生成 Markdown PPA 表格
        └── README_FLOW.md                 # 服务器全流程操作速查手册
```

---

## 8. 仿真验证与 ASIC 全流程复现指南

### 8.1 RTL 功能回归测试

Testbench（`tb_cnn_top.sv`）内置逐拍自检与白盒 FIFO 溢出监控，覆盖 5 类回归场景（共验证 **9,548 个输出 Nibble，0 误差**）：
1. 100 张公开 MNIST 图像背靠背流式推理（Zero-Skip ON，~392.34 cyc/img）；
2. 100 张公开 MNIST 图像背靠背流式推理（Zero-Skip OFF，419.00 cyc/img）；
3. 100 张公开 MNIST 图像叠加 `0..2` 随机输入气泡（Valid/Ready 反压与 Skid Buffer 验证）；
4. 7 组定向极限压力用例（全 0、全 255、棋盘格、平局 tie-break、对抗性上密下空 FIFO 压力等）；
5. 帧中异步复位 `rst_n` 恢复与重跑验证。

**ModelSim 本地仿真（使用仓库内置 `sim_vectors/`）：**

```bash
cd rtl_54mac_mode1
vlib work
vlog -work work -vlog01compat -lint \
  mac9_s0_54.v mac_core_54_m1.v param_regfile_m1.v input_linebuf_sr.v \
  post_pool_buf_m1.v fc_pipe_1mac.v out_nibble_tx.v ctrl_fsm_m1.v cnn_top.v
vlog -work work -sv tb_cnn_top.sv
vsim -c -work work tb_cnn_top +VEC_DIR=sim_vectors -do "run -all; quit -f"
```

**Synopsys VCS RTL 仿真：**

```bash
cd rtl_54mac_mode1
bash scripts/run_vcs_sim.sh rtl 10.0
```

### 8.2 Hard Macro RTL-to-GDSII 与 FRAM 全流程（Golden Signoff: `6.00 ns DC → 6.35 ns ICC`）

所有流程参数均支持环境变量灵活覆盖（详见 [common_env.tcl](rtl_54mac_mode1/scripts/common_env.tcl)）：

```bash
cd rtl_54mac_mode1
mkdir -p logs

# 1. DC 逻辑综合（6.0 ns 过约束投料网表，默认开启 Foundry ICG + lvs_nocase）
CLOCK_NS=6.0 dc_shell -f scripts/dc_synth.tcl    < /dev/null > logs/dc_6.0ns.log 2>&1
CLOCK_NS=6.0 dc_shell -f scripts/dc_check_ff.tcl < /dev/null > logs/dc_ff_6.0ns.log 2>&1

# 2. Formality RTL-vs-Gate 形式等价性验证（ICG + SVF）
CLOCK_NS=6.0 fm_shell -f scripts/fm_check.tcl    < /dev/null > logs/fm_gate_6.0ns.log 2>&1

# 3. VCS 门级验证与 SAIF 真实活动率采集
bash scripts/run_vcs_sim.sh gate 6.0
bash scripts/run_vcs_sim.sh saif 6.0

# 4. ICC 物理实现、Chip Finishing、GDSII 导出与 FRAM 硬核抽象（6.35 ns / 157.48 MHz 签核）
export DC_CLK_NS=6.0
export CLOCK_NS=6.35
export SAIF_FILE=$PWD/sim_work/saif_6.0ns/cnn_m1_saif_6.0ns.saif

icc_shell -f scripts/icc_01_init.tcl            < /dev/null > logs/icc_01_6.35ns.log 2>&1
icc_shell -f scripts/icc_02_floorplan.tcl       < /dev/null > logs/icc_02_6.35ns.log 2>&1
icc_shell -f scripts/icc_03_place_cts_route.tcl < /dev/null > logs/icc_03_6.35ns.log 2>&1
icc_shell -f scripts/icc_04_eco_signoff.tcl     < /dev/null > logs/icc_04_6.35ns.log 2>&1
icc_shell -f scripts/icc_05_fram.tcl            < /dev/null > logs/icc_05_fram.log   2>&1

# 5. VCS Post-Route 双角 SDF 时序后仿（SS MAX + FF MIN，自动打印 sdfAnnotateInfo）
bash scripts/run_vcs_sim.sh postroute_all 6.35

# 6. 自动解析报告生成 PPA 汇总表
python3 scripts/parse_summary.py
```

### 8.3 Hard Macro 签核交付与顶层拼版对接流程（PrimeTime / Calibre / 4-Macro Top）

完成上述 1–5 步后，即可在服务器签核与组版环境中继续执行全芯片交付闭环：

1. **PrimeTime + Library Compiler 时序库生成**：读入 `cnn_top_postroute.v`、`cnn_top_postroute_raw.sdf` 与 `cnn_top.sdc`（快角同步替换操作条件为 `ff_v1p98_-40c`），在 `pt_shell` 中开启 CRPR 与 Post-CTS 传播时钟约束，执行 `extract_model` 输出 `macro_max.lib` / `macro_min.lib`，再由 `lc_shell` 编译生成 `macro_max.db` / `macro_min.db`。
2. **Virtuoso & Calibre 晶圆厂签核**：将 `cnn_top.gds` 导入 Virtuoso 检查顶层物理视图，使用 Foundry 规则集运行 Calibre `nmDRC`（424 项检查），并将 `cnn_top_lvs.v` 经 `v2lvs` 转换为 SPICE 网表后运行 Calibre `nmLVS` 与 `ERC`。
3. **四合一 MPW 全芯片拼版（`ic_chip_top`）**：在顶层工程中通过 `link_library` 加载 `macro_max.db / macro_min.db`，在顶层 ICC `-mw_reference_library` 中引用含 `FRAM` 视图的 `cnn_top.mw`，完成 4 宏块 2×2 布局、52 信号 IO Pad 环与电源网互联，并采用顶层 SDF 去重过滤 + 5 份 SDF 并行反标进行全芯片门级后仿验证。

---

## 9. 声明与致谢

* **PDK 与 EDA 声明**：本公开仓库仅包含自主编写的 Verilog RTL、验证平台、测试向量与 Hard Macro 自动化流程脚本；商业工艺库（SMIC 180 nm STD Cell / IO Pad / TLU+ / Techfile / Calibre Rule Deck）及课程组版顶层模板受厂商 NDA 与平台规范限制，未包含在仓库中。在其他工艺或服务器环境运行时，请通过 `PDK_ROOT` 环境变量或在 `scripts/common_env.tcl` 中配置对应库路径。
* **课程与团队致谢**：本项目为电子科技大学（UESTC）集成电路科学与工程学院（示范性微电子学院）2026 秋季学期《IC综合实验II（IC设计）》流片级课程设计成果（Digital Team 04），感谢授课教师与助教团队提供的架构规格、验证基准、MPW 组版平台与全流程指导。
