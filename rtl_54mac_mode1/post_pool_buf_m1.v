// =============================================================================
// Module : post_pool_buf_m1 (v3 — 3-Input Final MAC Add + Split Stage-1A/1B)
// Role   : Ultra-compact post-processing & inter-layer buffers for Mode 1:
//            - Stage-1A (~3.5 ns DC / ~4.8 ns ICC):
//                6 x fused 3-input 20-bit adder (s4 + s5 + base) + Quant/ReLU
//                + 3 x hmax -> 21-bit plain DQ cut (hmax_r0/1/2)
//            - Stage-1B (~1.8 ns DC / ~2.5 ns ICC):
//                Independent Pool1 & Pool2 vmax + writebacks + direct streaming
//                p2_valid/p2_data to fc_pipe_1mac!
//            - Pure 3-stage c2_psum_sr (360b) + 13-stage p1_half_sr (273b) +
//              p1_row_buf (273b) + 3-stage p2_half_sr (63b), ALL pure-FF ICG!
// v3 PPA :
//   - Absorbs the final (s4 + s5) recombination right into Stage-1A's 3-input
//     20-bit CSA+CPA adder (adds only 1 FA level!), keeping BOTH Stage-0A and
//     Stage-1A balanced around ~18 logic levels for clean 100 / 125 MHz ICC!
//   - Replicated s0_c2_k_a / s0_c2_k_b keep Stage-0A MUX fanout <= 63!
// =============================================================================
module post_pool_buf_m1 (
    input  wire        clk,
    input  wire        rst_n,

    // From mac_core_54_m1 (Stage-1A inputs — all pure FF!)
    input  wire        s1_c1_valid,
    input  wire        s1_c1_skip,
    input  wire        s1_c1_odd_row,
    input  wire [3:0]  s1_c1_pc,
    input  wire        s1_c2_valid,
    input  wire [1:0]  s1_c2_op,
    input  wire [2:0]  s1_c2_r,
    input  wire        s1_use_psum_a,
    input  wire        s1_use_psum_b,
    input  wire        s1_use_b2_a,
    input  wire        s1_use_b2_b,

    input  wire signed [16:0] pipe_a0_s0,
    input  wire signed [16:0] pipe_a0_s1,
    input  wire signed [16:0] pipe_a0_s2,
    input  wire signed [16:0] pipe_a1_s0,
    input  wire signed [16:0] pipe_a1_s1,
    input  wire signed [16:0] pipe_a1_s2,
    input  wire signed [16:0] pipe_a2_s0,
    input  wire signed [16:0] pipe_a2_s1,
    input  wire signed [16:0] pipe_a2_s2,
    input  wire signed [16:0] pipe_b0_s0,
    input  wire signed [16:0] pipe_b0_s1,
    input  wire signed [16:0] pipe_b0_s2,
    input  wire signed [16:0] pipe_b1_s0,
    input  wire signed [16:0] pipe_b1_s1,
    input  wire signed [16:0] pipe_b1_s2,
    input  wire signed [16:0] pipe_b2_s0,
    input  wire signed [16:0] pipe_b2_s1,
    input  wire signed [16:0] pipe_b2_s2,

    // Hardwired biases from param_regfile_m1
    input  wire [23:0] b_conv1_flat,
    input  wire [23:0] b_conv2_flat,
    input  wire [20:0] bias_only_c1_flat,

    // Replicated Stage-0 Conv2 column-pair read selectors (0,1,2)
    input  wire [1:0]  s0_c2_k_a,
    input  wire [1:0]  s0_c2_k_b,

    // Conv2 9-element activation outputs to mac_core_54_m1
    output wire [62:0] c2_in_a_flat,
    output wire [62:0] c2_in_b_flat,

    // Milestone pulse to ctrl_fsm_m1
    output wire        p1_milestone,

    // Direct streaming Pool2 output to fc_pipe_1mac (9 pulses/img, 3 feats each)
    output wire        p2_valid,
    output wire [20:0] p2_data
);
    localparam [1:0] OP_NOP    = 2'd0,
                     OP_C2_KR0 = 2'd1,
                     OP_C2_KR1 = 2'd2,
                     OP_C2_KR2 = 2'd3;

    // Inter-layer storage (ALL NO async reset -> compact DFF + clean ICG!)
    reg signed [19:0] c2_psum_a   [0:2][0:2];  // 360b pure 3-stage shift
    reg signed [19:0] c2_psum_b   [0:2][0:2];
    reg [20:0]        p1_half_buf [0:12];      // 273b direct-write (0 hold chain!)
    reg [20:0]        p1_row_buf  [0:12];      // 273b indexed write, 3:1 read
    reg [20:0]        p2_half_sr  [0:2];       //  63b pure 3-stage shift

    // Stage-1A -> Stage-1B compact 51-bit pipeline cut (49 plain DQ + 3 DR ctrl)
    // v6: Registers qa/qb (42b) instead of hmax (21b) so 7-bit HMax moves into
    //     Stage-1B (~4.3 ns) and cuts Stage-1A by ~1.5 ns with ZERO extra cycles!
    //     Also pre-registers p1_milestone_q as a pure 1-FF output to u_ctrl!
    reg [6:0] qa_r0, qa_r1, qa_r2;
    reg [6:0] qb_r0, qb_r1, qb_r2;
    reg       s2_c1_skip, s2_c1_odd_row;
    reg [3:0] s2_c1_pc;
    reg       s2_c2_r_odd;
    reg       s2_c1_valid, s2_c2_valid;
    reg       p1_milestone_q;

    // Unpack biases
    wire signed [7:0] b1_0 = $signed(b_conv1_flat[7:0]);
    wire signed [7:0] b1_1 = $signed(b_conv1_flat[15:8]);
    wire signed [7:0] b1_2 = $signed(b_conv1_flat[23:16]);

    wire signed [7:0] b2_0 = $signed(b_conv2_flat[7:0]);
    wire signed [7:0] b2_1 = $signed(b_conv2_flat[15:8]);
    wire signed [7:0] b2_2 = $signed(b_conv2_flat[23:16]);

    wire [6:0] bz0 = bias_only_c1_flat[6:0];
    wire [6:0] bz1 = bias_only_c1_flat[13:7];
    wire [6:0] bz2 = bias_only_c1_flat[20:14];

    // =========================================================================
    // Stage-1A: 6 x Fused 4-Input 20b Add (s0 + s1 + s2 + base) + Quant/ReLU
    // v7: Pre-registered replicated s1_use_psum_a/b & s1_use_b2_a/b keep base
    //     MUX fanout <= 60 and arrival-aligned with the first 3:2 FA of s0+s1+s2!
    // =========================================================================
    wire signed [19:0] b1_e0 = {{9{b1_0[7]}},  b1_0, 3'b000};
    wire signed [19:0] b1_e1 = {{9{b1_1[7]}},  b1_1, 3'b000};
    wire signed [19:0] b1_e2 = {{9{b1_2[7]}},  b1_2, 3'b000};

    wire signed [19:0] b2_e0 = {{10{b2_0[7]}}, b2_0, 2'b00};
    wire signed [19:0] b2_e1 = {{10{b2_1[7]}}, b2_1, 2'b00};
    wire signed [19:0] b2_e2 = {{10{b2_2[7]}}, b2_2, 2'b00};

    wire signed [19:0] base_a0 = s1_use_psum_a ? c2_psum_a[0][0] : (s1_use_b2_a ? b2_e0 : b1_e0);
    wire signed [19:0] base_a1 = s1_use_psum_a ? c2_psum_a[0][1] : (s1_use_b2_a ? b2_e1 : b1_e1);
    wire signed [19:0] base_a2 = s1_use_psum_a ? c2_psum_a[0][2] : (s1_use_b2_a ? b2_e2 : b1_e2);

    wire signed [19:0] base_b0 = s1_use_psum_b ? c2_psum_b[0][0] : (s1_use_b2_b ? b2_e0 : b1_e0);
    wire signed [19:0] base_b1 = s1_use_psum_b ? c2_psum_b[0][1] : (s1_use_b2_b ? b2_e1 : b1_e1);
    wire signed [19:0] base_b2 = s1_use_psum_b ? c2_psum_b[0][2] : (s1_use_b2_b ? b2_e2 : b1_e2);

    wire signed [19:0] sum_a0 = ({{3{pipe_a0_s0[16]}}, pipe_a0_s0} +
                                 {{3{pipe_a0_s1[16]}}, pipe_a0_s1} +
                                 {{3{pipe_a0_s2[16]}}, pipe_a0_s2}) + base_a0;
    wire signed [19:0] sum_a1 = ({{3{pipe_a1_s0[16]}}, pipe_a1_s0} +
                                 {{3{pipe_a1_s1[16]}}, pipe_a1_s1} +
                                 {{3{pipe_a1_s2[16]}}, pipe_a1_s2}) + base_a1;
    wire signed [19:0] sum_a2 = ({{3{pipe_a2_s0[16]}}, pipe_a2_s0} +
                                 {{3{pipe_a2_s1[16]}}, pipe_a2_s1} +
                                 {{3{pipe_a2_s2[16]}}, pipe_a2_s2}) + base_a2;

    wire signed [19:0] sum_b0 = ({{3{pipe_b0_s0[16]}}, pipe_b0_s0} +
                                 {{3{pipe_b0_s1[16]}}, pipe_b0_s1} +
                                 {{3{pipe_b0_s2[16]}}, pipe_b0_s2}) + base_b0;
    wire signed [19:0] sum_b1 = ({{3{pipe_b1_s0[16]}}, pipe_b1_s0} +
                                 {{3{pipe_b1_s1[16]}}, pipe_b1_s1} +
                                 {{3{pipe_b1_s2[16]}}, pipe_b1_s2}) + base_b1;
    wire signed [19:0] sum_b2 = ({{3{pipe_b2_s0[16]}}, pipe_b2_s0} +
                                 {{3{pipe_b2_s1[16]}}, pipe_b2_s1} +
                                 {{3{pipe_b2_s2[16]}}, pipe_b2_s2}) + base_b2;

    // 1-line Quant + ReLU
    wire [6:0] qa0 = sum_a0[19] ? 7'd0 : ((|sum_a0[18:15]) ? 7'd127 : sum_a0[14:8]);
    wire [6:0] qa1 = sum_a1[19] ? 7'd0 : ((|sum_a1[18:15]) ? 7'd127 : sum_a1[14:8]);
    wire [6:0] qa2 = sum_a2[19] ? 7'd0 : ((|sum_a2[18:15]) ? 7'd127 : sum_a2[14:8]);

    wire [6:0] qb0 = sum_b0[19] ? 7'd0 : ((|sum_b0[18:15]) ? 7'd127 : sum_b0[14:8]);
    wire [6:0] qb1 = sum_b1[19] ? 7'd0 : ((|sum_b1[18:15]) ? 7'd127 : sum_b1[14:8]);
    wire [6:0] qb2 = sum_b2[19] ? 7'd0 : ((|sum_b2[18:15]) ? 7'd127 : sum_b2[14:8]);

    // Unconditional plain DQ Stage-1A -> Stage-1B payload cut (49b, NO rst, NO en)
    always @(posedge clk) begin
        qa_r0         <= qa0;
        qa_r1         <= qa1;
        qa_r2         <= qa2;
        qb_r0         <= qb0;
        qb_r1         <= qb1;
        qb_r2         <= qb2;
        s2_c1_skip    <= s1_c1_skip;
        s2_c1_odd_row <= s1_c1_odd_row;
        s2_c1_pc      <= s1_c1_pc;
        s2_c2_r_odd   <= s1_c2_r[0];
    end

    // Minimal 3-bit async-reset valid & pure-FF milestone pipeline for Stage-1B
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_c1_valid    <= 1'b0;
            s2_c2_valid    <= 1'b0;
            p1_milestone_q <= 1'b0;
        end else begin
            s2_c1_valid    <= s1_c1_valid;
            s2_c2_valid    <= s1_c2_valid && (s1_c2_op == OP_C2_KR2);
            p1_milestone_q <= s1_c1_valid && s1_c1_odd_row &&
                              ((s1_c1_pc == 4'd4) || (s1_c1_pc == 4'd8) || (s1_c1_pc == 4'd12));
        end
    end

    // =========================================================================
    // Stage-1B: Horizontal 2x1 Max + Independent Pool1 & Pool2 Vertical Max
    // =========================================================================
    wire [6:0] hmax_r0 = (qa_r0 >= qb_r0) ? qa_r0 : qb_r0;
    wire [6:0] hmax_r1 = (qa_r1 >= qb_r1) ? qa_r1 : qb_r1;
    wire [6:0] hmax_r2 = (qa_r2 >= qb_r2) ? qa_r2 : qb_r2;

    wire [6:0] c1_h0 = s2_c1_skip ? bz0 : hmax_r0;
    wire [6:0] c1_h1 = s2_c1_skip ? bz1 : hmax_r1;
    wire [6:0] c1_h2 = s2_c1_skip ? bz2 : hmax_r2;

    // Direct-indexed 13:1 read of p1_half_buf (eliminates 273 shift-chain hold paths!)
    reg [20:0] p1_prev_word;
    always @(*) begin
        case (s2_c1_pc)
            4'd0:    p1_prev_word = p1_half_buf[0];
            4'd1:    p1_prev_word = p1_half_buf[1];
            4'd2:    p1_prev_word = p1_half_buf[2];
            4'd3:    p1_prev_word = p1_half_buf[3];
            4'd4:    p1_prev_word = p1_half_buf[4];
            4'd5:    p1_prev_word = p1_half_buf[5];
            4'd6:    p1_prev_word = p1_half_buf[6];
            4'd7:    p1_prev_word = p1_half_buf[7];
            4'd8:    p1_prev_word = p1_half_buf[8];
            4'd9:    p1_prev_word = p1_half_buf[9];
            4'd10:   p1_prev_word = p1_half_buf[10];
            4'd11:   p1_prev_word = p1_half_buf[11];
            default: p1_prev_word = p1_half_buf[12];
        endcase
    end

    wire [6:0] p1_prev0 = p1_prev_word[6:0];
    wire [6:0] p1_prev1 = p1_prev_word[13:7];
    wire [6:0] p1_prev2 = p1_prev_word[20:14];

    wire [6:0] p1_v0 = (p1_prev0 >= c1_h0) ? p1_prev0 : c1_h0;
    wire [6:0] p1_v1 = (p1_prev1 >= c1_h1) ? p1_prev1 : c1_h1;
    wire [6:0] p1_v2 = (p1_prev2 >= c1_h2) ? p1_prev2 : c1_h2;

    assign p1_milestone = p1_milestone_q;

    wire [6:0] p2_prev0 = p2_half_sr[0][6:0];
    wire [6:0] p2_prev1 = p2_half_sr[0][13:7];
    wire [6:0] p2_prev2 = p2_half_sr[0][20:14];

    wire [6:0] p2_v0 = (p2_prev0 >= hmax_r0) ? p2_prev0 : hmax_r0;
    wire [6:0] p2_v1 = (p2_prev1 >= hmax_r1) ? p2_prev1 : hmax_r1;
    wire [6:0] p2_v2 = (p2_prev2 >= hmax_r2) ? p2_prev2 : hmax_r2;

    assign p2_valid = s2_c2_valid && s2_c2_r_odd;
    assign p2_data  = {p2_v2, p2_v1, p2_v0};

    // Pure-FF ICG shift enable for Stage-1A c2_psum_a/b (ZERO MUX on [0..1]!)
    wire c2_psum_shift = s1_c2_valid && (
                         (s1_c2_op == OP_C2_KR0) ||
                         (s1_c2_op == OP_C2_KR1) ||
                         ((s1_c2_op == OP_C2_KR2) && (s1_c2_r == 3'd5)));

    integer ch;
    always @(posedge clk) begin
        // 1. Conv2 partial sum 3-stage pure shift register (Stage-1A, 360b)
        if (c2_psum_shift) begin
            for (ch = 0; ch < 3; ch = ch + 1) begin
                c2_psum_a[0][ch] <= c2_psum_a[1][ch];
                c2_psum_a[1][ch] <= c2_psum_a[2][ch];
                c2_psum_b[0][ch] <= c2_psum_b[1][ch];
                c2_psum_b[1][ch] <= c2_psum_b[2][ch];
            end
            c2_psum_a[2][0] <= sum_a0;
            c2_psum_a[2][1] <= sum_a1;
            c2_psum_a[2][2] <= sum_a2;
            c2_psum_b[2][0] <= sum_b0;
            c2_psum_b[2][1] <= sum_b1;
            c2_psum_b[2][2] <= sum_b2;
        end

        // 2. Pool1 half-row direct-write buffer + Pool1->Conv2 row buffer (Stage-1B)
        if (s2_c1_valid) begin
            if (!s2_c1_odd_row) begin
                p1_half_buf[s2_c1_pc] <= {c1_h2, c1_h1, c1_h0};
            end else begin
                p1_row_buf[s2_c1_pc]  <= {p1_v2, p1_v1, p1_v0};
            end
        end

        // 3. Pool2 half-row 3-stage shift register (Stage-1B)
        if (s2_c2_valid) begin
            p2_half_sr[0] <= p2_half_sr[1];
            p2_half_sr[1] <= p2_half_sr[2];
            p2_half_sr[2] <= {hmax_r2, hmax_r1, hmax_r0};
        end
    end

    // Deduplicated 3:1 Conv2 activation read MUXes (replicated s0_c2_k_a/b!)
    reg [20:0] col_mid;
    reg [41:0] col_a_lo;
    reg [41:0] col_b_hi;

    always @(*) begin
        case (s0_c2_k_a)
            2'd0:    begin col_mid = p1_row_buf[2];  col_a_lo = {p1_row_buf[1], p1_row_buf[0]}; end
            2'd1:    begin col_mid = p1_row_buf[6];  col_a_lo = {p1_row_buf[5], p1_row_buf[4]}; end
            default: begin col_mid = p1_row_buf[10]; col_a_lo = {p1_row_buf[9], p1_row_buf[8]}; end
        endcase
    end

    always @(*) begin
        case (s0_c2_k_b)
            2'd0:    col_b_hi = {p1_row_buf[4],  p1_row_buf[3]};
            2'd1:    col_b_hi = {p1_row_buf[8],  p1_row_buf[7]};
            default: col_b_hi = {p1_row_buf[12], p1_row_buf[11]};
        endcase
    end

    assign c2_in_a_flat = {col_mid, col_a_lo};
    assign c2_in_b_flat = {col_b_hi, col_mid};
endmodule
