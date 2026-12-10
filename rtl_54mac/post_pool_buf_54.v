// =============================================================================
// Module : post_pool_buf_54 (v3A — Restored 21b hmax_r Cut + Compact 2-In Add)
// Role   : High-frequency 2-stage post-processing & inter-layer buffers:
//   - Stage-1A (~3.4 ns): 6 x 2-input 20-bit adders + pure 3-stage shift
//                         c2_psum_sr + 6 x Quant/ReLU + 3 x hmax(A,B) ->
//                         21b plain DQ hmax_r cut (eliminates +7k um2 of v2's
//                         u_post upsizing bloat at 7.0/6.5/6.0 ns!).
//   - Stage-1B (~2.1 ns): Independent Pool1 (p1_half_sr + p1_row_buf) AND
//                         Pool2 (p2_half_sr + fixed-position 9-slot banked
//                         pool2_buf) -> 0 conflict on C1_SKIP + C2_MAC!
// =============================================================================
module post_pool_buf_54 (
    input  wire        clk,
    input  wire        rst_n,

    // From mac_core_54 (Stage-1A inputs)
    input  wire        s1_c1_valid,
    input  wire        s1_c1_skip,
    input  wire        s1_c1_odd_row,
    input  wire [3:0]  s1_c1_pc,
    input  wire        s1_c2_valid,
    input  wire [1:0]  s1_c2_op,
    input  wire [2:0]  s1_c2_r,

    input  wire signed [18:0] pipe_a0,
    input  wire signed [18:0] pipe_a1,
    input  wire signed [18:0] pipe_a2,
    input  wire signed [18:0] pipe_b0,
    input  wire signed [18:0] pipe_b1,
    input  wire signed [18:0] pipe_b2,

    // Hardwired biases from param_regfile_54
    input  wire [23:0] b_conv1_flat,
    input  wire [23:0] b_conv2_flat,
    input  wire [20:0] bias_only_c1_flat,

    // Replicated pure-FF Stage-0 Conv2 column-pair read selectors (0,1,2)
    input  wire [1:0]  s0_c2_k_a,
    input  wire [1:0]  s0_c2_k_b,

    // Conv2 9-element activation outputs to mac_core_54
    output wire [62:0] c2_in_a_flat,
    output wire [62:0] c2_in_b_flat,

    // Milestone pulse to ctrl_fsm_54 (odd-row pc=4,8,12 commit)
    output wire        p1_milestone,

    // Concurrent even/odd banked FC feature readout
    input  wire [4:0]  fc_k_rd,
    output wire [6:0]  fc_feat0,
    output wire [6:0]  fc_feat1
);
    localparam [1:0] OP_NOP    = 2'd0,
                     OP_C2_KR0 = 2'd1,
                     OP_C2_KR1 = 2'd2,
                     OP_C2_KR2 = 2'd3;

    // Inter-layer storage (ALL NO async reset -> compact DQ/EDFF!)
    reg signed [19:0] c2_psum_a [0:2][0:2];  // 360b pure 3-stage shift
    reg signed [19:0] c2_psum_b [0:2][0:2];
    reg [20:0]        p1_half_sr [0:12];     // 273b pure 13-stage shift
    reg [20:0]        p1_row_buf [0:12];     // 273b indexed write, 3:1 read
    reg [20:0]        p2_half_sr [0:2];      //  63b pure 3-stage shift
    reg [6:0]         pool2_buf  [0:26];     // 189b 9-slot direct write, banked read

    // Stage-1A -> Stage-1B cut registers (plain DQ: NO async reset, NO enable!)
    reg [6:0] hmax_r0, hmax_r1, hmax_r2;
    reg       s2_c1_skip;
    reg       s2_c1_odd_row;
    reg [3:0] s2_c1_pc;
    reg [2:0] s2_c2_r;

    // Only 6 async-reset flip-flops in entire module!
    reg       s2_c1_valid;
    reg       s2_c2_valid;
    reg [3:0] p2_wr_slot;  // 0..8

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
    // Stage-1A (~3.4 ns): 6 x 2-Input 20b Add + Quant/ReLU + Horizontal Max
    // =========================================================================
    wire signed [19:0] b1_e0 = {{9{b1_0[7]}},  b1_0, 3'b000};
    wire signed [19:0] b1_e1 = {{9{b1_1[7]}},  b1_1, 3'b000};
    wire signed [19:0] b1_e2 = {{9{b1_2[7]}},  b1_2, 3'b000};

    wire signed [19:0] b2_e0 = {{10{b2_0[7]}}, b2_0, 2'b00};
    wire signed [19:0] b2_e1 = {{10{b2_1[7]}}, b2_1, 2'b00};
    wire signed [19:0] b2_e2 = {{10{b2_2[7]}}, b2_2, 2'b00};

    wire use_psum = s1_c2_valid && (s1_c2_op != OP_C2_KR0);
    wire use_b2   = s1_c2_valid && (s1_c2_op == OP_C2_KR0);

    wire signed [19:0] base_a0 = use_psum ? c2_psum_a[0][0] : (use_b2 ? b2_e0 : b1_e0);
    wire signed [19:0] base_a1 = use_psum ? c2_psum_a[0][1] : (use_b2 ? b2_e1 : b1_e1);
    wire signed [19:0] base_a2 = use_psum ? c2_psum_a[0][2] : (use_b2 ? b2_e2 : b1_e2);

    wire signed [19:0] base_b0 = use_psum ? c2_psum_b[0][0] : (use_b2 ? b2_e0 : b1_e0);
    wire signed [19:0] base_b1 = use_psum ? c2_psum_b[0][1] : (use_b2 ? b2_e1 : b1_e1);
    wire signed [19:0] base_b2 = use_psum ? c2_psum_b[0][2] : (use_b2 ? b2_e2 : b1_e2);

    // Compact 2-input 20-bit signed adders
    wire signed [19:0] sum_a0 = {pipe_a0[18], pipe_a0} + base_a0;
    wire signed [19:0] sum_a1 = {pipe_a1[18], pipe_a1} + base_a1;
    wire signed [19:0] sum_a2 = {pipe_a2[18], pipe_a2} + base_a2;

    wire signed [19:0] sum_b0 = {pipe_b0[18], pipe_b0} + base_b0;
    wire signed [19:0] sum_b1 = {pipe_b1[18], pipe_b1} + base_b1;
    wire signed [19:0] sum_b2 = {pipe_b2[18], pipe_b2} + base_b2;

    // 1-line Quant + ReLU
    wire [6:0] qa0 = sum_a0[19] ? 7'd0 : ((|sum_a0[18:15]) ? 7'd127 : sum_a0[14:8]);
    wire [6:0] qa1 = sum_a1[19] ? 7'd0 : ((|sum_a1[18:15]) ? 7'd127 : sum_a1[14:8]);
    wire [6:0] qa2 = sum_a2[19] ? 7'd0 : ((|sum_a2[18:15]) ? 7'd127 : sum_a2[14:8]);

    wire [6:0] qb0 = sum_b0[19] ? 7'd0 : ((|sum_b0[18:15]) ? 7'd127 : sum_b0[14:8]);
    wire [6:0] qb1 = sum_b1[19] ? 7'd0 : ((|sum_b1[18:15]) ? 7'd127 : sum_b1[14:8]);
    wire [6:0] qb2 = sum_b2[19] ? 7'd0 : ((|sum_b2[18:15]) ? 7'd127 : sum_b2[14:8]);

    // Horizontal 2x1 Max
    wire [6:0] hmax0 = (qa0 >= qb0) ? qa0 : qb0;
    wire [6:0] hmax1 = (qa1 >= qb1) ? qa1 : qb1;
    wire [6:0] hmax2 = (qa2 >= qb2) ? qa2 : qb2;

    // Unconditional Stage-1A -> Stage-1B cut registers (plain DQ!)
    always @(posedge clk) begin
        hmax_r0       <= hmax0;
        hmax_r1       <= hmax1;
        hmax_r2       <= hmax2;
        s2_c1_skip    <= s1_c1_skip;
        s2_c1_odd_row <= s1_c1_odd_row;
        s2_c1_pc      <= s1_c1_pc;
        s2_c2_r       <= s1_c2_r;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_c1_valid <= 1'b0;
            s2_c2_valid <= 1'b0;
        end else begin
            s2_c1_valid <= s1_c1_valid;
            s2_c2_valid <= s1_c2_valid && (s1_c2_op == OP_C2_KR2);
        end
    end

    // =========================================================================
    // Stage-1B (~2.1 ns): Independent Pool1 & Pool2 Vertical Max + Writebacks
    // =========================================================================
    wire [6:0] c1_h0 = s2_c1_skip ? bz0 : hmax_r0;
    wire [6:0] c1_h1 = s2_c1_skip ? bz1 : hmax_r1;
    wire [6:0] c1_h2 = s2_c1_skip ? bz2 : hmax_r2;

    wire [6:0] p1_prev0 = p1_half_sr[0][6:0];
    wire [6:0] p1_prev1 = p1_half_sr[0][13:7];
    wire [6:0] p1_prev2 = p1_half_sr[0][20:14];

    wire [6:0] p1_v0 = (p1_prev0 >= c1_h0) ? p1_prev0 : c1_h0;
    wire [6:0] p1_v1 = (p1_prev1 >= c1_h1) ? p1_prev1 : c1_h1;
    wire [6:0] p1_v2 = (p1_prev2 >= c1_h2) ? p1_prev2 : c1_h2;

    assign p1_milestone = s2_c1_valid && s2_c1_odd_row &&
                          ((s2_c1_pc == 4'd4) || (s2_c1_pc == 4'd8) || (s2_c1_pc == 4'd12));

    wire [6:0] p2_prev0 = p2_half_sr[0][6:0];
    wire [6:0] p2_prev1 = p2_half_sr[0][13:7];
    wire [6:0] p2_prev2 = p2_half_sr[0][20:14];

    wire [6:0] p2_v0 = (p2_prev0 >= hmax_r0) ? p2_prev0 : hmax_r0;
    wire [6:0] p2_v1 = (p2_prev1 >= hmax_r1) ? p2_prev1 : hmax_r1;
    wire [6:0] p2_v2 = (p2_prev2 >= hmax_r2) ? p2_prev2 : hmax_r2;

    wire p2_wr_en = s2_c2_valid && s2_c2_r[0];

    // Data storage sequential updates (NO async reset!)
    integer i, ch;
    always @(posedge clk) begin
        // 1. Conv2 partial sum 3-stage shift register (Stage-1A)
        if (s1_c2_valid && ((s1_c2_op == OP_C2_KR0) || (s1_c2_op == OP_C2_KR1))) begin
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
        end else if (s1_c2_valid && (s1_c2_op == OP_C2_KR2) && (s1_c2_r == 3'd5)) begin
            for (ch = 0; ch < 3; ch = ch + 1) begin
                c2_psum_a[0][ch] <= c2_psum_a[1][ch];
                c2_psum_a[1][ch] <= c2_psum_a[2][ch];
                c2_psum_b[0][ch] <= c2_psum_b[1][ch];
                c2_psum_b[1][ch] <= c2_psum_b[2][ch];
            end
        end

        // 2. Pool1 half-row pure shift register + Pool1->Conv2 row buffer (Stage-1B)
        if (s2_c1_valid) begin
            for (i = 0; i < 12; i = i + 1) begin
                p1_half_sr[i] <= p1_half_sr[i + 1];
            end
            p1_half_sr[12] <= {c1_h2, c1_h1, c1_h0};
            if (s2_c1_odd_row) begin
                p1_row_buf[s2_c1_pc] <= {p1_v2, p1_v1, p1_v0};
            end
        end

        // 3. Pool2 half-row 3-stage shift register (Stage-1B)
        if (s2_c2_valid) begin
            p2_half_sr[0] <= p2_half_sr[1];
            p2_half_sr[1] <= p2_half_sr[2];
            p2_half_sr[2] <= {hmax_r2, hmax_r1, hmax_r0};
        end

        // 4. Fixed-position 9-slot direct write to pool2_buf (Stage-1B)
        if (p2_wr_en) begin
            case (p2_wr_slot)
                4'd0:    begin pool2_buf[0]  <= p2_v0; pool2_buf[1]  <= p2_v1; pool2_buf[2]  <= p2_v2; end
                4'd1:    begin pool2_buf[3]  <= p2_v0; pool2_buf[4]  <= p2_v1; pool2_buf[5]  <= p2_v2; end
                4'd2:    begin pool2_buf[6]  <= p2_v0; pool2_buf[7]  <= p2_v1; pool2_buf[8]  <= p2_v2; end
                4'd3:    begin pool2_buf[9]  <= p2_v0; pool2_buf[10] <= p2_v1; pool2_buf[11] <= p2_v2; end
                4'd4:    begin pool2_buf[12] <= p2_v0; pool2_buf[13] <= p2_v1; pool2_buf[14] <= p2_v2; end
                4'd5:    begin pool2_buf[15] <= p2_v0; pool2_buf[16] <= p2_v1; pool2_buf[17] <= p2_v2; end
                4'd6:    begin pool2_buf[18] <= p2_v0; pool2_buf[19] <= p2_v1; pool2_buf[20] <= p2_v2; end
                4'd7:    begin pool2_buf[21] <= p2_v0; pool2_buf[22] <= p2_v1; pool2_buf[23] <= p2_v2; end
                default: begin pool2_buf[24] <= p2_v0; pool2_buf[25] <= p2_v1; pool2_buf[26] <= p2_v2; end
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p2_wr_slot <= 4'd0;
        end else if (p2_wr_en) begin
            if (p2_wr_slot == 4'd8)
                p2_wr_slot <= 4'd0;
            else
                p2_wr_slot <= p2_wr_slot + 4'd1;
        end
    end

    // Deduplicated 3:1 Conv2 activation read MUXes (shared middle column [2/6/10]!)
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

    // Compact Even/Odd Banked FC Readout (14:1 + 13:1 -> half area of 2x27:1!)
    wire [3:0] even_idx = fc_k_rd[0] ? (fc_k_rd[4:1] + 4'd1) : fc_k_rd[4:1];
    wire [3:0] odd_idx  = fc_k_rd[4:1];

    reg [6:0] even_val;
    reg [6:0] odd_val;

    always @(*) begin
        case (even_idx)
            4'd0:    even_val = pool2_buf[0];
            4'd1:    even_val = pool2_buf[2];
            4'd2:    even_val = pool2_buf[4];
            4'd3:    even_val = pool2_buf[6];
            4'd4:    even_val = pool2_buf[8];
            4'd5:    even_val = pool2_buf[10];
            4'd6:    even_val = pool2_buf[12];
            4'd7:    even_val = pool2_buf[14];
            4'd8:    even_val = pool2_buf[16];
            4'd9:    even_val = pool2_buf[18];
            4'd10:   even_val = pool2_buf[20];
            4'd11:   even_val = pool2_buf[22];
            4'd12:   even_val = pool2_buf[24];
            default: even_val = pool2_buf[26];
        endcase
    end

    always @(*) begin
        case (odd_idx)
            4'd0:    odd_val = pool2_buf[1];
            4'd1:    odd_val = pool2_buf[3];
            4'd2:    odd_val = pool2_buf[5];
            4'd3:    odd_val = pool2_buf[7];
            4'd4:    odd_val = pool2_buf[9];
            4'd5:    odd_val = pool2_buf[11];
            4'd6:    odd_val = pool2_buf[13];
            4'd7:    odd_val = pool2_buf[15];
            4'd8:    odd_val = pool2_buf[17];
            4'd9:    odd_val = pool2_buf[19];
            4'd10:   odd_val = pool2_buf[21];
            4'd11:   odd_val = pool2_buf[23];
            default: odd_val = pool2_buf[25];
        endcase
    end

    assign fc_feat0 = fc_k_rd[0] ? odd_val : even_val;
    assign fc_feat1 = (fc_k_rd == 5'd26) ? pool2_buf[0] : (fc_k_rd[0] ? even_val : odd_val);
endmodule
