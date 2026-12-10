// =============================================================================
// Module : mac_core_54_m1 (v7 — Stage-0M Pre-Reg + Stage-0C Symmetric 3+3+3 MAC)
// Role   : Pure Convolution 54-MAC (2 Engines x 3 Output Channels x 9-MAC)
//          with 2-stage decoupled pipeline for 153+ MHz (6.5 ns) SMIC 180 nm:
//            - Stage-0M (~2.8 ns routed): Captures cross-module Conv1/Conv2
//              activations (act_a_q[62:0], act_b_q[62:0]) and shared 3-channel
//              weights (w9_co0/1/2_q[71:0]) into 342 plain DQ FFs (0 hold!).
//            - Stage-0C (~5.5 ns routed): Runs all 6 x mac9_s0_54 (3+3+3 split)
//              strictly on local registered operands -> 306b plain DQ pipe_*!
//            - Also pre-registers replicated s1_use_psum_a/b and s1_use_b2_a/b
//              (4 plain DQ FFs, fanout 60 <= 64) to feed Stage-1A base MUXes
//              with zero decode delay!
// =============================================================================
module mac_core_54_m1 (
    input  wire        clk,
    input  wire        rst_n,

    // Replicated pure-FF Stage-0 activation selectors (0=Conv1, 1=Conv2)
    input  wire        s0_is_c2_a,
    input  wire        s0_is_c2_b,

    // Stage-0 control metadata
    input  wire        s0_c1_valid,
    input  wire        s0_c1_skip,
    input  wire        s0_c1_odd_row,
    input  wire [3:0]  s0_c1_pc,
    input  wire        s0_c2_valid,
    input  wire [1:0]  s0_c2_op,
    input  wire [2:0]  s0_c2_r,

    // Conv1 & Conv2 9-element activation inputs (63-bit each)
    input  wire [62:0] c1_in_a_flat,
    input  wire [62:0] c1_in_b_flat,
    input  wire [62:0] c2_in_a_flat,
    input  wire [62:0] c2_in_b_flat,

    // Shared 3-channel weights (one-hot 4:1 MUXed in param_regfile_m1)
    input  wire [71:0] w9_co0,
    input  wire [71:0] w9_co1,
    input  wire [71:0] w9_co2,

    // Stage-1A registered control outputs (2-cycle MAC pipeline: Stage-0M + Stage-0C)
    output reg         s1_c1_valid,
    output reg         s1_c1_skip,
    output reg         s1_c1_odd_row,
    output reg  [3:0]  s1_c1_pc,
    output reg         s1_c2_valid,
    output reg  [1:0]  s1_c2_op,
    output reg  [2:0]  s1_c2_r,
    output reg         s1_use_psum_a,
    output reg         s1_use_psum_b,
    output reg         s1_use_b2_a,
    output reg         s1_use_b2_b,

    // 306-bit symmetric 3+3+3 partial-sum outputs (plain DQ: NO rst, NO en!)
    output reg  signed [16:0] pipe_a0_s0,
    output reg  signed [16:0] pipe_a0_s1,
    output reg  signed [16:0] pipe_a0_s2,
    output reg  signed [16:0] pipe_a1_s0,
    output reg  signed [16:0] pipe_a1_s1,
    output reg  signed [16:0] pipe_a1_s2,
    output reg  signed [16:0] pipe_a2_s0,
    output reg  signed [16:0] pipe_a2_s1,
    output reg  signed [16:0] pipe_a2_s2,
    output reg  signed [16:0] pipe_b0_s0,
    output reg  signed [16:0] pipe_b0_s1,
    output reg  signed [16:0] pipe_b0_s2,
    output reg  signed [16:0] pipe_b1_s0,
    output reg  signed [16:0] pipe_b1_s1,
    output reg  signed [16:0] pipe_b1_s2,
    output reg  signed [16:0] pipe_b2_s0,
    output reg  signed [16:0] pipe_b2_s1,
    output reg  signed [16:0] pipe_b2_s2
);
    localparam [1:0] OP_C2_KR0 = 2'd1;

    // -------------------------------------------------------------------------
    // Stage-0M: Operand MUX capture (342b plain DQ + 11b ctrl DQ + 2b valid DR)
    // -------------------------------------------------------------------------
    wire [62:0] act_a_w = s0_is_c2_a ? c2_in_a_flat : c1_in_a_flat;
    wire [62:0] act_b_w = s0_is_c2_b ? c2_in_b_flat : c1_in_b_flat;

    reg [62:0] act_a_q, act_b_q;
    reg [71:0] w9_co0_q, w9_co1_q, w9_co2_q;
    reg        m0_c1_valid, m0_c2_valid;
    reg        m0_c1_skip, m0_c1_odd_row;
    reg [3:0]  m0_c1_pc;
    reg [1:0]  m0_c2_op;
    reg [2:0]  m0_c2_r;

    // -------------------------------------------------------------------------
    // Stage-0C: 54-MAC Symmetric 3+3+3 split purely on local registered operands!
    // -------------------------------------------------------------------------
    wire signed [16:0] a0_s0_w, a0_s1_w, a0_s2_w;
    wire signed [16:0] a1_s0_w, a1_s1_w, a1_s2_w;
    wire signed [16:0] a2_s0_w, a2_s1_w, a2_s2_w;
    wire signed [16:0] b0_s0_w, b0_s1_w, b0_s2_w;
    wire signed [16:0] b1_s0_w, b1_s1_w, b1_s2_w;
    wire signed [16:0] b2_s0_w, b2_s1_w, b2_s2_w;

    // Engine A: 3 output channels x (3+3+3 MAC) = 27 MACs
    mac9_s0_54 u_eng_a_co0 (.act_flat(act_a_q), .w_flat(w9_co0_q), .s3_0(a0_s0_w), .s3_1(a0_s1_w), .s3_2(a0_s2_w));
    mac9_s0_54 u_eng_a_co1 (.act_flat(act_a_q), .w_flat(w9_co1_q), .s3_0(a1_s0_w), .s3_1(a1_s1_w), .s3_2(a1_s2_w));
    mac9_s0_54 u_eng_a_co2 (.act_flat(act_a_q), .w_flat(w9_co2_q), .s3_0(a2_s0_w), .s3_1(a2_s1_w), .s3_2(a2_s2_w));

    // Engine B: 3 output channels x (3+3+3 MAC) = 27 MACs
    mac9_s0_54 u_eng_b_co0 (.act_flat(act_b_q), .w_flat(w9_co0_q), .s3_0(b0_s0_w), .s3_1(b0_s1_w), .s3_2(b0_s2_w));
    mac9_s0_54 u_eng_b_co1 (.act_flat(act_b_q), .w_flat(w9_co1_q), .s3_0(b1_s0_w), .s3_1(b1_s1_w), .s3_2(b1_s2_w));
    mac9_s0_54 u_eng_b_co2 (.act_flat(act_b_q), .w_flat(w9_co2_q), .s3_0(b2_s0_w), .s3_1(b2_s1_w), .s3_2(b2_s2_w));

    wire m0_use_psum = m0_c2_valid && (m0_c2_op != OP_C2_KR0);
    wire m0_use_b2   = m0_c2_valid && (m0_c2_op == OP_C2_KR0);

    // Unconditional plain DQ Stage-0M & Stage-0C datapath & metadata (NO rst, NO en)
    always @(posedge clk) begin
        // Stage-0M operand & control capture
        act_a_q       <= act_a_w;
        act_b_q       <= act_b_w;
        w9_co0_q      <= w9_co0;
        w9_co1_q      <= w9_co1;
        w9_co2_q      <= w9_co2;
        m0_c1_skip    <= s0_c1_skip;
        m0_c1_odd_row <= s0_c1_odd_row;
        m0_c1_pc      <= s0_c1_pc;
        m0_c2_op      <= s0_c2_op;
        m0_c2_r       <= s0_c2_r;

        // Stage-0C split partial-sum & control capture
        pipe_a0_s0    <= a0_s0_w;
        pipe_a0_s1    <= a0_s1_w;
        pipe_a0_s2    <= a0_s2_w;
        pipe_a1_s0    <= a1_s0_w;
        pipe_a1_s1    <= a1_s1_w;
        pipe_a1_s2    <= a1_s2_w;
        pipe_a2_s0    <= a2_s0_w;
        pipe_a2_s1    <= a2_s1_w;
        pipe_a2_s2    <= a2_s2_w;
        pipe_b0_s0    <= b0_s0_w;
        pipe_b0_s1    <= b0_s1_w;
        pipe_b0_s2    <= b0_s2_w;
        pipe_b1_s0    <= b1_s0_w;
        pipe_b1_s1    <= b1_s1_w;
        pipe_b1_s2    <= b1_s2_w;
        pipe_b2_s0    <= b2_s0_w;
        pipe_b2_s1    <= b2_s1_w;
        pipe_b2_s2    <= b2_s2_w;
        s1_c1_skip    <= m0_c1_skip;
        s1_c1_odd_row <= m0_c1_odd_row;
        s1_c1_pc      <= m0_c1_pc;
        s1_c2_op      <= m0_c2_op;
        s1_c2_r       <= m0_c2_r;
        s1_use_psum_a <= m0_use_psum;
        s1_use_psum_b <= m0_use_psum;
        s1_use_b2_a   <= m0_use_b2;
        s1_use_b2_b   <= m0_use_b2;
    end

    // Minimal 4-bit async-reset valid pipeline
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m0_c1_valid <= 1'b0;
            m0_c2_valid <= 1'b0;
            s1_c1_valid <= 1'b0;
            s1_c2_valid <= 1'b0;
        end else begin
            m0_c1_valid <= s0_c1_valid;
            m0_c2_valid <= s0_c2_valid;
            s1_c1_valid <= m0_c1_valid;
            s1_c2_valid <= m0_c2_valid;
        end
    end
endmodule
