// =============================================================================
// Module : cnn_top (v3 — Deterministic 4+5 Split 54+1 MAC Mode-1 CNN + ICG!)
// Role   : Top-level IC2 2026 MNIST CNN ASIC (Mode 1, ~392.3 cycles/img!).
//          Loads ALL 394B weights & biases once at startup:
//            - in_type=2'b01: 57 words (114B) Conv1+Conv2 weights & biases
//            - in_type=2'b10: 135 words (270B) FC weights + 5 words (10B) FC biases
//            - in_type=2'b00: Continuous 392 words/img back-to-back streaming!
//
// v3 ICC-Ready High-Frequency Highlights (100 / 125 MHz @ 0.60/0.36 uncert):
//   - Deterministic 4+5 MAC split (mac9_s0_54 -> 210b plain DQ partial sums)
//     + fused 3-input 20b add in Stage-1A + 30b hmax_r cut -> Stage-1B:
//     cuts logic depth in HALF (~18 levels vs 40!) with ZERO -retime!
//   - Replicated pure-FF one-hot Stage-0 selectors (s0_w_oh_co0/1/2,
//     s0_is_c2_a/b, s0_c2_k_a/b) eliminate ICC place_opt buffer storms!
//   - 1-MAC streaming pipelined FC unit + zero-MUX 2,080b circular w_fc SR
//   - 100% pure-FF ICG enables, 0 SRAM, 0 manual latches, ~5,243 DFFs!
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
    // -------------------------------------------------------------------------
    // 0. 1-Stage Elastic Valid/Ready Input Skid Buffer (v6 — isolates 2.0 ns
    //    external input_delay from u_ctrl & u_linebuf; in_ready = pure 1-FF!)
    //    IMPORTANT: Data enables (core_in_ready || !m_valid) and (!s_valid)
    //    depend ONLY on pure internal FFs -> ZERO in_valid on any ICG E-pin!
    // -------------------------------------------------------------------------
    wire        core_in_ready;
    wire        img_mode_ready;
    reg         m_valid, s_valid;
    reg  [1:0]  m_type,  s_type;
    reg  [15:0] m_data,  s_data;
    reg         m_pair_nz, s_pair_nz;

    wire ext_pair_nz  = (|in_data[7:1]) | (|in_data[15:9]);
    wire ext_in_ready = !s_valid;
    wire ext_hs       = in_valid && ext_in_ready;
    wire core_hs      = m_valid  && core_in_ready;

    assign out_ctrl = {img_mode_ready, ext_in_ready};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m_valid <= 1'b0;
            s_valid <= 1'b0;
        end else if (core_hs || !m_valid) begin
            if (s_valid) begin
                m_valid <= 1'b1;
                s_valid <= 1'b0;
            end else begin
                m_valid <= ext_hs;
                s_valid <= 1'b0;
            end
        end else if (ext_hs) begin
            s_valid <= 1'b1;
        end
    end

    // Pure-FF-enabled DQ payload registers (NO rst, ZERO in_valid in enable!)
    always @(posedge clk) begin
        if (core_in_ready || !m_valid) begin
            if (s_valid) begin
                m_type    <= s_type;
                m_data    <= s_data;
                m_pair_nz <= s_pair_nz;
            end else begin
                m_type    <= in_type;
                m_data    <= in_data;
                m_pair_nz <= ext_pair_nz;
            end
        end
        if (!s_valid) begin
            s_type    <= in_type;
            s_data    <= in_data;
            s_pair_nz <= ext_pair_nz;
        end
    end

    // Pure-FF 32-bit staged direct-write weight loading signals (v4 Hold-Free!)
    wire [15:0] w_buf_lo, w_buf_hi;
    wire [6:0]  wr_bank_sel;
    wire        conv_wr_en, conv_wr_tail;
    wire        wfc_wr_en,  wfc_wr_tail;
    wire        bfc_wr_en,  bfc_wr_tail;

    // Line-buffer lookahead & Conv1 windows
    wire        lb_shift;
    wire        next_win_all_zero;
    wire [62:0] c1_in_a_flat, c1_in_b_flat;

    // Replicated pure-FF Stage-0 selectors (one-hot weights + act MUXes)
    wire [3:0]  s0_w_oh_co0, s0_w_oh_co1, s0_w_oh_co2;
    wire        s0_is_c2_a, s0_is_c2_b;
    wire [1:0]  s0_c2_k_a,  s0_c2_k_b;

    // Stage-0 & Stage-1A control & datapath signals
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
    wire        s1_use_psum_a, s1_use_psum_b;
    wire        s1_use_b2_a,   s1_use_b2_b;

    wire signed [16:0] pipe_a0_s0, pipe_a0_s1, pipe_a0_s2;
    wire signed [16:0] pipe_a1_s0, pipe_a1_s1, pipe_a1_s2;
    wire signed [16:0] pipe_a2_s0, pipe_a2_s1, pipe_a2_s2;
    wire signed [16:0] pipe_b0_s0, pipe_b0_s1, pipe_b0_s2;
    wire signed [16:0] pipe_b1_s0, pipe_b1_s1, pipe_b1_s2;
    wire signed [16:0] pipe_b2_s0, pipe_b2_s1, pipe_b2_s2;

    // Parameter readouts
    wire [71:0]       w9_co0, w9_co1, w9_co2;
    wire [23:0]       b_conv1_flat, b_conv2_flat;
    wire [20:0]       bias_only_c1_flat;
    wire [3:0]        fc_w_cls, fc_b_cls;
    wire [4:0]        fc_w_feat;
    wire signed [7:0] w_fc_sel, b_fc_sel;

    // Inter-layer Conv2 / Pool1 / Pool2 -> FC streaming signals
    wire [62:0] c2_in_a_flat, c2_in_b_flat;
    wire        p1_milestone;
    wire        p2_valid;
    wire [20:0] p2_data;

    // FC -> Output TX signals
    wire        fc_done;
    wire        out_adv_cls, out_busy;
    wire [3:0]  best_digit;
    wire [11:0] out_score_s12;

    // 1. Mode-1 Global Controller & Pure-FF ICG Weight Stager (v6: driven by skid FFs!)
    ctrl_fsm_m1 u_ctrl (
        .clk               (clk),
        .rst_n             (rst_n),
        .in_valid          (m_valid),
        .in_type           (m_type),
        .in_ctrl           (in_ctrl),
        .in_data           (m_data),
        .in_ready          (core_in_ready),
        .img_mode_ready    (img_mode_ready),
        .next_win_all_zero (next_win_all_zero),
        .p1_milestone      (p1_milestone),
        .w_buf_lo          (w_buf_lo),
        .w_buf_hi          (w_buf_hi),
        .wr_bank_sel       (wr_bank_sel),
        .conv_wr_en        (conv_wr_en),
        .conv_wr_tail      (conv_wr_tail),
        .wfc_wr_en         (wfc_wr_en),
        .wfc_wr_tail       (wfc_wr_tail),
        .bfc_wr_en         (bfc_wr_en),
        .bfc_wr_tail       (bfc_wr_tail),
        .lb_shift          (lb_shift),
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

    // 2. Mode-1 Full Parameter Storage (394B = 3,152b, Hold-Free 32b ICG Banks!)
    param_regfile_m1 u_params (
        .clk               (clk),
        .w_buf_lo          (w_buf_lo),
        .w_buf_hi          (w_buf_hi),
        .wr_bank_sel       (wr_bank_sel),
        .conv_wr_en        (conv_wr_en),
        .conv_wr_tail      (conv_wr_tail),
        .wfc_wr_en         (wfc_wr_en),
        .wfc_wr_tail       (wfc_wr_tail),
        .bfc_wr_en         (bfc_wr_en),
        .bfc_wr_tail       (bfc_wr_tail),
        .w_oh_co0          (s0_w_oh_co0),
        .w_oh_co1          (s0_w_oh_co1),
        .w_oh_co2          (s0_w_oh_co2),
        .fc_w_cls          (fc_w_cls),
        .fc_w_feat         (fc_w_feat),
        .fc_b_cls          (fc_b_cls),
        .w9_co0            (w9_co0),
        .w9_co1            (w9_co1),
        .w9_co2            (w9_co2),
        .b_conv1_flat      (b_conv1_flat),
        .b_conv2_flat      (b_conv2_flat),
        .bias_only_c1_flat (bias_only_c1_flat),
        .w_fc_sel          (w_fc_sel),
        .b_fc_sel          (b_fc_sel)
    );

    // 3. Pure 30-Stage Shift-Register Input Line Buffer (420b + 30b pair_nz)
    input_linebuf_sr u_linebuf (
        .clk               (clk),
        .lb_shift          (lb_shift),
        .pix_lo            (m_data[7:1]),
        .pix_hi            (m_data[15:9]),
        .in_pair_nz        (m_pair_nz),
        .next_win_all_zero (next_win_all_zero),
        .c1_in_a_flat      (c1_in_a_flat),
        .c1_in_b_flat      (c1_in_b_flat)
    );

    // 4. Symmetric 3+3+3 Split 54-MAC Core (v7: Stage-0M Pre-Reg + 306b plain DQ!)
    mac_core_54_m1 u_mac (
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
        .s1_use_psum_a (s1_use_psum_a),
        .s1_use_psum_b (s1_use_psum_b),
        .s1_use_b2_a   (s1_use_b2_a),
        .s1_use_b2_b   (s1_use_b2_b),
        .pipe_a0_s0    (pipe_a0_s0),
        .pipe_a0_s1    (pipe_a0_s1),
        .pipe_a0_s2    (pipe_a0_s2),
        .pipe_a1_s0    (pipe_a1_s0),
        .pipe_a1_s1    (pipe_a1_s1),
        .pipe_a1_s2    (pipe_a1_s2),
        .pipe_a2_s0    (pipe_a2_s0),
        .pipe_a2_s1    (pipe_a2_s1),
        .pipe_a2_s2    (pipe_a2_s2),
        .pipe_b0_s0    (pipe_b0_s0),
        .pipe_b0_s1    (pipe_b0_s1),
        .pipe_b0_s2    (pipe_b0_s2),
        .pipe_b1_s0    (pipe_b1_s0),
        .pipe_b1_s1    (pipe_b1_s1),
        .pipe_b1_s2    (pipe_b1_s2),
        .pipe_b2_s0    (pipe_b2_s0),
        .pipe_b2_s1    (pipe_b2_s1),
        .pipe_b2_s2    (pipe_b2_s2)
    );

    // 5. Split Stage-1A (4-Input Final MAC Sum) / Stage-1B Streaming Pool2
    post_pool_buf_m1 u_post (
        .clk               (clk),
        .rst_n             (rst_n),
        .s1_c1_valid       (s1_c1_valid),
        .s1_c1_skip        (s1_c1_skip),
        .s1_c1_odd_row     (s1_c1_odd_row),
        .s1_c1_pc          (s1_c1_pc),
        .s1_c2_valid       (s1_c2_valid),
        .s1_c2_op          (s1_c2_op),
        .s1_c2_r           (s1_c2_r),
        .s1_use_psum_a     (s1_use_psum_a),
        .s1_use_psum_b     (s1_use_psum_b),
        .s1_use_b2_a       (s1_use_b2_a),
        .s1_use_b2_b       (s1_use_b2_b),
        .pipe_a0_s0        (pipe_a0_s0),
        .pipe_a0_s1        (pipe_a0_s1),
        .pipe_a0_s2        (pipe_a0_s2),
        .pipe_a1_s0        (pipe_a1_s0),
        .pipe_a1_s1        (pipe_a1_s1),
        .pipe_a1_s2        (pipe_a1_s2),
        .pipe_a2_s0        (pipe_a2_s0),
        .pipe_a2_s1        (pipe_a2_s1),
        .pipe_a2_s2        (pipe_a2_s2),
        .pipe_b0_s0        (pipe_b0_s0),
        .pipe_b0_s1        (pipe_b0_s1),
        .pipe_b0_s2        (pipe_b0_s2),
        .pipe_b1_s0        (pipe_b1_s0),
        .pipe_b1_s1        (pipe_b1_s1),
        .pipe_b1_s2        (pipe_b1_s2),
        .pipe_b2_s0        (pipe_b2_s0),
        .pipe_b2_s1        (pipe_b2_s1),
        .pipe_b2_s2        (pipe_b2_s2),
        .b_conv1_flat      (b_conv1_flat),
        .b_conv2_flat      (b_conv2_flat),
        .bias_only_c1_flat (bias_only_c1_flat),
        .s0_c2_k_a         (s0_c2_k_a),
        .s0_c2_k_b         (s0_c2_k_b),
        .c2_in_a_flat      (c2_in_a_flat),
        .c2_in_b_flat      (c2_in_b_flat),
        .p1_milestone      (p1_milestone),
        .p2_valid          (p2_valid),
        .p2_data           (p2_data)
    );

    // 6. Mode-1 3-Stage Single-Multiplier Pipelined FC Unit (3-slot FIFO + 200b Acc SR)
    fc_pipe_1mac u_fc (
        .clk           (clk),
        .rst_n         (rst_n),
        .p2_valid      (p2_valid),
        .p2_data       (p2_data),
        .fc_w_cls      (fc_w_cls),
        .fc_w_feat     (fc_w_feat),
        .w_fc_sel      (w_fc_sel),
        .fc_b_cls      (fc_b_cls),
        .b_fc_sel      (b_fc_sel),
        .out_busy      (out_busy),
        .out_adv_cls   (out_adv_cls),
        .fc_done       (fc_done),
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
