// =============================================================================
// Module : input_linebuf_sr (v6 — Pure-FF Lookahead Zero-Skip)
// Role   : Pure 30-stage x 14-bit (420-bit) shift-register line buffer +
//          30-bit companion pair_nz shift register (ZERO write decoder,
//          ZERO read MUX, ZERO async reset, ICG-friendly single enable!).
// v6 PPA : Accepts pre-registered in_pair_nz from cnn_top's input skid buffer
//          so next_win_all_zero is a pure 6-FF NOR (~0.6 ns vs external 2.0 ns!).
// =============================================================================
module input_linebuf_sr (
    input  wire        clk,
    input  wire        lb_shift,          // Image valid handshake
    input  wire [6:0]  pix_lo,            // m_data[7:1]  (7-bit unsigned)
    input  wire [6:0]  pix_hi,            // m_data[15:9] (7-bit unsigned)
    input  wire        in_pair_nz,        // Pre-registered (|pix_lo)|(|pix_hi)

    // Lookahead all-zero check for the 3x4 window formed AFTER this cycle's shift
    output wire        next_win_all_zero,

    // Hardwired 3x3 activation windows for Engine A (left) and Engine B (right)
    output wire [62:0] c1_in_a_flat,
    output wire [62:0] c1_in_b_flat
);
    // 30 stages x 14 bits = 420 bits + 30-bit pair_nz (ALL NO async reset!)
    reg [13:0] lb_sr   [0:29];
    reg [29:0] pair_nz;

    // Lookahead all-zero for window taps {0,1,14,15,28,29} AFTER shifting by 1:
    // equals {in_pair_nz, pair_nz[0], pair_nz[13], pair_nz[14], pair_nz[27], pair_nz[28]}
    assign next_win_all_zero = !(in_pair_nz | pair_nz[0] | pair_nz[13] |
                                 pair_nz[14] | pair_nz[27] | pair_nz[28]);

    integer i;
    always @(posedge clk) begin
        if (lb_shift) begin
            lb_sr[0]   <= {pix_hi, pix_lo};
            pair_nz[0] <= in_pair_nz;
            for (i = 1; i < 30; i = i + 1) begin
                lb_sr[i]   <= lb_sr[i - 1];
                pair_nz[i] <= pair_nz[i - 1];
            end
        end
    end

    // Hardwired 3x4 window pixels (row0=r-2, row1=r-1, row2=r)
    wire [6:0] r0_c0 = lb_sr[29][6:0];
    wire [6:0] r0_c1 = lb_sr[29][13:7];
    wire [6:0] r0_c2 = lb_sr[28][6:0];
    wire [6:0] r0_c3 = lb_sr[28][13:7];

    wire [6:0] r1_c0 = lb_sr[15][6:0];
    wire [6:0] r1_c1 = lb_sr[15][13:7];
    wire [6:0] r1_c2 = lb_sr[14][6:0];
    wire [6:0] r1_c3 = lb_sr[14][13:7];

    wire [6:0] r2_c0 = lb_sr[1][6:0];
    wire [6:0] r2_c1 = lb_sr[1][13:7];
    wire [6:0] r2_c2 = lb_sr[0][6:0];
    wire [6:0] r2_c3 = lb_sr[0][13:7];

    // Engine A: left 3x3 (cols 0,1,2); Engine B: right 3x3 (cols 1,2,3)
    assign c1_in_a_flat = {r2_c2, r2_c1, r2_c0, r1_c2, r1_c1, r1_c0, r0_c2, r0_c1, r0_c0};
    assign c1_in_b_flat = {r2_c3, r2_c2, r2_c1, r1_c3, r1_c2, r1_c1, r0_c3, r0_c2, r0_c1};
endmodule
