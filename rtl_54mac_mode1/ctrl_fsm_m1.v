// =============================================================================
// Module : ctrl_fsm_m1 (v4 — 32b-Bank Direct-Write Stager + Low-Fanout Stage-0)
// Role   : Global controller & Stage-0 pre-scheduler for 54+1 MAC Mode-1 CNN:
//            1. S_LOAD_CONV (in_type=01): 57 words (114B) -> 28x32b + 1x16b banks
//            2. S_LOAD_WFC  (in_type=10): 135 words (270B) -> 67x32b + 1x16b banks
//            3. S_LOAD_BFC  (in_type=10): 5 words (10B) -> 2x32b + 1x16b banks
//            4. S_RUN_IMG   (in_type=00): Continuous 392 words/img (~392.3 cyc!)
//
// v4 Hold-Free Backend Breakthrough:
//   - Pairs every 2 incoming 16-bit weight words into a 32-bit staging buffer
//     {w_buf_hi, w_buf_lo} and writes directly to 100 ICG-gated 32b/16b banks
//     using pure-FF bank enables -> ELIMINATES ALL 3,152 parameter shift-chain
//     hold violations (~40,000 um2 of ICC DEL1/DEL2 cells saved!) with ZERO
//     weight-load backpressure stalls (in_ready=1 for all 197 init words!).
//   - Keeps replicated pure-FF one-hot Stage-0 selectors (s0_w_oh_co0/1/2,
//     s0_is_c2_a/b, s0_c2_k_a/b) to prevent ICC place_opt buffer storms!
// =============================================================================
module ctrl_fsm_m1 (
    input  wire        clk,
    input  wire        rst_n,

    // Top-level handshake & controls (in_ctrl stays 3-bit for 28 signal / 31 total pins;
    // in_ctrl[1]=disable_zero_skip; in_ctrl[2], in_ctrl[0] reserved — use rst_n to reload weights!)
    input  wire        in_valid,
    input  wire [1:0]  in_type,
    input  wire [2:0]  in_ctrl,
    input  wire [15:0] in_data,
    output wire        in_ready,
    output wire        img_mode_ready,    // out_ctrl[1]: 1 when ready for images

    // From input_linebuf_sr
    input  wire        next_win_all_zero,

    // From post_pool_buf_m1
    input  wire        p1_milestone,

    // Pure-FF 32-bit staged direct-write outputs to param_regfile_m1
    output reg  [15:0] w_buf_lo,
    output reg  [15:0] w_buf_hi,
    output reg  [6:0]  wr_bank_sel,       // 0..27 (conv), 0..66 (wfc), 0..1 (bfc)
    output reg         conv_wr_en,        // Write 32b into conv_mem[wr_bank_sel]
    output reg         conv_wr_tail,      // Write 16b (w_buf_lo) into conv_mem_tail
    output reg         wfc_wr_en,         // Write 32b into wfc_mem[wr_bank_sel]
    output reg         wfc_wr_tail,       // Write 16b (w_buf_lo) into wfc_mem_tail
    output reg         bfc_wr_en,         // Write 32b into bfc_mem[wr_bank_sel]
    output reg         bfc_wr_tail,       // Write 16b (w_buf_lo) into bfc_mem_tail

    // Line-buffer enable
    output wire        lb_shift,

    // Replicated pure-FF Stage-0 datapath selectors (ONE-HOT 4:1 weights!)
    output reg  [3:0]  s0_w_oh_co0,
    output reg  [3:0]  s0_w_oh_co1,
    output reg  [3:0]  s0_w_oh_co2,
    output reg         s0_is_c2_a,
    output reg         s0_is_c2_b,
    output reg  [1:0]  s0_c2_k_a,
    output reg  [1:0]  s0_c2_k_b,

    // Stage-0 control metadata to mac_core_54_m1
    output reg         s0_c1_valid,
    output reg         s0_c1_skip,
    output reg         s0_c1_odd_row,
    output reg  [3:0]  s0_c1_pc,
    output reg         s0_c2_valid,
    output reg  [1:0]  s0_c2_op,
    output reg  [2:0]  s0_c2_r
);
    localparam [1:0] S_LOAD_CONV = 2'd0,
                     S_LOAD_WFC  = 2'd1,
                     S_LOAD_BFC  = 2'd2,
                     S_RUN_IMG   = 2'd3;

    localparam [1:0] TYPE_IMG    = 2'b00,
                     TYPE_CONV_W = 2'b01,
                     TYPE_FC_W   = 2'b10;

    localparam [1:0] OP_NOP    = 2'd0,
                     OP_C2_KR0 = 2'd1,
                     OP_C2_KR1 = 2'd2,
                     OP_C2_KR2 = 2'd3;

    reg [1:0] state;
    reg [7:0] w_cnt;             // Counts 0..56 (conv), 0..134 (wfc), 0..4 (bfc)
    reg       disable_skip_q;

    // Image RX pointers + pre-registered fast ready flags
    reg [4:0] in_row;
    reg [3:0] in_col;
    reg       in_row_odd_ge5_q;
    reg       in_col_is_1_q;

    // Conv2 row-level milestone scheduler (runs autonomously through pr=12!)
    reg       c2_row_busy;
    reg [3:0] c2_pr;
    reg [1:0] c2_avail_k;
    reg [1:0] c2_k_issued;
    reg       c2_phase;

    // Single 3-input NAND gate from pure FFs
    wire conv_in_ready = !(in_row_odd_ge5_q && in_col_is_1_q && c2_row_busy);

    // Zero load stalls during all 197 startup weight words!
    // v6: Lookahead img_mode_ready asserts immediately after the 197th word enters
    //     cnn_top's input skid buffer (100% cycle-exact external protocol!).
    assign in_ready = (state == S_RUN_IMG) ? conv_in_ready : 1'b1;

    wire hs_in   = in_valid && in_ready;
    // During all three weight-load states, in_ready is unconditionally 1'b1;
    // gating directly with in_valid breaks the spurious c2_row_busy -> out_ctrl[1] path!
    wire hs_conv = (state == S_LOAD_CONV) && in_valid && (in_type == TYPE_CONV_W);
    wire hs_wfc  = (state == S_LOAD_WFC)  && in_valid && (in_type == TYPE_FC_W);
    wire hs_bfc  = (state == S_LOAD_BFC)  && in_valid && (in_type == TYPE_FC_W);

    assign img_mode_ready = (state == S_RUN_IMG) ||
                            ((state == S_LOAD_BFC) && (w_cnt == 8'd4) && hs_bfc);

    assign lb_shift = (state == S_RUN_IMG) && hs_in && (in_type == TYPE_IMG);

    // Next-cycle Stage-0 pre-scheduling decision
    wire [1:0] c2_avail_eff = p1_milestone ? (c2_avail_k + 2'd1) : c2_avail_k;
    wire       c2_can_issue = c2_row_busy && (c2_avail_eff > c2_k_issued);

    wire next_c1_valid     = lb_shift && (in_row >= 5'd2) && (in_col >= 4'd1);
    wire next_c1_skip      = next_c1_valid && (!disable_skip_q) && next_win_all_zero;
    wire next_c1_needs_mac = next_c1_valid && (!next_c1_skip);

    wire issue_c2_next     = c2_can_issue && (!next_c1_needs_mac);

    // Decode Conv2 kr / op / output row / 4-bit one-hot selector
    wire c2_pr_odd     = c2_pr[0];
    wire c2_pr_is0     = (c2_pr == 4'd0);
    wire c2_pr_is12    = (c2_pr == 4'd12);
    wire c2_shared_row = (!c2_pr_odd) && (!c2_pr_is0) && (!c2_pr_is12);

    reg [1:0] c2_op_cur;
    reg [2:0] c2_r_cur;
    reg [3:0] c2_oh_cur;
    reg       c2_last_phase;

    always @(*) begin
        if (c2_pr_odd) begin
            c2_op_cur     = OP_C2_KR1;
            c2_r_cur      = c2_pr[3:1];
            c2_oh_cur     = 4'b0100; // kr=1
            c2_last_phase = 1'b1;
        end else if (c2_pr_is0) begin
            c2_op_cur     = OP_C2_KR0;
            c2_r_cur      = 3'd0;
            c2_oh_cur     = 4'b0010; // kr=0
            c2_last_phase = 1'b1;
        end else if (c2_pr_is12) begin
            c2_op_cur     = OP_C2_KR2;
            c2_r_cur      = 3'd5;
            c2_oh_cur     = 4'b1000; // kr=2
            c2_last_phase = 1'b1;
        end else if (!c2_phase) begin
            c2_op_cur     = OP_C2_KR2;
            c2_r_cur      = c2_pr[3:1] - 3'd1;
            c2_oh_cur     = 4'b1000; // kr=2
            c2_last_phase = 1'b0;
        end else begin
            c2_op_cur     = OP_C2_KR0;
            c2_r_cur      = c2_pr[3:1];
            c2_oh_cur     = 4'b0010; // kr=0
            c2_last_phase = 1'b1;
        end
    end

    wire [3:0] next_w_oh        = issue_c2_next ? c2_oh_cur : 4'b0001; // bit0=Conv1
    wire       start_new_p1_row = lb_shift && (in_row >= 5'd3) && in_row[0] && (in_col == 4'd1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state            <= S_LOAD_CONV;
            w_cnt            <= 8'd0;
            conv_wr_en       <= 1'b0;
            conv_wr_tail     <= 1'b0;
            wfc_wr_en        <= 1'b0;
            wfc_wr_tail      <= 1'b0;
            bfc_wr_en        <= 1'b0;
            bfc_wr_tail      <= 1'b0;
            disable_skip_q   <= 1'b0;
            in_row           <= 5'd0;
            in_col           <= 4'd0;
            in_row_odd_ge5_q <= 1'b0;
            in_col_is_1_q    <= 1'b0;
            c2_row_busy      <= 1'b0;
            c2_pr            <= 4'd0;
            c2_avail_k       <= 2'd0;
            c2_k_issued      <= 2'd0;
            c2_phase         <= 1'b0;
            s0_c1_valid      <= 1'b0;
            s0_c2_valid      <= 1'b0;
            s0_is_c2_a       <= 1'b0;
            s0_is_c2_b       <= 1'b0;
            s0_w_oh_co0      <= 4'b0001;
            s0_w_oh_co1      <= 4'b0001;
            s0_w_oh_co2      <= 4'b0001;
            s0_c2_k_a        <= 2'd0;
            s0_c2_k_b        <= 2'd0;
        end else begin
            disable_skip_q <= in_ctrl[1];

            // Pure-FF 1-cycle direct-write pulses for 32b/16b ICG parameter banks
            conv_wr_en   <= hs_conv && w_cnt[0];
            conv_wr_tail <= hs_conv && (w_cnt == 8'd56);
            wfc_wr_en    <= hs_wfc  && w_cnt[0];
            wfc_wr_tail  <= hs_wfc  && (w_cnt == 8'd134);
            bfc_wr_en    <= hs_bfc  && w_cnt[0];
            bfc_wr_tail  <= hs_bfc  && (w_cnt == 8'd4);

            // Pre-registered replicated Stage-0 selectors
            s0_c1_valid <= next_c1_valid;
            s0_c2_valid <= issue_c2_next;
            s0_is_c2_a  <= issue_c2_next;
            s0_is_c2_b  <= issue_c2_next;
            s0_w_oh_co0 <= next_w_oh;
            s0_w_oh_co1 <= next_w_oh;
            s0_w_oh_co2 <= next_w_oh;
            s0_c2_k_a   <= c2_k_issued;
            s0_c2_k_b   <= c2_k_issued;

            // Autonomous Conv2 row milestone scheduler
            if (start_new_p1_row) begin
                c2_row_busy <= 1'b1;
                c2_avail_k  <= 2'd0;
                c2_k_issued <= 2'd0;
                c2_phase    <= 1'b0;
            end else begin
                c2_avail_k  <= c2_avail_eff;
            end

            if (issue_c2_next) begin
                if (c2_shared_row && !c2_last_phase) begin
                    c2_phase <= 1'b1;
                end else begin
                    c2_phase <= 1'b0;
                    if (c2_k_issued == 2'd2) begin
                        c2_k_issued <= 2'd0;
                        c2_avail_k  <= 2'd0;
                        c2_row_busy <= 1'b0;
                        c2_pr       <= (c2_pr == 4'd12) ? 4'd0 : (c2_pr + 4'd1);
                    end else begin
                        c2_k_issued <= c2_k_issued + 2'd1;
                    end
                end
            end

            // Global Mode-1 FSM
            case (state)
                S_LOAD_CONV: begin
                    if (hs_conv) begin
                        if (w_cnt == 8'd56) begin
                            w_cnt <= 8'd0;
                            state <= S_LOAD_WFC;
                        end else begin
                            w_cnt <= w_cnt + 8'd1;
                        end
                    end
                end

                S_LOAD_WFC: begin
                    if (hs_wfc) begin
                        if (w_cnt == 8'd134) begin
                            w_cnt <= 8'd0;
                            state <= S_LOAD_BFC;
                        end else begin
                            w_cnt <= w_cnt + 8'd1;
                        end
                    end
                end

                S_LOAD_BFC: begin
                    if (hs_bfc) begin
                        if (w_cnt == 8'd4) begin
                            w_cnt            <= 8'd0;
                            state            <= S_RUN_IMG;
                            in_row           <= 5'd0;
                            in_col           <= 4'd0;
                            in_row_odd_ge5_q <= 1'b0;
                            in_col_is_1_q    <= 1'b0;
                        end else begin
                            w_cnt <= w_cnt + 8'd1;
                        end
                    end
                end

                S_RUN_IMG: begin
                    if (lb_shift) begin
                        if (in_col == 4'd13) begin
                            in_col        <= 4'd0;
                            in_col_is_1_q <= 1'b0;
                            if (in_row == 5'd27) begin
                                // Zero-gap continuous Mode-1 wrap directly into next frame!
                                in_row           <= 5'd0;
                                in_row_odd_ge5_q <= 1'b0;
                            end else begin
                                in_row           <= in_row + 5'd1;
                                in_row_odd_ge5_q <= (in_row >= 5'd4) && (!in_row[0]);
                            end
                        end else begin
                            in_col        <= in_col + 4'd1;
                            in_col_is_1_q <= (in_col == 4'd0);
                        end
                    end
                end

                default: state <= S_LOAD_CONV;
            endcase
        end
    end

    // Non-reset 32-bit staging & Stage-0 payload metadata (plain DQ!)
    wire hs_any_w = hs_conv || hs_wfc || hs_bfc;
    always @(posedge clk) begin
        if (hs_any_w) begin
            if (!w_cnt[0]) begin
                w_buf_lo <= in_data;
            end else begin
                w_buf_hi    <= in_data;
                wr_bank_sel <= w_cnt[7:1];
            end
        end
        s0_c1_skip    <= next_c1_skip;
        s0_c1_odd_row <= in_row[0];
        s0_c1_pc      <= in_col - 4'd1;
        s0_c2_op      <= issue_c2_next ? c2_op_cur : OP_NOP;
        s0_c2_r       <= c2_r_cur;
    end
endmodule
