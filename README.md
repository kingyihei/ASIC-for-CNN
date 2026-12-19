# StreamMNIST-55: 54+1 MAC High-Throughput Streaming CNN Inference ASIC (SMIC 180 nm)

![Process](https://img.shields.io/badge/Process-SMIC%20180nm%20UHD%201P6M-blue)
![Architecture](https://img.shields.io/badge/Architecture-54%2B1%20MAC%20%7C%200%20SRAM-informational)
![Throughput](https://img.shields.io/badge/Throughput-392.34%20cyc%2Fimg%20(~401k%20FPS)-brightgreen)
![MAC Utilization](https://img.shields.io/badge/MAC%20Util-99.35%25%20Eff.%20%7C%2093.03%25%20Dense-orange)
![Signoff](https://img.shields.io/badge/Signoff-157.48%20MHz%20(6.35%20ns)%20Post--Route-success)

**StreamMNIST-55**（仓库目录：`rtl_54mac_mode1`）是一款面向手写数字识别（MNIST 0–9）的**纯寄存器、零 SRAM、高吞吐流式卷积神经网络（CNN）推理 ASIC**，源自电子科技大学（UESTC）2026《IC综合实验II（IC设计）》 流片级芯片设计项目。

本设计在严格的 **28 信号引脚** 与 **SMIC 180 nm `760 × 760 µm` Core** 约束下，将计算吞吐率推至 **16-bit 输入总线的物理带宽极限（I/O Roofline）**：稳态单图推理仅需 **392.34 cycles/image**（理论 I/O 下限为 392 cycles/image），在 SMIC 180 nm UHD 工艺下完成从 RTL 到 GDSII 的全流程物理实现与 Post-Route 时序签核，最高工作频率超过 **153.85 MHz – 157.48 MHz**，推理吞吐达 **~392k – 401k FPS**。

---

## 目录

- [1. 核心指标一览](#1-核心指标一览)
- [2. 网络拓扑与定点量化规格](#2-网络拓扑与定点量化规格)
- [3. 微架构设计与关键工程优化](#3-微架构设计与关键工程优化)
- [4. 乘法器利用率分析](#4-乘法器利用率分析)
- [5. 顶层接口与 Mode-1 通信协议](#5-顶层接口与-mode-1-通信协议)
- [6. 综合与物理实现 PPA 结果](#6-综合与物理实现-ppa-结果)
- [7. 仓库目录结构](#7-仓库目录结构)
- [8. 仿真验证与 ASIC 后端复现指南](#8-仿真验证与-asic-后端复现指南)
- [9. 声明与致谢](#9-声明与致谢)

---

## 1. 核心指标一览


| 维度                   | 设计规格 / 实测指标                                                                                                                                                                           |
| :--------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **工艺节点与库**       | SMIC 180 nm UHD RVT (`1P6M`, `SS 1.62 V / 125 °C`, `FF 1.98 V / -40 °C`)                                                                                                                    |
| **核心区面积约束**     | `760 × 760 µm` Core（`780 × 780 µm` Die，含 `10 µm` PG Ring Margin）                                                                                                                     |
| **信号引脚数**         | 28 独立信号引脚（21 Input + 7 Output；`16-bit` 并行像素/权重输入，`4-bit` 串行结果输出）                                                                                                      |
| **计算阵列**           | **55 个 `7u × 8s` 乘法器** = **54-MAC 卷积核心**（Conv1/Conv2 时分复用）+ **1-MAC 流式全连接单元**                                                                                           |
| **片上存储架构**       | **0 SRAM、0 手动锁存器**；`394 B (3,152 bit)` 全参数寄存器堆 + `1,714 bit` 层间流式特征/部分和缓存                                                                                            |
| **网络精度**           | 8-bit 量化整型 CNN，MNIST 官方独立测试集准确率**94.64%**（9,464 / 10,000）                                                                                                                    |
| **稳态吞吐率**         | **392.34 cycles/img**（Zero-Skip ON，100 图实测，I/O 带宽利用率 **99.91%**）<br>**419.00 cycles/img**（Zero-Skip OFF，确定性满算，无数据依赖）                                                |
| **乘法器利用率**       | 空间利用率**100%**；稳态等效算力利用率 **99.35%**（卷积 **99.91%**）；满算物理忙碌率 **93.03%**（卷积 **93.56%**）                                                                            |
| **Signoff 频率与吞吐** | **153.85 MHz (`6.50 ns`)** @ `0.60/0.36 ns` 不确定度 → **392,125 FPS** (`2.55 µs/img`)<br>**157.48 MHz (`6.35 ns`)** @ `0.25/0.36 ns` Post-CTS 不确定度 → **401,387 FPS** (`2.49 µs/img`) |
| **验证完备性**         | ModelSim / VCS RTL（100 公开图 + 气泡 + 7 组极限/对抗压力 + 帧中复位）+ Formality ICG 等价性 + DC Gate + Post-Route SS/FF 双角 SDF                                                            |

---

## 2. 网络拓扑与定点量化规格

网络由 2 层卷积、2 层最大池化与 1 层全连接组成。输入图像为 `28×28` 8-bit 无符号灰度图，进入 Conv1 前舍去 LSB 并高位补 0（映射至 `0..127`，`7u/8s` 统一表示）；所有权重与偏置均为 8-bit 有符号补码，硬件通过精确移位完成缩放与量化，计算结果与软件参考模型逐比特一致（Bit-Exact）。


| 网络层    |     输入维度     |             算子规格             |     输出维度     | 偏置/量化/激活                             | 理论 MAC 数 |    参数量    |
| :-------- | :--------------: | :------------------------------: | :--------------: | :----------------------------------------- | :---------: | :----------: |
| **Input** | `28×28×1` (U8) |      `pix >> 1` (取高 7 位)      | `28×28×1` (U7) | —                                         |     —     |      —      |
| **Conv1** |   `28×28×1`   | `3×3×1`, stride=1, valid, 3 ch |   `26×26×3`   | `b1 << 3`, S20 `>>> 8` + Sat + ReLU        |  `18,252`  |  `27B + 3B`  |
| **Pool1** |   `26×26×3`   |     `2×2` MaxPool, stride=2     |   `13×13×3`   | 无符号 7-bit 最大值                        |     —     |      —      |
| **Conv2** |   `13×13×3`   | `3×3×3`, stride=2, valid, 3 ch |    `6×6×3`    | `b2 << 2`, S21 `>>> 8` + Sat + ReLU        |   `2,916`   |  `81B + 3B`  |
| **Pool2** |    `6×6×3`    |     `2×2` MaxPool, stride=2     |  `3×3×3` (27)  | 无符号 7-bit 最大值                        |     —     |      —      |
| **FC**    |       `27`       |        `27 → 10` 全连接        |   `10` 类分数   | `b_fc << 1`, S21 → Argmax & `>>> 9` (S12) |    `270`    | `270B + 10B` |
| **总计**  |        —        |                —                | 31 × 4-bit 串行 | —                                         | **21,438** |  **394 B**  |

---

## 3. 微架构设计与关键工程优化

### 3.1 总体数据流与流水线架构

![StreamMNIST-55 总体硬件架构](images/README/1797678252954.png)

> **图 1**：StreamMNIST-55 顶层微架构与 `MAC9` 对称 `3+3+3` 部分和点积树内部结构。输入弹性缓冲与 30 级前瞻跳零行缓存为共享 54-MAC 核心供数，Pool1 行缓存回环复用实现 Conv2 无阻塞插缝，Pool2 特征流式送入独立 1-MAC FC 流水线与 4-bit 串行输出器。

### 3.2 核心硬件创新与 PPA 优化策略

1. **对齐 I/O Roofline 的 54-MAC 时分复用与空泡插缝调度（`ctrl_fsm_m1`）**

   * 54-MAC 阵列由 2 个对称引擎（Engine A 处理偶/左列，Engine B 处理奇/右列）× 3 个输出通道 × 9-MAC 构成，单帧卷积理论满载需 $338\ (\text{Conv1}) + 54\ (\text{Conv2}) = 392$ 拍，**与 16-bit 总线每帧 392 拍的输入时间完美对齐**。
   * **前瞻全零跳窗（Lookahead Zero-Skip）**：输入移位行缓存 `input_linebuf_sr` 为每对像素附带 1-bit 非零标志 `pair_nz`，仅用 6-FF NOR 提前 1 拍判定下一个 `3×4` 窗口是否全零。命中时直接旁路 54-MAC（由 `bias_only_c1` 替代输出），并立刻释放该拍供 Conv2 无缝插缝。
   * **里程碑早触发（Milestone Early Issue）**：当 `p1_row_buf` 写满列 `4 / 8 / 12` 时立即拉高 `p1_milestone`，无需等待整行池化结束即可发射对应列组（`k = 0 / 1 / 2`）的 Conv2 计算。
   * 实测在 100 张公开图上，每帧 54 拍 Conv2 中有 **46.25 拍**直接与 Conv1 全零跳窗并发执行，其余藏入行首 `col = 0` 空拍与帧间前两行空隙，反压 Stall 从 27 拍骤降至 **0.34 拍/帧**。
2. **面向 SMIC 180 nm 150+ MHz 签核的对称 `3+3+3` 点积拆分与深流水设计**

   * **`Stage-0M`（跨模块操作数预寄存）**：将来自行缓存/Pool1 的激活 MUX 与共享权重先捕获进 342-bit 无复位 `plain DQ` 寄存器，彻底切断跨模块长连线与乘法器关键路径的串接。
   * **`Stage-0C`（对称 `3+3+3` 拆分 `mac9_s0_54`）**：将每个 9-MAC 点积拆分为 3 组对称的 3 项部分和（`s3_0, s3_1, s3_2`，精确 17-bit 有符号），均衡 Wallace/CSA 压缩树深度，大幅压缩关键路径逻辑级数。
   * **`Stage-1A` / `Stage-1B` 拆分（`post_pool_buf_m1`）**：`Stage-1A` 将 3 路部分和与偏置/部分和并入单一 4 输入 20-bit CSA+CPA 加法器完成量化与 ReLU；`Stage-1B` 将 7-bit 水平/垂直 MaxPool 与行缓存写回独立拆级，实现各流水段延迟高度均衡。
   * **低扇出复制选择寄存器**：在 `ctrl_fsm_m1` 与 `mac_core_54_m1` 中显式复制 `s0_w_oh_co0/1/2`、`s0_is_c2_a/b`、`s0_c2_k_a/b`、`s1_use_psum_a/b`、`s1_use_b2_a/b` 并在 DC 中禁止 Register Merging，将单点扇出限制在 $\le 64$，避免后端 `place_opt` 触发高扇出 Buffer 风暴。
3. **独立 1-MAC 流式全连接流水线（完全隐藏 270 拍计算）**

   * `fc_pipe_1mac` 通过仅 3 槽（63-bit）特征 FIFO 实时承接 Pool2 流式输出，单乘法器每拍处理 1 个类别（每特征驻留 10 拍），共 270 拍完全隐藏在 392 拍图像传输窗口与帧间间隔内。
   * 权重读取在 `param_regfile_m1` 内切分为两级（`10 × 27:1` → `80b plain DQ` → `10:1`），累加器采用 `10 × 20b` 纯移位轮转寄存器 `fc_acc_sr[0:9]`（零读/写 MUX），兼顾高频与低面积。
4. **Zero-SRAM / Hold-Free 寄存器架构与纯 FF 门控时钟（ICG）**

   * **32-bit 分组直写参数堆**：将 `394 B (3,152 bit)` 权重与偏置组织为 100 个 `32b / 16b` 并行直写 Bank（`conv_mem`、`wfc_mem`、`bfc_mem`），由共享 32-bit 暂存总线 `{w_buf_hi, w_buf_lo}` 写入，彻底替代 3,152-bit 移位链——一次性消除海量短路径 Hold 违例，且推理全程所有参数 FF 保持 0% 翻转。
   * **纯 FF ICG + 紧凑无复位 DFF 重映射**：外部端口前级布置 1-Stage Elastic Skid Buffer 隔离外部 `input_delay` 与 `in_valid` 路径，确保全芯片 ICG 使能端 100% 由内部纯 FF 驱动；DC Pass-2 自动保护真实 `rst_n` 寄存器并将约 4,900+ 无复位数据通路寄存器统一重映射为面积紧凑的 `DQUHDV0P7`。

---

## 4. 乘法器利用率分析

本设计在所有网络层均实现 **100% 空间利用率**（Conv1 的 26 列与 Conv2 的 6 列均为双引擎偶对称，输出通道恰为 3，核行×输入通道恰为 9，无任何边界或通道空转）。基于 ModelSim 对 100 张公开测试集的周期精确统计，区分以下两种常用口径：

* **等效算力利用率（算法口径）**：$\text{Util}_{\text{algo}} = \dfrac{\text{理论总 MAC 数}}{\text{乘法器数} \times \text{统计周期数}}$
* **物理忙碌率（硬件有效激活口径）**：扣除 Zero-Skip 旁路的 Conv1 窗口，仅统计乘法器实际执行有效乘法的周期占比。


| 工作模式 / 统计窗口                         | 总周期数（每帧均值） | 54-MAC 有效拍/帧 | 等效算力利用率<br>*(54卷积 / 1-FC / 55综合)* | 物理忙碌率<br>*(54卷积 / 1-FC / 55综合)* |
| :------------------------------------------ | :------------------: | :--------------: | :------------------------------------------: | :--------------------------------------: |
| **100 图 Zero-Skip ON（稳态流式）**         | 39,234 (**392.34**) |      191.68      |         **99.91% / 68.82% / 99.35%**         |       **48.86% / 68.82% / 49.22%**       |
| 100 图 Zero-Skip ON（含末帧排空）           |   39,362 (393.62)   |      191.68      |           99.59% / 68.59% / 99.02%           |         48.70% / 68.59% / 49.06%         |
| 100 图 Zero-Skip ON（含 197 拍权重 + 排空） |   39,559 (395.59)   |      191.68      |           99.09% / 68.25% / 98.53%           |         48.45% / 68.25% / 48.81%         |
| **100 图 Zero-Skip OFF（稳态满算）**        | 41,900 (**419.00**) |      392.00      |         **93.56% / 64.44% / 93.03%**         |       **93.56% / 64.44% / 93.03%**       |
| 单图独立推理（图 0，Skip ON 含排空）        |     520 (520.00)     |      197.00      |           75.38% / 51.92% / 74.96%           |         37.88% / 51.92% / 38.14%         |

> **说明**：在 Zero-Skip OFF 确定性满算模式下（亦等价于全非零最稠密输入图像），每帧固定产生 27 拍输入反压（`392 + 27 = 419` 拍），物理利用率达 **93.03%**；开启 Zero-Skip 后，Conv1 平均跳过 **59.27%**（200.32/338）的全零窗口，使稳态吞吐逼近 392 拍 I/O 极限，全芯片等效算力利用率达到 **99.35%**。

---

## 5. 顶层接口与 Mode-1 通信协议

顶层模块为 [cnn_top.v](rtl_54mac_mode1/cnn_top.v)，共计 **28 个独立信号引脚**（21 Input + 7 Output）：


| 端口名      |  方向  | 位宽 | 功能说明                                                                                             |
| :---------- | :----: | :--: | :--------------------------------------------------------------------------------------------------- |
| `clk`       | Input |  1  | 系统主时钟                                                                                           |
| `rst_n`     | Input |  1  | 低有效异步复位（复位后进入权重初始化状态）                                                           |
| `in_valid`  | Input |  1  | 输入数据有效握手信号（配合`out_ctrl[0]` 构成 Valid/Ready 握手）                                      |
| `in_type`   | Input |  2  | 输入数据类型：`2'b01` = Conv 权重/偏置，`2'b10` = FC 权重/偏置，`2'b00` = 图像像素                   |
| `in_ctrl`   | Input |  3  | `in_ctrl[1]` = `disable_zero_skip`（`0` 开启跳零，`1` 关闭跳零）；`[2],[0]` 保留                     |
| `in_data`   | Input |  16  | 每拍 2 字节小端打包输入：`{byte_hi[15:8], byte_lo[7:0]}`                                             |
| `out_data`  | Output |  4  | 4-bit 串行输出数据（首拍为识别数字，随后 30 拍为 10 类 S12 分数）                                    |
| `out_valid` | Output |  1  | 输出有效标志（每帧连续拉高 31 拍，拍间无空拍）                                                       |
| `out_ctrl`  | Output |  2  | `out_ctrl[0]` = `in_ready`（外部输入反压就绪）；`out_ctrl[1]` = `img_mode_ready`（参数加载完毕标志） |

### Mode-1 运行时序

1. **一次性参数加载（共 197 拍，全程零反压 `in_ready = 1`）**：
   * 发送 **57 words**（`in_type = 2'b01`，114 B）：依次为 `w_conv1 (27B)` → `b_conv1 (3B)` → `w_conv2 (81B)` → `b_conv2 (3B)`。
   * 发送 **140 words**（`in_type = 2'b10`，280 B）：依次为 `w_fc (270B)` → `b_fc (10B)`。
   * 第 197 个 word 握手完成后 `out_ctrl[1]` (`img_mode_ready`) 立即拉高，芯片进入连续推理模式。
2. **连续流式图像推理（每帧 392 words，`in_type = 2'b00`）**：
   * 帧间无需重传任何权重，可直接背靠背连续送入多张图像；当内部 Conv2 尚未消化完上一行 Pool1 数据时，芯片通过 `out_ctrl[0]` (`in_ready = 0`) 自动反压。
3. **无空拍结果输出（每帧连续 31 拍）**：
   * 第 0 拍：`best_digit`（4-bit 无符号 `0..9`，同分取小编号）。
   * 第 1–30 拍：依次输出类别 `0..9` 的 12-bit 有符号分数（S21 算术右移 9 位），每类按 `[11:8] → [7:4] → [3:0]` 顺序发送 3 拍。

---

## 6. 综合与物理实现 PPA 结果

### 6.1 DC 逻辑综合频点扫描（SMIC 180 nm UHD + Foundry ICG）

约束条件：SS 最坏工艺角（`1.62 V / 125 °C`），`setup / hold uncertainty = 0.60 / 0.36 ns`，`IO delay = 0.20 × T`，`max_transition = 3.0 ns`，`max_fanout = 64`。面积按 `392.34 cyc/img` 计算稳态延迟与帧率：


|  目标周期  | 频率 (MHz) | DC Cell Area (µm²) | 单帧延迟 (µs/img) | 稳态吞吐率 (FPS) |
| :--------: | :--------: | :------------------: | :----------------: | :--------------: |
| `12.00 ns` |   83.33   |       `375.4k`       |       `4.71`       |    `212,401`    |
| `10.00 ns` |   100.00   |       `379.9k`       |       `3.92`       |    `254,881`    |
| `9.00 ns` |   111.11   |       `383.8k`       |       `3.53`       |    `283,201`    |
| `8.00 ns` |   125.00   |       `395.2k`       |       `3.14`       |    `318,601`    |
| `7.50 ns` |   133.33   |       `404.6k`       |       `2.94`       |    `339,841`    |
| `7.00 ns` |   142.86   |       `419.0k`       |       `2.75`       |    `364,116`    |
| `6.50 ns` |   153.85   |       `456.4k`       |       `2.55`       |    `392,125`    |
| `6.00 ns` |   166.67   |       `502.8k`       |       `2.35`       |    `424,802`    |

### 6.2 ICC 后端物理实现与 Signoff 里程碑

* **Floorplan & PG 网络**：`760 × 760 µm` Core（`780 × 780 µm` Die），`FILLTIEUHD` 井接触阵列（`30 µm` 间距），M5/M6 电源环与 `11×11` 镜像对称 Core 电源条（12×12 等分供电网格）。
* **多频点 Post-Route Signoff 收敛**：
  * 在严格 `0.60 / 0.36 ns` 时钟不确定度下，已完成 **100 MHz / 133.33 MHz / 142.86 MHz / 153.85 MHz (`6.50 ns`, 392,125 FPS)** 全流程 Post-Route Signoff。
  * 在 Post-CTS 传播时钟约束（`setup / hold = 0.25 / 0.36 ns`）下，已完成 **157.48 MHz (`6.35 ns`, ~401k FPS)** Post-Route ECO Signoff（0 Setup / 0 Hold 违例）。
* **后仿与等价性**：全流程支持 Formality（含 SVF ICG 引导）RTL-vs-Gate / RTL-vs-PostRoute 100% 等价性验证，以及 VCS Post-Route SS-MAX（Setup）与 FF-MIN（Hold）双角 SDF 反标仿真。

---

## 7. 仓库目录结构

```text
ASIC-for-CNN/
├── README.md                              # 项目技术文档（本文档）
├── images/README/                         # README 配图（顶层硬件架构图等）
└── rtl_54mac_mode1/                       # StreamMNIST-55 主工程目录（纯 Verilog-2001 RTL）
    ├── cnn_top.v                          # 芯片顶层：1-Stage 弹性 Skid Buffer + 全模块互联
    ├── ctrl_fsm_m1.v                      # Mode-1 全局状态机、32b 参数写入调度与 Stage-0 时分调度器
    ├── param_regfile_m1.v                 # 394B Hold-Free 32b/16b ICG 直写参数寄存器堆 + 2 级 FC 权重读取
    ├── input_linebuf_sr.v                 # 30×14b 纯移位输入行缓存 + 30b 前瞻全零检测链
    ├── mac_core_54_m1.v                   # 54-MAC 卷积核心（Stage-0M 预寄存 + Stage-0C 双引擎 6×9-MAC）
    ├── mac9_s0_54.v                       # 9-MAC 对称 3+3+3 拆分部分和点积单元（7u × 8s）
    ├── post_pool_buf_m1.v                 # Stage-1A 4 输入 20b 加法/量化/ReLU + Stage-1B Pool1/Pool2 与行缓存
    ├── fc_pipe_1mac.v                     # 3 槽 FIFO + 5 级单乘法器流式 FC 流水线 + 200b 移位累加器 + Argmax
    ├── out_nibble_tx.v                    # 31 拍连续无空拍 4-bit Nibble 发送器
    ├── tb_cnn_top.sv                      # 完整自检 RTL Testbench（公测集、气泡、极限压力、复位恢复）
    ├── run_modelsim_verify.py             # Windows/Linux ModelSim 自动化编译与回归脚本
    ├── sim_vectors/                       # 100 帧公开测试集与 7 组定向压力测试 HEX 向量
    │   ├── pub_{conv_w,fc_w,imgs,exp_nib}.hex
    │   └── str_{conv_w,fc_w,imgs,exp_nib}.hex
    └── scripts/                           # Synopsys 全流程自动化脚本（DC / FM / VCS / ICC / ECO）
        ├── common_env.tcl                 # 公共工艺库路径、环境变量与 PDK 单元自动发现
        ├── dc_synth.tcl                   # DC 三遍面积压缩 + ICG + DQUHDV0P7 重映射综合脚本
        ├── dc_check_ff.tcl                # FF 工艺角 Hold 预检脚本
        ├── fm_check.tcl                   # Formality ICG 等价性验证（支持 Gate 与 Post-Route）
        ├── icc_01_init.tcl                # ICC Milkyway 初始化与 TLU+ 加载
        ├── icc_02_floorplan.tcl           # 760×760 Core Floorplan、Well-Tap、PG Ring/Strap 与引脚布局
        ├── icc_03_place_cts_route.tcl     # 拥塞感知布局、ICG 感知 CTS、Zroute 绕线与 Antenna 修复
        ├── icc_04_eco_signoff.tcl         # Post-Route ECO 时序收口、Filler/Decap、DRC/LVS/PG 检查与 GDSII 导出
        ├── run_vcs_sim.sh                 # VCS 统一仿真入口（rtl / gate / saif / postroute / postroute_min）
        ├── tb_cnn_top_gate.sv             # 兼容 RTL / 门级 / 后仿 SDF 与 SAIF 采集的统一 Testbench
        ├── parse_summary.py               # 自动汇总 DC/ICC 报告生成 Markdown PPA 表格
        └── README_FLOW.md                 # 服务器全流程操作速查手册
```

---

## 8. 仿真验证与 ASIC 后端复现指南

### 8.1 RTL 功能回归测试

Testbench（`tb_cnn_top.sv`）内置完整自检与白盒 FIFO 溢出监控，覆盖以下 5 类场景（共验证 **9,548 个输出 Nibble，0 误差**）：

1. 100 张公开 MNIST 图像背靠背流式推理（Zero-Skip ON，~392.34 cyc/img）；
2. 100 张公开 MNIST 图像背靠背流式推理（Zero-Skip OFF，419.00 cyc/img）；
3. 100 张公开 MNIST 图像叠加 `0..2` 随机输入气泡（反压与弹性缓冲验证）；
4. 7 组定向极限压力用例（全 0、全 255、棋盘格、最高分平局 tie-break、对抗性上密下空 FIFO 压力等）；
5. 帧中异步复位 `rst_n` 恢复与重跑验证。

**ModelSim 本地命令行直接仿真（使用仓库内置 `sim_vectors/`）：**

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

### 8.2 Synopsys RTL-to-GDSII 全流程（SMIC 180 nm 服务器环境）

所有后端参数均可通过环境变量覆盖（详见 [common_env.tcl](rtl_54mac_mode1/scripts/common_env.tcl)），例如 `CLOCK_NS`、`DC_CLK_NS`（支持 DC 过约束网表导入 ICC）、`GATE_CLOCK`、`POST_CTS_UNCERT_SETUP/HOLD`、`CORE_W/H`、`SAIF_FILE` 等。

```bash
cd rtl_54mac_mode1
mkdir -p logs

# 1. DC 综合（示例：目标 6.5 ns / 153.85 MHz，默认开启 Foundry ICG）
export CLOCK_NS=6.5
dc_shell -f scripts/dc_synth.tcl    < /dev/null > logs/dc_${CLOCK_NS}ns.log 2>&1
dc_shell -f scripts/dc_check_ff.tcl < /dev/null > logs/dc_ff_${CLOCK_NS}ns.log 2>&1

# 2. Formality RTL-vs-Gate 形式验证（ICG + SVF）
fm_shell -f scripts/fm_check.tcl    < /dev/null > logs/fm_gate_${CLOCK_NS}ns.log 2>&1

# 3. VCS 门级验证 & SAIF 真实活动率采集
bash scripts/run_vcs_sim.sh gate ${CLOCK_NS}
bash scripts/run_vcs_sim.sh saif ${CLOCK_NS}

# 4. ICC 物理实现与 Post-Route ECO Signoff（输出 postroute 网表、SDF、SPEF、DEF、GDSII）
export SAIF_FILE=$PWD/sim_work/saif_${CLOCK_NS}ns/cnn_m1_saif_${CLOCK_NS}ns.saif
icc_shell -f scripts/icc_01_init.tcl            < /dev/null > logs/icc_01_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_02_floorplan.tcl       < /dev/null > logs/icc_02_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_03_place_cts_route.tcl < /dev/null > logs/icc_03_${CLOCK_NS}ns.log 2>&1
icc_shell -f scripts/icc_04_eco_signoff.tcl     < /dev/null > logs/icc_04_${CLOCK_NS}ns.log 2>&1

# 5. Post-Route 等价性验证 + SS(MAX) / FF(MIN) 双角 SDF 时序后仿
CHECK_POSTROUTE=1 fm_shell -f scripts/fm_check.tcl < /dev/null > logs/fm_pr_${CLOCK_NS}ns.log 2>&1
bash scripts/run_vcs_sim.sh postroute_all ${CLOCK_NS}

# 6. 自动汇总 DC & ICC PPA 报告
python3 scripts/parse_summary.py
```

---

## 9. 声明与致谢

* **课程背景**：本项目为电子科技大学（UESTC）2026 秋季学期《IC综合实验II（IC设计）》课程芯片设计成果，感谢王老师与助教团队提供的测试规格、验证基准与流片平台支持。
