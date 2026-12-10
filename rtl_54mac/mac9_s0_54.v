// =============================================================================
// Module : mac9_s0_54 (v2 — True DesignWare Fused 9-Term Sum-of-Products CSA)
// Role   : Single 9-MAC Stage-0 building block (7u x 8s -> 19-bit signed dot9).
// v2 PPA :
//   - Removed v1's p_full[14:0] bit-slice & manual sign-extension barriers that
//     blocked Synopsys DC DesignWare CSA tree fusion!
//   - Single unbroken 9-term signed sum-of-products expression lets DC
//     compile_ultra merge all 9 (7u x 8s) Booth partial-product arrays into ONE
//     unified Wallace/Dadda CSA tree + ONLY 1 final 19-bit CPA per group
//     (eliminating 60 CPAs across 54 MACs vs v1's 66 CPAs -> -30k~40k um2!).
//   - Exact range: 9 * [127*(-128), 127*127] = [-146304, +145161], strictly
//     within signed 19-bit [-262144, +262143] with ZERO overflow!
// =============================================================================
module mac9_s0_54 (
    input  wire [62:0]        act_flat,   // 9 x 7-bit unsigned activations [0..127]
    input  wire [71:0]        w_flat,     // 9 x 8-bit signed weights [-128..127]
    output wire signed [18:0] dot9        // Exact 19-bit signed sum of 9 products
);
    // Constant 0 MSB -> DC constant-propagates exact 7u x 8s inside fused SOP CSA!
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

    // Unbroken 9-term context-determined 19-bit signed SOP for full DW CSA merging
    assign dot9 = (a0 * w0) + (a1 * w1) + (a2 * w2)
                + (a3 * w3) + (a4 * w4) + (a5 * w5)
                + (a6 * w6) + (a7 * w7) + (a8 * w8);
endmodule
