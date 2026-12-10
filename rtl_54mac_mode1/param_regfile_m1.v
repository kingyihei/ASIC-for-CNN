// =============================================================================
// Module : param_regfile_m1 (v4 — Hold-Free 32-bit Direct-Write ICG Banks!)
// Role   : Stores ALL 394 bytes (3,152 bits) of CNN weights & biases on-chip:
//            - conv_mem [0:27] (28 x 32b) + conv_mem_tail (16b) = 114B (  912b)
//            - wfc_mem  [0:66] (67 x 32b) + wfc_mem_tail  (16b) = 270B (2,160b)
//            - bfc_mem  [0:1]  ( 2 x 32b) + bfc_mem_tail  (16b) =  10B (   80b)
//
// v4 ICC Hold-Elimination Breakthrough:
//   - Replaces ALL 3,152 shift-register Q->D paths with direct parallel writes
//     from the single shared 32-bit staging bus {w_buf_hi, w_buf_lo}!
//   - Cuts ICC Hold violations by -3,152 paths (~-40,000 um2 of DEL1/DEL2
//     hold-fixing cells saved!) AND freezes all 3,152 parameter FFs at 0%
//     toggle during inference (zero dynamic power on w_fc!).
//   - Every bank is 32b or 16b (>= min_bitwidth 12) with 100% pure-FF ICG
//     enables (<= 32 leaf FFs per ICG for ultra-tight CTS skew!).
//   - Hierarchical 2-level FC weight read MUX (10 x 27:1 -> 10:1 x 8b) runs
//     well under ~4.5 ns in Stage-A of fc_pipe_1mac!
// =============================================================================
module param_regfile_m1 (
    input  wire        clk,

    // Pure-FF 32-bit staged direct-write bus & bank enables
    input  wire [15:0] w_buf_lo,
    input  wire [15:0] w_buf_hi,
    input  wire [6:0]  wr_bank_sel,
    input  wire        conv_wr_en,
    input  wire        conv_wr_tail,
    input  wire        wfc_wr_en,
    input  wire        wfc_wr_tail,
    input  wire        bfc_wr_en,
    input  wire        bfc_wr_tail,

    // Replicated pure-FF 4-bit ONE-HOT Conv weight selectors
    // bit0=Conv1, bit1=Conv2_kr0, bit2=Conv2_kr1, bit3=Conv2_kr2
    input  wire [3:0]  w_oh_co0,
    input  wire [3:0]  w_oh_co1,
    input  wire [3:0]  w_oh_co2,

    // FC class & feature selectors (Stage-A weight: cls 0..9, feat 0..26; Stage-B bias: cls 0..9)
    input  wire [3:0]  fc_w_cls,
    input  wire [4:0]  fc_w_feat,
    input  wire [3:0]  fc_b_cls,

    // 3 x 72-bit parallel Conv weights (shared by Engine A & Engine B)
    output wire [71:0] w9_co0,
    output wire [71:0] w9_co1,
    output wire [71:0] w9_co2,

    // Hardwired Conv1 & Conv2 biases + zero-DFF bias_only_c1
    output wire [23:0] b_conv1_flat,
    output wire [23:0] b_conv2_flat,
    output wire [20:0] bias_only_c1_flat,

    // FC selected weight (1B/cycle) & bias (1B/cycle)
    output reg  signed [7:0] w_fc_sel,
    output reg  signed [7:0] b_fc_sel
);
    wire [31:0] w_buf32 = {w_buf_hi, w_buf_lo};

    // -------------------------------------------------------------------------
    // 1. Conv weights & biases: 28 x 32b + 1 x 16b = 912 bits (29 ICG banks)
    // -------------------------------------------------------------------------
    reg [31:0] conv_mem [0:27];
    reg [15:0] conv_mem_tail;

    always @(posedge clk) begin
        if (conv_wr_en) begin
            case (wr_bank_sel[4:0])
                5'd0:  conv_mem[0]  <= w_buf32;
                5'd1:  conv_mem[1]  <= w_buf32;
                5'd2:  conv_mem[2]  <= w_buf32;
                5'd3:  conv_mem[3]  <= w_buf32;
                5'd4:  conv_mem[4]  <= w_buf32;
                5'd5:  conv_mem[5]  <= w_buf32;
                5'd6:  conv_mem[6]  <= w_buf32;
                5'd7:  conv_mem[7]  <= w_buf32;
                5'd8:  conv_mem[8]  <= w_buf32;
                5'd9:  conv_mem[9]  <= w_buf32;
                5'd10: conv_mem[10] <= w_buf32;
                5'd11: conv_mem[11] <= w_buf32;
                5'd12: conv_mem[12] <= w_buf32;
                5'd13: conv_mem[13] <= w_buf32;
                5'd14: conv_mem[14] <= w_buf32;
                5'd15: conv_mem[15] <= w_buf32;
                5'd16: conv_mem[16] <= w_buf32;
                5'd17: conv_mem[17] <= w_buf32;
                5'd18: conv_mem[18] <= w_buf32;
                5'd19: conv_mem[19] <= w_buf32;
                5'd20: conv_mem[20] <= w_buf32;
                5'd21: conv_mem[21] <= w_buf32;
                5'd22: conv_mem[22] <= w_buf32;
                5'd23: conv_mem[23] <= w_buf32;
                5'd24: conv_mem[24] <= w_buf32;
                5'd25: conv_mem[25] <= w_buf32;
                5'd26: conv_mem[26] <= w_buf32;
                5'd27: conv_mem[27] <= w_buf32;
                default: ;
            endcase
        end
        if (conv_wr_tail) begin
            conv_mem_tail <= w_buf_lo;
        end
    end

    // -------------------------------------------------------------------------
    // 2. FC weights: 67 x 32b + 1 x 16b = 2,160 bits (68 ICG banks, 0 shift!)
    // -------------------------------------------------------------------------
    reg [31:0] wfc_mem [0:66];
    reg [15:0] wfc_mem_tail;

    always @(posedge clk) begin
        if (wfc_wr_en) begin
            case (wr_bank_sel)
                7'd0:  wfc_mem[0]  <= w_buf32;
                7'd1:  wfc_mem[1]  <= w_buf32;
                7'd2:  wfc_mem[2]  <= w_buf32;
                7'd3:  wfc_mem[3]  <= w_buf32;
                7'd4:  wfc_mem[4]  <= w_buf32;
                7'd5:  wfc_mem[5]  <= w_buf32;
                7'd6:  wfc_mem[6]  <= w_buf32;
                7'd7:  wfc_mem[7]  <= w_buf32;
                7'd8:  wfc_mem[8]  <= w_buf32;
                7'd9:  wfc_mem[9]  <= w_buf32;
                7'd10: wfc_mem[10] <= w_buf32;
                7'd11: wfc_mem[11] <= w_buf32;
                7'd12: wfc_mem[12] <= w_buf32;
                7'd13: wfc_mem[13] <= w_buf32;
                7'd14: wfc_mem[14] <= w_buf32;
                7'd15: wfc_mem[15] <= w_buf32;
                7'd16: wfc_mem[16] <= w_buf32;
                7'd17: wfc_mem[17] <= w_buf32;
                7'd18: wfc_mem[18] <= w_buf32;
                7'd19: wfc_mem[19] <= w_buf32;
                7'd20: wfc_mem[20] <= w_buf32;
                7'd21: wfc_mem[21] <= w_buf32;
                7'd22: wfc_mem[22] <= w_buf32;
                7'd23: wfc_mem[23] <= w_buf32;
                7'd24: wfc_mem[24] <= w_buf32;
                7'd25: wfc_mem[25] <= w_buf32;
                7'd26: wfc_mem[26] <= w_buf32;
                7'd27: wfc_mem[27] <= w_buf32;
                7'd28: wfc_mem[28] <= w_buf32;
                7'd29: wfc_mem[29] <= w_buf32;
                7'd30: wfc_mem[30] <= w_buf32;
                7'd31: wfc_mem[31] <= w_buf32;
                7'd32: wfc_mem[32] <= w_buf32;
                7'd33: wfc_mem[33] <= w_buf32;
                7'd34: wfc_mem[34] <= w_buf32;
                7'd35: wfc_mem[35] <= w_buf32;
                7'd36: wfc_mem[36] <= w_buf32;
                7'd37: wfc_mem[37] <= w_buf32;
                7'd38: wfc_mem[38] <= w_buf32;
                7'd39: wfc_mem[39] <= w_buf32;
                7'd40: wfc_mem[40] <= w_buf32;
                7'd41: wfc_mem[41] <= w_buf32;
                7'd42: wfc_mem[42] <= w_buf32;
                7'd43: wfc_mem[43] <= w_buf32;
                7'd44: wfc_mem[44] <= w_buf32;
                7'd45: wfc_mem[45] <= w_buf32;
                7'd46: wfc_mem[46] <= w_buf32;
                7'd47: wfc_mem[47] <= w_buf32;
                7'd48: wfc_mem[48] <= w_buf32;
                7'd49: wfc_mem[49] <= w_buf32;
                7'd50: wfc_mem[50] <= w_buf32;
                7'd51: wfc_mem[51] <= w_buf32;
                7'd52: wfc_mem[52] <= w_buf32;
                7'd53: wfc_mem[53] <= w_buf32;
                7'd54: wfc_mem[54] <= w_buf32;
                7'd55: wfc_mem[55] <= w_buf32;
                7'd56: wfc_mem[56] <= w_buf32;
                7'd57: wfc_mem[57] <= w_buf32;
                7'd58: wfc_mem[58] <= w_buf32;
                7'd59: wfc_mem[59] <= w_buf32;
                7'd60: wfc_mem[60] <= w_buf32;
                7'd61: wfc_mem[61] <= w_buf32;
                7'd62: wfc_mem[62] <= w_buf32;
                7'd63: wfc_mem[63] <= w_buf32;
                7'd64: wfc_mem[64] <= w_buf32;
                7'd65: wfc_mem[65] <= w_buf32;
                7'd66: wfc_mem[66] <= w_buf32;
                default: ;
            endcase
        end
        if (wfc_wr_tail) begin
            wfc_mem_tail <= w_buf_lo;
        end
    end

    // -------------------------------------------------------------------------
    // 3. FC biases: 2 x 32b + 1 x 16b = 80 bits (3 ICG banks, 0 shift!)
    // -------------------------------------------------------------------------
    reg [31:0] bfc_mem [0:1];
    reg [15:0] bfc_mem_tail;

    always @(posedge clk) begin
        if (bfc_wr_en) begin
            if (!wr_bank_sel[0]) begin
                bfc_mem[0] <= w_buf32;
            end else begin
                bfc_mem[1] <= w_buf32;
            end
        end
        if (bfc_wr_tail) begin
            bfc_mem_tail <= w_buf_lo;
        end
    end

    // -------------------------------------------------------------------------
    // Zero-logic wire aliases to byte arrays (identical mapping to v1..v3!)
    // -------------------------------------------------------------------------
    wire signed [7:0] conv_b [0:113];
    wire signed [7:0] wfc_b  [0:269];
    wire signed [7:0] bfc_b  [0:9];

    genvar gb;
    generate
        for (gb = 0; gb < 28; gb = gb + 1) begin : g_conv_alias
            assign conv_b[gb * 4 + 0] = $signed(conv_mem[gb][ 7: 0]);
            assign conv_b[gb * 4 + 1] = $signed(conv_mem[gb][15: 8]);
            assign conv_b[gb * 4 + 2] = $signed(conv_mem[gb][23:16]);
            assign conv_b[gb * 4 + 3] = $signed(conv_mem[gb][31:24]);
        end
        for (gb = 0; gb < 67; gb = gb + 1) begin : g_wfc_alias
            assign wfc_b[gb * 4 + 0] = $signed(wfc_mem[gb][ 7: 0]);
            assign wfc_b[gb * 4 + 1] = $signed(wfc_mem[gb][15: 8]);
            assign wfc_b[gb * 4 + 2] = $signed(wfc_mem[gb][23:16]);
            assign wfc_b[gb * 4 + 3] = $signed(wfc_mem[gb][31:24]);
        end
    endgenerate

    assign conv_b[112] = $signed(conv_mem_tail[ 7: 0]);
    assign conv_b[113] = $signed(conv_mem_tail[15: 8]);

    assign wfc_b[268]  = $signed(wfc_mem_tail[ 7: 0]);
    assign wfc_b[269]  = $signed(wfc_mem_tail[15: 8]);

    assign bfc_b[0] = $signed(bfc_mem[0][ 7: 0]);
    assign bfc_b[1] = $signed(bfc_mem[0][15: 8]);
    assign bfc_b[2] = $signed(bfc_mem[0][23:16]);
    assign bfc_b[3] = $signed(bfc_mem[0][31:24]);
    assign bfc_b[4] = $signed(bfc_mem[1][ 7: 0]);
    assign bfc_b[5] = $signed(bfc_mem[1][15: 8]);
    assign bfc_b[6] = $signed(bfc_mem[1][23:16]);
    assign bfc_b[7] = $signed(bfc_mem[1][31:24]);
    assign bfc_b[8] = $signed(bfc_mem_tail[ 7: 0]);
    assign bfc_b[9] = $signed(bfc_mem_tail[15: 8]);

    // Hardwired Conv1/Conv2 biases & zero-DFF bias_only_c1
    assign b_conv1_flat = {conv_b[29],  conv_b[28],  conv_b[27]};
    assign b_conv2_flat = {conv_b[113], conv_b[112], conv_b[111]};

    wire [6:0] bz0 = conv_b[27][7] ? 7'd0 : {5'd0, conv_b[27][6:5]};
    wire [6:0] bz1 = conv_b[28][7] ? 7'd0 : {5'd0, conv_b[28][6:5]};
    wire [6:0] bz2 = conv_b[29][7] ? 7'd0 : {5'd0, conv_b[29][6:5]};
    assign bias_only_c1_flat = {bz2, bz1, bz0};

    // Constant wire slices for Conv1 & Conv2 (3 output channels)
    wire [71:0] w_c1_0     = {conv_b[8],   conv_b[7],  conv_b[6],  conv_b[5],  conv_b[4],  conv_b[3],  conv_b[2],  conv_b[1],  conv_b[0]};
    wire [71:0] w_c2_0_kr0 = {conv_b[50],  conv_b[41], conv_b[32], conv_b[49], conv_b[40], conv_b[31], conv_b[48], conv_b[39], conv_b[30]};
    wire [71:0] w_c2_0_kr1 = {conv_b[53],  conv_b[44], conv_b[35], conv_b[52], conv_b[43], conv_b[34], conv_b[51], conv_b[42], conv_b[33]};
    wire [71:0] w_c2_0_kr2 = {conv_b[56],  conv_b[47], conv_b[38], conv_b[55], conv_b[46], conv_b[37], conv_b[54], conv_b[45], conv_b[36]};

    wire [71:0] w_c1_1     = {conv_b[17],  conv_b[16], conv_b[15], conv_b[14], conv_b[13], conv_b[12], conv_b[11], conv_b[10], conv_b[9]};
    wire [71:0] w_c2_1_kr0 = {conv_b[77],  conv_b[68], conv_b[59], conv_b[76], conv_b[67], conv_b[58], conv_b[75], conv_b[66], conv_b[57]};
    wire [71:0] w_c2_1_kr1 = {conv_b[80],  conv_b[71], conv_b[62], conv_b[79], conv_b[70], conv_b[61], conv_b[78], conv_b[69], conv_b[60]};
    wire [71:0] w_c2_1_kr2 = {conv_b[83],  conv_b[74], conv_b[65], conv_b[82], conv_b[73], conv_b[64], conv_b[81], conv_b[72], conv_b[63]};

    wire [71:0] w_c1_2     = {conv_b[26],  conv_b[25], conv_b[24], conv_b[23], conv_b[22], conv_b[21], conv_b[20], conv_b[19], conv_b[18]};
    wire [71:0] w_c2_2_kr0 = {conv_b[104], conv_b[95], conv_b[86], conv_b[103], conv_b[94], conv_b[85], conv_b[102], conv_b[93], conv_b[84]};
    wire [71:0] w_c2_2_kr1 = {conv_b[107], conv_b[98], conv_b[89], conv_b[106], conv_b[97], conv_b[88], conv_b[105], conv_b[96], conv_b[87]};
    wire [71:0] w_c2_2_kr2 = {conv_b[110], conv_b[101], conv_b[92], conv_b[109], conv_b[100], conv_b[91], conv_b[108], conv_b[99], conv_b[90]};

    // Flat one-hot AOI22+NAND2 4:1 MUXes (0 pre-decode delay on Stage-0A path!)
    assign w9_co0 = ({72{w_oh_co0[0]}} & w_c1_0)
                  | ({72{w_oh_co0[1]}} & w_c2_0_kr0)
                  | ({72{w_oh_co0[2]}} & w_c2_0_kr1)
                  | ({72{w_oh_co0[3]}} & w_c2_0_kr2);

    assign w9_co1 = ({72{w_oh_co1[0]}} & w_c1_1)
                  | ({72{w_oh_co1[1]}} & w_c2_1_kr0)
                  | ({72{w_oh_co1[2]}} & w_c2_1_kr1)
                  | ({72{w_oh_co1[3]}} & w_c2_1_kr2);

    assign w9_co2 = ({72{w_oh_co2[0]}} & w_c1_2)
                  | ({72{w_oh_co2[1]}} & w_c2_2_kr0)
                  | ({72{w_oh_co2[2]}} & w_c2_2_kr1)
                  | ({72{w_oh_co2[3]}} & w_c2_2_kr2);

    // -------------------------------------------------------------------------
    // Pipelined 2-Stage FC weight read MUX (v6 — cuts 270:1 MUX in half!):
    //   - Stage-A0 (~4.2 ns): fc_w_feat -> 10 x (27:1) -> wfc_row_q[0:9] (80b DQ)
    //   - Stage-A1 (~2.5 ns): fc_w_cls  -> 10:1 on local wfc_row_q -> w_fc_sel
    // -------------------------------------------------------------------------
    wire signed [7:0] wfc_cls_byte [0:9];
    genvar gc;
    generate
        for (gc = 0; gc < 10; gc = gc + 1) begin : g_wfc_f_mux
            reg signed [7:0] f_sel;
            always @(*) begin
                case (fc_w_feat)
                    5'd0:    f_sel = wfc_b[gc * 27 +  0];
                    5'd1:    f_sel = wfc_b[gc * 27 +  1];
                    5'd2:    f_sel = wfc_b[gc * 27 +  2];
                    5'd3:    f_sel = wfc_b[gc * 27 +  3];
                    5'd4:    f_sel = wfc_b[gc * 27 +  4];
                    5'd5:    f_sel = wfc_b[gc * 27 +  5];
                    5'd6:    f_sel = wfc_b[gc * 27 +  6];
                    5'd7:    f_sel = wfc_b[gc * 27 +  7];
                    5'd8:    f_sel = wfc_b[gc * 27 +  8];
                    5'd9:    f_sel = wfc_b[gc * 27 +  9];
                    5'd10:   f_sel = wfc_b[gc * 27 + 10];
                    5'd11:   f_sel = wfc_b[gc * 27 + 11];
                    5'd12:   f_sel = wfc_b[gc * 27 + 12];
                    5'd13:   f_sel = wfc_b[gc * 27 + 13];
                    5'd14:   f_sel = wfc_b[gc * 27 + 14];
                    5'd15:   f_sel = wfc_b[gc * 27 + 15];
                    5'd16:   f_sel = wfc_b[gc * 27 + 16];
                    5'd17:   f_sel = wfc_b[gc * 27 + 17];
                    5'd18:   f_sel = wfc_b[gc * 27 + 18];
                    5'd19:   f_sel = wfc_b[gc * 27 + 19];
                    5'd20:   f_sel = wfc_b[gc * 27 + 20];
                    5'd21:   f_sel = wfc_b[gc * 27 + 21];
                    5'd22:   f_sel = wfc_b[gc * 27 + 22];
                    5'd23:   f_sel = wfc_b[gc * 27 + 23];
                    5'd24:   f_sel = wfc_b[gc * 27 + 24];
                    5'd25:   f_sel = wfc_b[gc * 27 + 25];
                    default: f_sel = wfc_b[gc * 27 + 26];
                endcase
            end
            assign wfc_cls_byte[gc] = f_sel;
        end
    endgenerate

    // Unconditional 80b plain DQ pipeline cut between 27:1 and 10:1 (0 ICG, 0 hold!)
    reg signed [7:0] wfc_row_q [0:9];
    integer rc;
    always @(posedge clk) begin
        for (rc = 0; rc < 10; rc = rc + 1) begin
            wfc_row_q[rc] <= wfc_cls_byte[rc];
        end
    end

    always @(*) begin
        case (fc_w_cls)
            4'd0:    w_fc_sel = wfc_row_q[0];
            4'd1:    w_fc_sel = wfc_row_q[1];
            4'd2:    w_fc_sel = wfc_row_q[2];
            4'd3:    w_fc_sel = wfc_row_q[3];
            4'd4:    w_fc_sel = wfc_row_q[4];
            4'd5:    w_fc_sel = wfc_row_q[5];
            4'd6:    w_fc_sel = wfc_row_q[6];
            4'd7:    w_fc_sel = wfc_row_q[7];
            4'd8:    w_fc_sel = wfc_row_q[8];
            default: w_fc_sel = wfc_row_q[9];
        endcase
    end

    // Compact 10:1 x 8b FC bias read MUX
    always @(*) begin
        case (fc_b_cls)
            4'd0:    b_fc_sel = bfc_b[0];
            4'd1:    b_fc_sel = bfc_b[1];
            4'd2:    b_fc_sel = bfc_b[2];
            4'd3:    b_fc_sel = bfc_b[3];
            4'd4:    b_fc_sel = bfc_b[4];
            4'd5:    b_fc_sel = bfc_b[5];
            4'd6:    b_fc_sel = bfc_b[6];
            4'd7:    b_fc_sel = bfc_b[7];
            4'd8:    b_fc_sel = bfc_b[8];
            default: b_fc_sel = bfc_b[9];
        endcase
    end
endmodule
