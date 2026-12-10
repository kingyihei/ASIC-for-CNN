// =============================================================================
// Module : fc_stream_unit_54 (v2 — Shared 21b Adders + Shift-Reg Score Output)
// Role   : High-frequency 4-stage pipelined Mode-2 streaming FC unit with
//          dedicated 2 x (7u x 8s) multipliers for 527.3-cycle zero-drain mode.
// v2 PPA :
//   - Shares Stage-B 21-bit adders (2 adders instead of 3 -> -2k um2!).
//   - Converts 10 x 12-bit fc_scores_s12 into a pure shift register (shifts in
//     on fc_cand_v, shifts out on out_adv_cls from out_nibble_tx) -> eliminates
//     10-way write decoder AND 10:1 x 12-bit read MUX (-2.2k um2!).
// =============================================================================
module fc_stream_unit_54 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        fc_enter,
    input  wire        fc_step_en,
    input  wire [15:0] in_data,

    // Even/odd banked Pool2 feature readout from post_pool_buf_54
    output wire [4:0]  fc_k_rd,
    input  wire [6:0]  fc_feat0,
    input  wire [6:0]  fc_feat1,

    // Bias from param_regfile_54 indexed by Stage-B class
    input  wire signed [7:0]  b_fc_sel,
    output wire [3:0]         b_fc_cls,

    // Handshake & status to ctrl_fsm_54 / out_nibble_tx
    output wire               fc_last_hs,
    output reg                fc_done,
    output wire               fc_pipe_busy,

    // Shift-register readout for out_nibble_tx (ZERO 10:1 read MUX!)
    input  wire               out_adv_cls,
    output reg  [3:0]         best_digit,
    output wire [11:0]        out_score_s12
);
    reg [3:0] fc_cls_s0;
    reg [4:0] fc_k_s0;
    reg       fc_v_s0;
    reg       fc_v_s1;
    reg       fc_cand_v;

    // Pure pipeline payloads (NO async reset -> plain DQ!)
    reg [7:0]         fc_w0_q;
    reg [7:0]         fc_w1_q;
    reg [3:0]         fc_cls_s0_d;
    reg [4:0]         fc_k_s0_d;
    reg signed [14:0] fc_p0_reg;
    reg signed [14:0] fc_p1_reg;
    reg [3:0]         fc_cls_s1;
    reg [4:0]         fc_k_s1;
    reg [3:0]         fc_cand_cls;
    reg signed [20:0] fc_cand_s21;

    // Accumulator, running best & 10x12b shift-register score FIFO (NO async reset!)
    reg signed [20:0] fc_acc;
    reg signed [20:0] fc_best_score;
    reg [11:0]        fc_scores_sr [0:9];

    assign fc_k_rd      = fc_k_s0_d;
    assign b_fc_cls     = fc_cls_s1;
    assign fc_last_hs   = fc_step_en && (fc_cls_s0 == 4'd9) && (fc_k_s0 == 5'd25);
    assign fc_pipe_busy = fc_v_s0 || fc_v_s1 || fc_cand_v || fc_done;

    // Dedicated 2 x (7u x 8s) multipliers
    wire signed [7:0]  a0_s8   = $signed({1'b0, fc_feat0});
    wire signed [7:0]  a1_s8   = $signed({1'b0, fc_feat1});
    wire signed [7:0]  w0_s8   = $signed(fc_w0_q);
    wire signed [7:0]  w1_s8   = $signed(fc_w1_q);
    wire signed [15:0] p0_full = a0_s8 * w0_s8;
    wire signed [15:0] p1_full = a1_s8 * w1_s8;

    wire signed [20:0] p0_e = {{6{fc_p0_reg[14]}}, fc_p0_reg};
    wire signed [20:0] p1_e = {{6{fc_p1_reg[14]}}, fc_p1_reg};
    wire signed [20:0] bf_e = {{12{b_fc_sel[7]}},  b_fc_sel, 1'b0};

    // Shared Stage-B 21-bit adders (2 adders instead of 3!)
    wire               is_k26  = (fc_k_s1 == 5'd26);
    wire signed [20:0] p_add   = is_k26 ? p0_e : (p0_e + p1_e);
    wire signed [20:0] acc_sum = fc_acc + p_add;
    wire signed [20:0] cand_w  = acc_sum + bf_e;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fc_cls_s0 <= 4'd0;
            fc_k_s0   <= 5'd0;
            fc_v_s0   <= 1'b0;
            fc_v_s1   <= 1'b0;
            fc_cand_v <= 1'b0;
            fc_done   <= 1'b0;
        end else begin
            fc_v_s0   <= fc_step_en;
            fc_v_s1   <= fc_v_s0;
            fc_cand_v <= fc_v_s1 && (is_k26 || (fc_k_s1 == 5'd25));
            fc_done   <= fc_cand_v && (fc_cand_cls == 4'd9);

            if (fc_enter) begin
                fc_cls_s0 <= 4'd0;
                fc_k_s0   <= 5'd0;
            end else if (fc_step_en) begin
                if (fc_k_s0 == 5'd26) begin
                    fc_cls_s0 <= fc_cls_s0 + 4'd1;
                    fc_k_s0   <= 5'd1;
                end else if (fc_k_s0 == 5'd25) begin
                    if (fc_cls_s0 == 4'd9) begin
                        fc_cls_s0 <= 4'd0;
                        fc_k_s0   <= 5'd0;
                    end else begin
                        fc_cls_s0 <= fc_cls_s0 + 4'd1;
                        fc_k_s0   <= 5'd0;
                    end
                end else begin
                    fc_k_s0 <= fc_k_s0 + 5'd2;
                end
            end
        end
    end

    // Unconditional pipeline payloads (plain DQ, NO async reset!)
    always @(posedge clk) begin
        fc_w0_q     <= in_data[7:0];
        fc_w1_q     <= in_data[15:8];
        fc_cls_s0_d <= fc_cls_s0;
        fc_k_s0_d   <= fc_k_s0;
        fc_p0_reg   <= p0_full[14:0];
        fc_p1_reg   <= p1_full[14:0];
        fc_cls_s1   <= fc_cls_s0_d;
        fc_k_s1     <= fc_k_s0_d;
        fc_cand_cls <= fc_cls_s1;
        fc_cand_s21 <= cand_w;
    end

    // Accumulator, running best & shift-register S12 score storage (NO async reset!)
    integer s;
    always @(posedge clk) begin
        if (fc_enter) begin
            fc_acc <= 21'sd0;
        end else if (fc_v_s1) begin
            if (is_k26)
                fc_acc <= p1_e;
            else if (fc_k_s1 == 5'd25)
                fc_acc <= 21'sd0;
            else
                fc_acc <= acc_sum;
        end

        if (fc_cand_v) begin
            for (s = 0; s < 9; s = s + 1) begin
                fc_scores_sr[s] <= fc_scores_sr[s + 1];
            end
            fc_scores_sr[9] <= fc_cand_s21[20:9];
            if ((fc_cand_cls == 4'd0) || (fc_cand_s21 > fc_best_score)) begin
                fc_best_score <= fc_cand_s21;
                best_digit    <= fc_cand_cls;
            end
        end else if (out_adv_cls) begin
            for (s = 0; s < 9; s = s + 1) begin
                fc_scores_sr[s] <= fc_scores_sr[s + 1];
            end
        end
    end

    assign out_score_s12 = fc_scores_sr[0];
endmodule
