// =============================================================================
// Module : fc_pipe_1mac (v6 — 5-Stage Single-Multiplier Pipelined FC Unit)
// Role   : Consumes Pool2 features on-the-fly as they stream out of Conv2/Pool2
//          (3 batches x 9 features/img) using ONLY 1 (7u x 8s) multiplier!
//          Hides ALL 270 FC MACs completely behind the 392-cycle image stream
//          + inter-frame window -> ~392.34 cycles/img steady-state throughput!
//
// v6 133+ MHz Pipeline (every stage <= ~4.3 ns routed in SMIC 180 nm!):
//   - Stage-A0 (~4.2 ns): feat_idx -> 10x(27:1) in u_params -> wfc_row_q[0:9]
//                         & cur_feat -> feat_m0, fc_cls_m0, fc_v_m0
//   - Stage-A1 (~2.5 ns): fc_cls_m0 -> 10:1 on wfc_row_q -> w_fc_m1, feat_m1
//   - Stage-A2 (~3.5 ns): Single 7u x 8s multiplier -> fc_prod_q[14:0]
//   - Stage-B1 (~3.8 ns): Single 20-bit adder -> fc_acc_sr[9]
//   - Stage-B2 (~3.5 ns): Strict '>' argmax on fc_acc_sr[9] -> best_digit/score
// =============================================================================
module fc_pipe_1mac (
    input  wire        clk,
    input  wire        rst_n,

    // Direct streaming Pool2 features (9 pulses/img, 3 x 7-bit features each)
    input  wire        p2_valid,
    input  wire [20:0] p2_data,

    // Weight & bias interface to param_regfile_m1 (direct random-access v4!)
    output wire [3:0]  fc_w_cls,
    output wire [4:0]  fc_w_feat,
    input  wire signed [7:0] w_fc_sel,

    output wire [3:0]  fc_b_cls,
    input  wire signed [7:0] b_fc_sel,

    // Interface to out_nibble_tx
    input  wire        out_busy,
    input  wire        out_adv_cls,
    output reg         fc_done,
    output reg  [3:0]  best_digit,
    output wire [11:0] out_score_s12
);
    // -------------------------------------------------------------------------
    // 1. Compact 3-slot x 21-bit (63-bit) Pool2 Feature FIFO (NO async reset!)
    // -------------------------------------------------------------------------
    reg [20:0] fifo_mem [0:2];
    reg [1:0]  wr_ptr;
    reg [1:0]  rd_ptr;
    reg [1:0]  fifo_cnt;

    // Stage-A0 counters (pure FF!)
    reg [4:0]  feat_idx;    // 0..26
    reg [1:0]  ch_idx;      // 0..2 within head FIFO slot
    reg [3:0]  cls_s0;      // 0..9

    // Stage-A0 -> Stage-A1 pipeline regs (aligned with u_params wfc_row_q[0:9]!)
    reg        fc_v_m0;
    reg        fc_f0_m0;
    reg        fc_f26_m0;
    reg [3:0]  fc_cls_m0;
    reg [6:0]  feat_m0;     // Plain DQ (NO rst, NO en)

    // Stage-A1 -> Stage-A2 operand pipeline regs (cuts 10:1 MUX from multiplier!)
    reg               fc_v_m1;
    reg               fc_f0_m1;
    reg               fc_f26_m1;
    reg [3:0]         fc_cls_m1;
    reg [6:0]         feat_m1;     // Plain DQ (NO rst, NO en)
    reg signed [7:0]  w_fc_m1;     // Plain DQ (NO rst, NO en)

    // Stage-A2 -> Stage-B1 product pipeline regs
    reg               fc_v_s1;
    reg               fc_f0_s1;
    reg               fc_f26_s1;
    reg [3:0]         fc_cls_s1;
    reg signed [14:0] fc_prod_q;   // Plain DQ (NO rst, NO en)

    // Stage-B1 -> Stage-B2 argmax pipeline regs (5 FFs only; reuses fc_acc_sr[9]!)
    // Separates 20b adder from 20b comparator -> eliminates best_score ICG E-pin setup violation!
    reg               fc_argmax_v;
    reg [3:0]         fc_argmax_cls;

    // Stage-B 10-stage x 20-bit pure shift accumulator (NO async reset!)
    reg signed [19:0] fc_acc_sr [0:9];
    reg signed [19:0] best_score;

    // Score-lock prevents Image N+1 feat 0 from entering Stage-A0 while Image N
    // is finishing feat 26 in Stage-A1/A2/B1/B2 or shifting out 31 nibbles.
    wire score_locked = (fc_v_m0 && fc_f26_m0) || (fc_v_m1 && fc_f26_m1) ||
                        (fc_v_s1 && fc_f26_s1) || fc_argmax_v || fc_done || out_busy;
    wire fc_run       = (fifo_cnt != 2'd0) && !((feat_idx == 5'd0) && score_locked);

    wire feat_last_cls = fc_run && (cls_s0 == 4'd9);
    wire fifo_pop      = feat_last_cls && (ch_idx == 2'd2);

    // Pure-FF weight & bias selectors to param_regfile_m1 (Stage-A0 feat, Stage-A1 cls!)
    assign fc_w_feat = feat_idx;
    assign fc_w_cls  = fc_cls_m0;
    assign fc_b_cls  = fc_cls_s1;

    // Stage-A1: Read current 7-bit feature from head of 3-slot FIFO
    reg [20:0] head_slot;
    always @(*) begin
        case (rd_ptr)
            2'd0:    head_slot = fifo_mem[0];
            2'd1:    head_slot = fifo_mem[1];
            default: head_slot = fifo_mem[2];
        endcase
    end

    reg [6:0] cur_feat;
    always @(*) begin
        case (ch_idx)
            2'd0:    cur_feat = head_slot[6:0];
            2'd1:    cur_feat = head_slot[13:7];
            default: cur_feat = head_slot[20:14];
        endcase
    end

    // Stage-A2: Single dedicated (7u x 8s) FC multiplier on registered operands!
    wire signed [7:0]  feat_s8 = $signed({1'b0, feat_m1});
    wire signed [15:0] p_full  = feat_s8 * w_fc_m1;

    // Stage-B: single 20-bit adder (bias init on feat 0, accumulate on feat 1..26)
    wire signed [19:0] prod_e   = {{5{fc_prod_q[14]}}, fc_prod_q};
    wire signed [19:0] bfc_e    = {{11{b_fc_sel[7]}}, b_fc_sel, 1'b0};
    wire signed [19:0] base_acc = fc_f0_s1 ? bfc_e : fc_acc_sr[0];
    wire signed [19:0] sum_s20  = base_acc + prod_e;

    // Exact arithmetic right shift by 9 of sign-extended 21-bit score -> 12-bit S12
    assign out_score_s12 = {fc_acc_sr[0][19], fc_acc_sr[0][19:9]};

    // Control registers (minimal async reset)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            fifo_cnt <= 2'd0;
            feat_idx <= 5'd0;
            ch_idx   <= 2'd0;
            cls_s0      <= 4'd0;
            fc_v_m0     <= 1'b0;
            fc_v_m1     <= 1'b0;
            fc_v_s1     <= 1'b0;
            fc_argmax_v <= 1'b0;
            fc_done     <= 1'b0;
        end else begin
            // FIFO pointer & count updates
            if (p2_valid) begin
                wr_ptr <= (wr_ptr == 2'd2) ? 2'd0 : (wr_ptr + 2'd1);
            end
            if (fifo_pop) begin
                rd_ptr <= (rd_ptr == 2'd2) ? 2'd0 : (rd_ptr + 2'd1);
            end
            if (p2_valid && !fifo_pop) begin
                fifo_cnt <= fifo_cnt + 2'd1;
            end else if (!p2_valid && fifo_pop) begin
                fifo_cnt <= fifo_cnt - 2'd1;
            end

            // Stage-A1 class / channel / feature counters
            if (fc_run) begin
                if (cls_s0 == 4'd9) begin
                    cls_s0   <= 4'd0;
                    feat_idx <= (feat_idx == 5'd26) ? 5'd0 : (feat_idx + 5'd1);
                    ch_idx   <= (ch_idx == 2'd2)    ? 2'd0 : (ch_idx + 2'd1);
                end else begin
                    cls_s0   <= cls_s0 + 4'd1;
                end
            end

            // Stage-A1, Stage-A2, Stage-B1 & Stage-B2 valid & done pulses
            fc_v_m0     <= fc_run;
            fc_v_m1     <= fc_v_m0;
            fc_v_s1     <= fc_v_m1;
            fc_argmax_v <= fc_v_s1 && fc_f26_s1;
            fc_done     <= fc_argmax_v && (fc_argmax_cls == 4'd9);
        end
    end

    // Unconditional plain DQ Stage-A0->A1, A1->A2, A2->B1 & B1->B2 payloads (NO rst, NO en)
    always @(posedge clk) begin
        feat_m0       <= cur_feat;
        fc_cls_m0     <= cls_s0;
        fc_f0_m0      <= (feat_idx == 5'd0);
        fc_f26_m0     <= (feat_idx == 5'd26);

        feat_m1       <= feat_m0;
        w_fc_m1       <= w_fc_sel;
        fc_cls_m1     <= fc_cls_m0;
        fc_f0_m1      <= fc_f0_m0;
        fc_f26_m1     <= fc_f26_m0;

        fc_prod_q     <= p_full[14:0];
        fc_cls_s1     <= fc_cls_m1;
        fc_f0_s1      <= fc_f0_m1;
        fc_f26_s1     <= fc_f26_m1;

        fc_argmax_cls <= fc_cls_s1;
    end

    // Pure-FF ICG-gated data registers (NO async reset!)
    wire acc_sh_en = fc_v_s1 || out_adv_cls;
    integer s;
    always @(posedge clk) begin
        if (p2_valid) begin
            fifo_mem[wr_ptr] <= p2_data;
        end

        // 10-stage x 20b pure shift accumulator (ZERO MUX on all 200 bits!)
        if (acc_sh_en) begin
            for (s = 0; s < 9; s = s + 1) begin
                fc_acc_sr[s] <= fc_acc_sr[s + 1];
            end
            fc_acc_sr[9] <= sum_s20;
        end

        // Stage-B2 Argmax on registered fc_acc_sr[9] (20b comparator ONLY -> ~3.5 ns!)
        if (fc_argmax_v) begin
            if ((fc_argmax_cls == 4'd0) || (fc_acc_sr[9] > best_score)) begin
                best_score <= fc_acc_sr[9];
                best_digit <= fc_argmax_cls;
            end
        end
    end
endmodule
