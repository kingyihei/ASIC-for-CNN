// =============================================================================
// Module : input_linebuf_sr
// Role   : Pure 30-stage x 14-bit (420-bit) shift-register line buffer +
//          30-bit companion pair_nz shift register (ZERO write decoder,
//          ZERO read MUX, ZERO async reset!).
// PPA    :
//   - Replaces rtl_18mac's 901-bit random-access 4-row ring buffer + 4x4 window
//     + 4x12:1 read MUXes (64.3k um2) with ~22k um2 pure shift registers
//     (saves >40k um2!).
//   - Constant hardwired taps {29,28} (row r-2), {15,14} (row r-1), {1,0} (row r)
//     directly feed Engine A (cols 0..2) and Engine B (cols 1..3) with 0 ns MUX!
//   - Lookahead next_win_all_zero uses 1 single 6-input NOR gate on incoming
//     pair_nz + existing pair_nz taps {0,13,14,27,28} so ctrl_fsm_54 registers
//     next cycle's C1_SKIP / C2_STEAL selectors cleanly on the same clock edge.
// =============================================================================
module input_linebuf_sr (
    input  wire        clk,
    input  wire        lb_shift,          // Image valid handshake
    input  wire [6:0]  pix_lo,            // in_data[7:1]  (7-bit unsigned)
    input  wire [6:0]  pix_hi,            // in_data[15:9] (7-bit unsigned)

    // Lookahead all-zero check for the 3x4 window formed AFTER this cycle's shift
    output wire        next_win_all_zero,

    // Hardwired 3x3 activation windows for Engine A (left) and Engine B (right)
    output wire [62:0] c1_in_a_flat,
    output wire [62:0] c1_in_b_flat
);
    // 30 stages x 14 bits = 420 bits + 30-bit pair_nz (ALL NO async reset!)
    reg [13:0] lb_sr   [0:29];
    reg [29:0] pair_nz;

    wire in_pair_nz = (|pix_lo) | (|pix_hi);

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
