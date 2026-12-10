// =============================================================================
// Module : mac9_s0_54 (v7 — Symmetric 3+3+3 Split Partial-Sum 9-MAC Block)
// Role   : Splits 9-MAC dot product (7u x 8s) into THREE symmetric 3-product
//          partial sums for 153+ MHz (6.5 ns) SMIC 180 nm closure:
//            - s3_0 = p0 + p1 + p2 : 3 * [-16256, +16129]
//                                  = [-48768, +48387] -> exact 17b signed!
//            - s3_1 = p3 + p4 + p5 : exact 17b signed!
//            - s3_2 = p6 + p7 + p8 : exact 17b signed!
//          Eliminates the 5-product branch (s5_b, 20 PP rows -> 12 PP rows),
//          cutting Stage-0C routed delay by ~0.8 ns for only +96 net FFs
//          (+3.8k um2) across all 6 blocks while Stage-1A absorbs all 3 terms
//          + base into ONE balanced 4-input 20-bit CSA+CPA adder!
// =============================================================================
module mac9_s0_54 (
    input  wire [62:0]        act_flat,   // 9 x 7-bit unsigned activations [0..127]
    input  wire [71:0]        w_flat,     // 9 x 8-bit signed weights [-128..127]
    output wire signed [16:0] s3_0,       // Exact 17-bit signed sum of 3 products (0..2)
    output wire signed [16:0] s3_1,       // Exact 17-bit signed sum of 3 products (3..5)
    output wire signed [16:0] s3_2        // Exact 17-bit signed sum of 3 products (6..8)
);
    // Constant 0 MSB -> DC constant-propagates exact 7u x 8s inside fused CSA
    wire signed [7:0] a0 = $signed({1'b0, act_flat[ 6: 0]});
    wire signed [7:0] a1 = $signed({1'b0, act_flat[13: 7]});
    wire signed [7:0] a2 = $signed({1'b0, act_flat[20:14]});
    wire signed [7:0] a3 = $signed({1'b0, act_flat[27:21]});
    wire signed [7:0] a4 = $signed({1'b0, act_flat[34:28]});
    wire signed [7:0] a5 = $signed({1'b0, act_flat[41:35]});
    wire signed [7:0] a6 = $signed({1'b0, act_flat[48:42]});
    wire signed [7:0] a7 = $signed({1'b0, act_flat[55:49]});
    wire signed [7:0] a8 = $signed({1'b0, act_flat[62:56]});

    wire signed [7:0] w0 = $signed(w_flat[ 7: 0]);
    wire signed [7:0] w1 = $signed(w_flat[15: 8]);
    wire signed [7:0] w2 = $signed(w_flat[23:16]);
    wire signed [7:0] w3 = $signed(w_flat[31:24]);
    wire signed [7:0] w4 = $signed(w_flat[39:32]);
    wire signed [7:0] w5 = $signed(w_flat[47:40]);
    wire signed [7:0] w6 = $signed(w_flat[55:48]);
    wire signed [7:0] w7 = $signed(w_flat[63:56]);
    wire signed [7:0] w8 = $signed(w_flat[71:64]);

    assign s3_0 = (a0 * w0) + (a1 * w1) + (a2 * w2);
    assign s3_1 = (a3 * w3) + (a4 * w4) + (a5 * w5);
    assign s3_2 = (a6 * w6) + (a7 * w7) + (a8 * w8);
endmodule
