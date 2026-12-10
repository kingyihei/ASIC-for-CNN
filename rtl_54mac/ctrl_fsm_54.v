// =============================================================================
// Module : ctrl_fsm_54 (v2 — Pre-Decoded 4-Bit One-Hot Weight Selectors)
// Role   : Ultra-clean high-frequency global controller & Stage-0 pre-scheduler
//          for 54-MAC (2x27) streaming CNN core with Direction A zero-drain
//          Image->FC & FC->Image handoffs (~527.3 cycles/img!).
// v2 PPA :
//   - Pre-decodes & registers 3 replicated copies of 4-bit ONE-HOT weight
//     selectors (s0_w_oh_co0/1/2), eliminating the IN+NOR2 binary-to-onehot
//     decode stages right on the #1 Stage-0 critical path (~-0.45 ns!).
// =============================================================================
module ctrl_fsm_54 (
    input  wire       clk,
    input  wire       rst_n,

    // Top-level handshake & controls
    input  wire       in_valid,
    input  wire [1:0] in_type,
    input  wire [2:0] in_ctrl,           // [0]: reload_w, [1]: disable_zero_skip
    output wire       in_ready,
    output wire       req_fc_w,

    // From input_linebuf_sr
    input  wire       next_win_all_zero,

    // From post_pool_buf_54
    input  wire       p1_milestone,

    // From fc_stream_unit_54 & out_nibble_tx
    input  wire       fc_last_hs,
    input  wire       fc_pipe_busy,
    input  wire       out_busy,

    // Global enables
    output wire       w_we,
    output wire       lb_shift,
    output wire       fc_enter,
    output wire       fc_step_en,

    // Replicated pure-FF Stage-0 datapath selectors (ONE-HOT 4:1 weights!)
    output reg  [3:0] s0_w_oh_co0,
    output reg  [3:0] s0_w_oh_co1,
    output reg  [3:0] s0_w_oh_co2,
    output reg        s0_is_c2_a,
    output reg        s0_is_c2_b,
    output reg  [1:0] s0_c2_k_a,
    output reg  [1:0] s0_c2_k_b,

    // Stage-0 control metadata to mac_core_54
    output reg        s0_c1_valid,
    output reg        s0_c1_skip,
    output reg        s0_c1_odd_row,
    output reg  [3:0] s0_c1_pc,
    output reg        s0_c2_valid,
    output reg  [1:0] s0_c2_op,
    output reg  [2:0] s0_c2_r
);
    localparam [1:0] S_LOAD_W   = 2'd0,
                     S_RUN_CONV = 2'd1,
                     S_RUN_FC   = 2'd2;

    localparam [1:0] TYPE_IMG    = 2'b00,
                     TYPE_CONV_W = 2'b01,
                     TYPE_FC_W   = 2'b10;

    localparam [1:0] OP_NOP    = 2'd0,
                     OP_C2_KR0 = 2'd1,
                     OP_C2_KR1 = 2'd2,
                     OP_C2_KR2 = 2'd3;

    reg [1:0] state;
    reg [5:0] w_cnt;
    reg       disable_skip_q;

    // Image RX pointers + pre-registered fast ready flags
    reg [4:0] in_row;
    reg [3:0] in_col;
    reg       in_row_odd_ge5_q;
    reg       in_col_is_1_q;

    // Conv2 row-level milestone scheduler (runs autonomously through pr=12 into S_RUN_FC!)
    reg       c2_row_busy;
    reg [3:0] c2_pr;
    reg [1:0] c2_avail_k;
    reg [1:0] c2_k_issued;
    reg       c2_phase;

    // Single 3-input NAND gate from pure FFs!
    wire conv_in_ready = !(in_row_odd_ge5_q && in_col_is_1_q && c2_row_busy);

    assign in_ready = (state == S_LOAD_W)   ? 1'b1 :
                      (state == S_RUN_CONV) ? conv_in_ready :
                      (state == S_RUN_FC)   ? 1'b1 : 1'b0;

    assign req_fc_w = (state == S_RUN_FC);

    wire hs_in       = in_valid && in_ready;
    assign w_we      = (state == S_LOAD_W)   && hs_in && (in_type == TYPE_CONV_W);
    assign lb_shift  = (state == S_RUN_CONV) && hs_in && (in_type == TYPE_IMG);
    assign fc_step_en = (state == S_RUN_FC)  && hs_in && (in_type == TYPE_FC_W);

    wire img_last_hs = lb_shift && (in_row == 5'd27) && (in_col == 4'd13);
    assign fc_enter  = img_last_hs;

    // Next-cycle Stage-0 pre-scheduling decision
    wire [1:0] c2_avail_eff = p1_milestone ? (c2_avail_k + 2'd1) : c2_avail_k;
    wire       c2_can_issue = c2_row_busy && (c2_avail_eff > c2_k_issued);

    wire next_c1_valid     = lb_shift && (in_row >= 5'd2) && (in_col >= 4'd1);
    wire next_c1_skip      = next_c1_valid && (!disable_skip_q) && next_win_all_zero;
    wire next_c1_needs_mac = next_c1_valid && (!next_c1_skip);

    wire issue_c2_next     = c2_can_issue && (!next_c1_needs_mac);

    // Decode Conv2 kr / op / output row from c2_pr & c2_phase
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

    wire [3:0] next_w_oh = issue_c2_next ? c2_oh_cur : 4'b0001; // bit0=Conv1
    wire       start_new_p1_row = lb_shift && (in_row >= 5'd3) && in_row[0] && (in_col == 4'd1);
    wire       reload_w_req = in_ctrl[0] && (in_row == 5'd0) && (in_col == 4'd0) &&
                              !c2_row_busy && !fc_pipe_busy && !out_busy;

    // Sequential updates
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state            <= S_LOAD_W;
            w_cnt            <= 6'd0;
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

            // Global FSM
            case (state)
                S_LOAD_W: begin
                    if (w_we) begin
                        if (w_cnt == 6'd61) begin
                            w_cnt <= 6'd0;
                            state <= S_RUN_CONV;
                        end else begin
                            w_cnt <= w_cnt + 6'd1;
                        end
                    end
                end

                S_RUN_CONV: begin
                    if (reload_w_req) begin
                        state <= S_LOAD_W;
                        w_cnt <= 6'd0;
                    end else if (lb_shift) begin
                        if (in_col == 4'd13) begin
                            in_col        <= 4'd0;
                            in_col_is_1_q <= 1'b0;
                            if (in_row == 5'd27) begin
                                in_row           <= 5'd0;
                                in_row_odd_ge5_q <= 1'b0;
                                state            <= S_RUN_FC;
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

                S_RUN_FC: begin
                    if (fc_last_hs) begin
                        state            <= S_RUN_CONV;
                        in_row           <= 5'd0;
                        in_col           <= 4'd0;
                        in_row_odd_ge5_q <= 1'b0;
                        in_col_is_1_q    <= 1'b0;
                    end
                end

                default: state <= S_LOAD_W;
            endcase
        end
    end

    // Non-reset Stage-0 payload metadata (plain DQ!)
    always @(posedge clk) begin
        s0_c1_skip    <= next_c1_skip;
        s0_c1_odd_row <= in_row[0];
        s0_c1_pc      <= in_col - 4'd1;
        s0_c2_op      <= issue_c2_next ? c2_op_cur : OP_NOP;
        s0_c2_r       <= c2_r_cur;
    end
endmodule
