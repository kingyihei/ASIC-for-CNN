// =============================================================================
// Module : mac_core_54 (v3A — 2-Stage Retimed 54-MAC Fused 9-Term SOP Core)
// Role   : Pure Convolution 54-MAC (2 Engines x 3 Output Channels x 9-MAC)
//          with 2-stage output PipeReg (pipe_*_d1 -> pipe_*) designed for
//          surgical DC adaptive retiming (compile_ultra -retime)!
// v3A PPA:
//   - Under DC `compile_ultra -retime` (with dont_retime locked on all other
//     registers in cnn_top), DC moves pipe_*_d1 backward right into the exact
//     minimum-DFF middle of all 6 fused 9-term Wallace/Dadda CSA trees!
//   - Splits the 6.66 ns single-cycle Stage-0 into two balanced ~3.3 ns stages
//     (Stage-0A & Stage-0B), allowing all 54 multipliers to drop back to
//     minimum-area V0P4 cells and tiny ripple CPAs even at 6.5 / 6.0 ns!
//   - Cycle-count impact: ZERO (Direction A overlap absorbs +1 pipe cycle!).
// =============================================================================
module mac_core_54 (
    input  wire        clk,
    input  wire        rst_n,

    // Replicated pure-FF Stage-0 activation selectors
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

    // Shared 3-channel weights (one-hot 4:1 MUXed in param_regfile_54)
    input  wire [71:0] w9_co0,
    input  wire [71:0] w9_co1,
    input  wire [71:0] w9_co2,

    // Stage-1A registered control outputs (delayed 2 cycles: s0 -> s0b -> s1)
    output reg         s1_c1_valid,
    output reg         s1_c1_skip,
    output reg         s1_c1_odd_row,
    output reg  [3:0]  s1_c1_pc,
    output reg         s1_c2_valid,
    output reg  [1:0]  s1_c2_op,
    output reg  [2:0]  s1_c2_r,

    // 114-bit 2-stage retimed fused dot-product outputs (plain DQ: NO rst, NO en!)
    output reg  signed [18:0] pipe_a0,
    output reg  signed [18:0] pipe_a1,
    output reg  signed [18:0] pipe_a2,
    output reg  signed [18:0] pipe_b0,
    output reg  signed [18:0] pipe_b1,
    output reg  signed [18:0] pipe_b2
);
    wire [62:0] act_a = s0_is_c2_a ? c2_in_a_flat : c1_in_a_flat;
    wire [62:0] act_b = s0_is_c2_b ? c2_in_b_flat : c1_in_b_flat;

    wire signed [18:0] a0_w, a1_w, a2_w;
    wire signed [18:0] b0_w, b1_w, b2_w;

    // Engine A: 3 output channels x 9 MACs = 27 MACs (3 fused CSA SOP trees)
    mac9_s0_54 u_eng_a_co0 (.act_flat(act_a), .w_flat(w9_co0), .dot9(a0_w));
    mac9_s0_54 u_eng_a_co1 (.act_flat(act_a), .w_flat(w9_co1), .dot9(a1_w));
    mac9_s0_54 u_eng_a_co2 (.act_flat(act_a), .w_flat(w9_co2), .dot9(a2_w));

    // Engine B: 3 output channels x 9 MACs = 27 MACs (3 fused CSA SOP trees)
    mac9_s0_54 u_eng_b_co0 (.act_flat(act_b), .w_flat(w9_co0), .dot9(b0_w));
    mac9_s0_54 u_eng_b_co1 (.act_flat(act_b), .w_flat(w9_co1), .dot9(b1_w));
    mac9_s0_54 u_eng_b_co2 (.act_flat(act_b), .w_flat(w9_co2), .dot9(b2_w));

    // Stage-0A -> Stage-0B intermediate datapath registers (target of DC -retime!)
    reg signed [18:0] pipe_a0_d1, pipe_a1_d1, pipe_a2_d1;
    reg signed [18:0] pipe_b0_d1, pipe_b1_d1, pipe_b2_d1;

    // Stage-0A -> Stage-0B control metadata pipeline (locked with dont_retime)
    reg       s0b_c1_valid, s0b_c1_skip, s0b_c1_odd_row;
    reg [3:0] s0b_c1_pc;
    reg       s0b_c2_valid;
    reg [1:0] s0b_c2_op;
    reg [2:0] s0b_c2_r;

    // Unconditional plain DQ datapath pipeline (2 consecutive stages for retiming!)
    always @(posedge clk) begin
        pipe_a0_d1 <= a0_w;
        pipe_a1_d1 <= a1_w;
        pipe_a2_d1 <= a2_w;
        pipe_b0_d1 <= b0_w;
        pipe_b1_d1 <= b1_w;
        pipe_b2_d1 <= b2_w;

        pipe_a0    <= pipe_a0_d1;
        pipe_a1    <= pipe_a1_d1;
        pipe_a2    <= pipe_a2_d1;
        pipe_b0    <= pipe_b0_d1;
        pipe_b1    <= pipe_b1_d1;
        pipe_b2    <= pipe_b2_d1;
    end

    // Unconditional plain DQ control payload pipeline (2 stages, locked from retime)
    always @(posedge clk) begin
        s0b_c1_skip    <= s0_c1_skip;
        s0b_c1_odd_row <= s0_c1_odd_row;
        s0b_c1_pc      <= s0_c1_pc;
        s0b_c2_op      <= s0_c2_op;
        s0b_c2_r       <= s0_c2_r;

        s1_c1_skip     <= s0b_c1_skip;
        s1_c1_odd_row  <= s0b_c1_odd_row;
        s1_c1_pc       <= s0b_c1_pc;
        s1_c2_op       <= s0b_c2_op;
        s1_c2_r        <= s0b_c2_r;
    end

    // Only 4 valid bits have async reset
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s0b_c1_valid <= 1'b0;
            s0b_c2_valid <= 1'b0;
            s1_c1_valid  <= 1'b0;
            s1_c2_valid  <= 1'b0;
        end else begin
            s0b_c1_valid <= s0_c1_valid;
            s0b_c2_valid <= s0_c2_valid;
            s1_c1_valid  <= s0b_c1_valid;
            s1_c2_valid  <= s0b_c2_valid;
        end
    end
endmodule
