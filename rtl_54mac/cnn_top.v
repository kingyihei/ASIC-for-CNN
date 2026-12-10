// =============================================================================
// Module : cnn_top (v2 — Non-ICG Ultra-Compact High-Freq 54+2 MAC Streaming)
// Role   : Top-level IC2 2026 MNIST CNN ASIC (Mode 2, 527.3 cycles/img!).
// v2 PPA :
//   - True unbroken 9-term fused CSA SOP in mac9_s0_54 (6 CPAs vs v1's 66 CPAs)
//   - 114b PipeReg (down from 210b -> -96 DFFs)
//   - Pre-decoded 4-bit one-hot weight selectors (zero pre-decode on #1 path)
//   - Merged Stage-1 post-processing with 2-input 20b adders (-30 DFFs)
//   - Shared 21b FC adders + shift-register score FIFO (zero 10:1 score MUX)
//   - Pure standard-cell DFF (0 SRAM, 0 Latch, 0 ICG required, ~3,065 DFFs!)
// =============================================================================
module cnn_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        in_valid,
    input  wire [1:0]  in_type,
    input  wire [2:0]  in_ctrl,
    input  wire [15:0] in_data,
    output wire [3:0]  out_data,
    output wire        out_valid,
    output wire [1:0]  out_ctrl
);
    wire       in_ready;
    wire       req_fc_w;
    wire       w_we;
    wire       lb_shift;
    wire       fc_enter;
    wire       fc_step_en;

    assign out_ctrl = {req_fc_w, in_ready};

    // Line-buffer lookahead & Conv1 windows
    wire        next_win_all_zero;
    wire [62:0] c1_in_a_flat, c1_in_b_flat;

    // Replicated pure-FF Stage-0 datapath selectors (4-bit one-hot weights!)
    wire [3:0]  s0_w_oh_co0, s0_w_oh_co1, s0_w_oh_co2;
    wire        s0_is_c2_a, s0_is_c2_b;
    wire [1:0]  s0_c2_k_a, s0_c2_k_b;

    // Stage-0 -> Stage-1 control & 6 x 19-bit fused dot products
    wire        s0_c1_valid, s0_c1_skip, s0_c1_odd_row;
    wire [3:0]  s0_c1_pc;
    wire        s0_c2_valid;
    wire [1:0]  s0_c2_op;
    wire [2:0]  s0_c2_r;

    wire        s1_c1_valid, s1_c1_skip, s1_c1_odd_row;
    wire [3:0]  s1_c1_pc;
    wire        s1_c2_valid;
    wire [1:0]  s1_c2_op;
    wire [2:0]  s1_c2_r;

    wire signed [18:0] pipe_a0, pipe_a1, pipe_a2;
    wire signed [18:0] pipe_b0, pipe_b1, pipe_b2;

    // Weights & biases
    wire [71:0]       w9_co0, w9_co1, w9_co2;
    wire [23:0]       b_conv1_flat, b_conv2_flat;
    wire [20:0]       bias_only_c1_flat;
    wire signed [7:0] b_fc_sel;
    wire [3:0]        b_fc_cls;

    // Inter-layer Conv2 / Pool1 / Pool2 & FC signals
    wire [62:0]       c2_in_a_flat, c2_in_b_flat;
    wire              p1_milestone;

    wire [4:0]        fc_k_rd;
    wire [6:0]        fc_feat0, fc_feat1;
    wire              fc_last_hs, fc_done, fc_pipe_busy;

    wire              out_adv_cls;
    wire [3:0]        best_digit;
    wire [11:0]       out_score_s12;
    wire              out_busy;

    // 1. Global High-Frequency Controller & One-Hot Stage-0 Pre-Scheduler
    ctrl_fsm_54 u_ctrl (
        .clk               (clk),
        .rst_n             (rst_n),
        .in_valid          (in_valid),
        .in_type           (in_type),
        .in_ctrl           (in_ctrl),
        .in_ready          (in_ready),
        .req_fc_w          (req_fc_w),
        .next_win_all_zero (next_win_all_zero),
        .p1_milestone      (p1_milestone),
        .fc_last_hs        (fc_last_hs),
        .fc_pipe_busy      (fc_pipe_busy),
        .out_busy          (out_busy),
        .w_we              (w_we),
        .lb_shift          (lb_shift),
        .fc_enter          (fc_enter),
        .fc_step_en        (fc_step_en),
        .s0_w_oh_co0       (s0_w_oh_co0),
        .s0_w_oh_co1       (s0_w_oh_co1),
        .s0_w_oh_co2       (s0_w_oh_co2),
        .s0_is_c2_a        (s0_is_c2_a),
        .s0_is_c2_b        (s0_is_c2_b),
        .s0_c2_k_a         (s0_c2_k_a),
        .s0_c2_k_b         (s0_c2_k_b),
        .s0_c1_valid       (s0_c1_valid),
        .s0_c1_skip        (s0_c1_skip),
        .s0_c1_odd_row     (s0_c1_odd_row),
        .s0_c1_pc          (s0_c1_pc),
        .s0_c2_valid       (s0_c2_valid),
        .s0_c2_op          (s0_c2_op),
        .s0_c2_r           (s0_c2_r)
    );

    // 2. Shift-Loaded Parameter Register File (992b, 3 x One-Hot 4:1 MUX)
    param_regfile_54 u_params (
        .clk               (clk),
        .w_we              (w_we),
        .in_data           (in_data),
        .w_oh_co0          (s0_w_oh_co0),
        .w_oh_co1          (s0_w_oh_co1),
        .w_oh_co2          (s0_w_oh_co2),
        .b_fc_cls          (b_fc_cls),
        .w9_co0            (w9_co0),
        .w9_co1            (w9_co1),
        .w9_co2            (w9_co2),
        .b_conv1_flat      (b_conv1_flat),
        .b_conv2_flat      (b_conv2_flat),
        .bias_only_c1_flat (bias_only_c1_flat),
        .b_fc_sel          (b_fc_sel)
    );

    // 3. Pure 30-Stage Shift-Register Line Buffer (420b + 30b pair_nz)
    input_linebuf_sr u_linebuf (
        .clk               (clk),
        .lb_shift          (lb_shift),
        .pix_lo            (in_data[7:1]),
        .pix_hi            (in_data[15:9]),
        .next_win_all_zero (next_win_all_zero),
        .c1_in_a_flat      (c1_in_a_flat),
        .c1_in_b_flat      (c1_in_b_flat)
    );

    // 4. Pure Convolution 54-MAC (2x27) Fused SOP Core + 114b Plain DQ PipeReg
    mac_core_54 u_mac (
        .clk           (clk),
        .rst_n         (rst_n),
        .s0_is_c2_a    (s0_is_c2_a),
        .s0_is_c2_b    (s0_is_c2_b),
        .s0_c1_valid   (s0_c1_valid),
        .s0_c1_skip    (s0_c1_skip),
        .s0_c1_odd_row (s0_c1_odd_row),
        .s0_c1_pc      (s0_c1_pc),
        .s0_c2_valid   (s0_c2_valid),
        .s0_c2_op      (s0_c2_op),
        .s0_c2_r       (s0_c2_r),
        .c1_in_a_flat  (c1_in_a_flat),
        .c1_in_b_flat  (c1_in_b_flat),
        .c2_in_a_flat  (c2_in_a_flat),
        .c2_in_b_flat  (c2_in_b_flat),
        .w9_co0        (w9_co0),
        .w9_co1        (w9_co1),
        .w9_co2        (w9_co2),
        .s1_c1_valid   (s1_c1_valid),
        .s1_c1_skip    (s1_c1_skip),
        .s1_c1_odd_row (s1_c1_odd_row),
        .s1_c1_pc      (s1_c1_pc),
        .s1_c2_valid   (s1_c2_valid),
        .s1_c2_op      (s1_c2_op),
        .s1_c2_r       (s1_c2_r),
        .pipe_a0       (pipe_a0),
        .pipe_a1       (pipe_a1),
        .pipe_a2       (pipe_a2),
        .pipe_b0       (pipe_b0),
        .pipe_b1       (pipe_b1),
        .pipe_b2       (pipe_b2)
    );

    // 5. Merged Stage-1 Post-Processing & Banked Pool2 Buffer
    post_pool_buf_54 u_post (
        .clk               (clk),
        .rst_n             (rst_n),
        .s1_c1_valid       (s1_c1_valid),
        .s1_c1_skip        (s1_c1_skip),
        .s1_c1_odd_row     (s1_c1_odd_row),
        .s1_c1_pc          (s1_c1_pc),
        .s1_c2_valid       (s1_c2_valid),
        .s1_c2_op          (s1_c2_op),
        .s1_c2_r           (s1_c2_r),
        .pipe_a0           (pipe_a0),
        .pipe_a1           (pipe_a1),
        .pipe_a2           (pipe_a2),
        .pipe_b0           (pipe_b0),
        .pipe_b1           (pipe_b1),
        .pipe_b2           (pipe_b2),
        .b_conv1_flat      (b_conv1_flat),
        .b_conv2_flat      (b_conv2_flat),
        .bias_only_c1_flat (bias_only_c1_flat),
        .s0_c2_k_a         (s0_c2_k_a),
        .s0_c2_k_b         (s0_c2_k_b),
        .c2_in_a_flat      (c2_in_a_flat),
        .c2_in_b_flat      (c2_in_b_flat),
        .p1_milestone      (p1_milestone),
        .fc_k_rd           (fc_k_rd),
        .fc_feat0          (fc_feat0),
        .fc_feat1          (fc_feat1)
    );

    // 6. 4-Stage Mode-2 Streaming FC Unit (2 Dedicated MACs + Shift Score FIFO)
    fc_stream_unit_54 u_fc (
        .clk           (clk),
        .rst_n         (rst_n),
        .fc_enter      (fc_enter),
        .fc_step_en    (fc_step_en),
        .in_data       (in_data),
        .fc_k_rd       (fc_k_rd),
        .fc_feat0      (fc_feat0),
        .fc_feat1      (fc_feat1),
        .b_fc_sel      (b_fc_sel),
        .b_fc_cls      (b_fc_cls),
        .fc_last_hs    (fc_last_hs),
        .fc_done       (fc_done),
        .fc_pipe_busy  (fc_pipe_busy),
        .out_adv_cls   (out_adv_cls),
        .best_digit    (best_digit),
        .out_score_s12 (out_score_s12)
    );

    // 7. Autonomous 31-Cycle Continuous 4-Bit Output Transmitter
    out_nibble_tx u_tx (
        .clk           (clk),
        .rst_n         (rst_n),
        .out_start     (fc_done),
        .best_digit    (best_digit),
        .out_score_s12 (out_score_s12),
        .out_adv_cls   (out_adv_cls),
        .out_data      (out_data),
        .out_valid     (out_valid),
        .out_busy      (out_busy)
    );
endmodule
