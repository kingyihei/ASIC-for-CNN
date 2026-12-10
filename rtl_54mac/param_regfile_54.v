// =============================================================================
// Module : param_regfile_54 (v2 — One-Hot 4:1 Weight MUX, Zero Pre-Decode!)
// Role   : 124-byte (992-bit, NO async reset) shift-loaded weight & bias storage
//          with 3 independent flat one-hot 4:1 weight read MUXes for 54-MAC core.
// v2 PPA :
//   - Driven directly by pre-decoded 4-bit one-hot FF selectors w_oh_co0/1/2
//     (bit0=Conv1, bit1=Conv2_kr0, bit2=Conv2_kr1, bit3=Conv2_kr2), eliminating
//     the IN+NOR2 binary-to-onehot decode stages right on the #1 critical path!
// =============================================================================
module param_regfile_54 (
    input  wire        clk,
    input  wire        w_we,
    input  wire [15:0] in_data,

    // Replicated pure-FF 4-bit ONE-HOT selectors
    input  wire [3:0]  w_oh_co0,
    input  wire [3:0]  w_oh_co1,
    input  wire [3:0]  w_oh_co2,

    // FC Stage-B class bias selector
    input  wire [3:0]  b_fc_cls,

    // 3 x 72-bit parallel weight outputs (shared by Engine A & Engine B)
    output wire [71:0] w9_co0,
    output wire [71:0] w9_co1,
    output wire [71:0] w9_co2,

    // Hardwired Conv1 & Conv2 biases (3 x 8-bit each)
    output wire [23:0] b_conv1_flat,
    output wire [23:0] b_conv2_flat,
    output wire [20:0] bias_only_c1_flat,
    output reg  signed [7:0] b_fc_sel
);
    // Byte map after 62 shift cycles:
    //   [  0 ..  26] : w_conv1[co=0..2][k=0..8]           (27B)
    //   [ 27 ..  29] : b_conv1[co=0..2]                   ( 3B)
    //   [ 30 .. 110] : w_conv2[co][ci][kr][kc]            (81B)
    //   [111 .. 113] : b_conv2[co=0..2]                   ( 3B)
    //   [114 .. 123] : b_fc[cls=0..9]                     (10B)
    reg signed [7:0] sr [0:123];

    integer i;
    always @(posedge clk) begin
        if (w_we) begin
            for (i = 0; i < 122; i = i + 1) begin
                sr[i] <= sr[i + 2];
            end
            sr[122] <= $signed(in_data[7:0]);
            sr[123] <= $signed(in_data[15:8]);
        end
    end

    // Hardwired Conv1/Conv2 biases & zero-DFF bias_only_c1
    assign b_conv1_flat = {sr[29],  sr[28],  sr[27]};
    assign b_conv2_flat = {sr[113], sr[112], sr[111]};

    wire [6:0] bz0 = sr[27][7] ? 7'd0 : {5'd0, sr[27][6:5]};
    wire [6:0] bz1 = sr[28][7] ? 7'd0 : {5'd0, sr[28][6:5]};
    wire [6:0] bz2 = sr[29][7] ? 7'd0 : {5'd0, sr[29][6:5]};
    assign bias_only_c1_flat = {bz2, bz1, bz0};

    // Constant wire slices
    wire [71:0] w_c1_0     = {sr[8],   sr[7],  sr[6],  sr[5],  sr[4],  sr[3],  sr[2],  sr[1],  sr[0]};
    wire [71:0] w_c2_0_kr0 = {sr[50],  sr[41], sr[32], sr[49], sr[40], sr[31], sr[48], sr[39], sr[30]};
    wire [71:0] w_c2_0_kr1 = {sr[53],  sr[44], sr[35], sr[52], sr[43], sr[34], sr[51], sr[42], sr[33]};
    wire [71:0] w_c2_0_kr2 = {sr[56],  sr[47], sr[38], sr[55], sr[46], sr[37], sr[54], sr[45], sr[36]};

    wire [71:0] w_c1_1     = {sr[17],  sr[16], sr[15], sr[14], sr[13], sr[12], sr[11], sr[10], sr[9]};
    wire [71:0] w_c2_1_kr0 = {sr[77],  sr[68], sr[59], sr[76], sr[67], sr[58], sr[75], sr[66], sr[57]};
    wire [71:0] w_c2_1_kr1 = {sr[80],  sr[71], sr[62], sr[79], sr[70], sr[61], sr[78], sr[69], sr[60]};
    wire [71:0] w_c2_1_kr2 = {sr[83],  sr[74], sr[65], sr[82], sr[73], sr[64], sr[81], sr[72], sr[63]};

    wire [71:0] w_c1_2     = {sr[26],  sr[25], sr[24], sr[23], sr[22], sr[21], sr[20], sr[19], sr[18]};
    wire [71:0] w_c2_2_kr0 = {sr[104], sr[95], sr[86], sr[103], sr[94], sr[85], sr[102], sr[93], sr[84]};
    wire [71:0] w_c2_2_kr1 = {sr[107], sr[98], sr[89], sr[106], sr[97], sr[88], sr[105], sr[96], sr[87]};
    wire [71:0] w_c2_2_kr2 = {sr[110], sr[101], sr[92], sr[109], sr[100], sr[91], sr[108], sr[99], sr[90]};

    // Flat one-hot AOI22+NAND2 4:1 MUXes (0 pre-decode delay!)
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

    // FC bias 10:1 MUX (non-critical Stage-B path)
    always @(*) begin
        case (b_fc_cls)
            4'd0:    b_fc_sel = sr[114];
            4'd1:    b_fc_sel = sr[115];
            4'd2:    b_fc_sel = sr[116];
            4'd3:    b_fc_sel = sr[117];
            4'd4:    b_fc_sel = sr[118];
            4'd5:    b_fc_sel = sr[119];
            4'd6:    b_fc_sel = sr[120];
            4'd7:    b_fc_sel = sr[121];
            4'd8:    b_fc_sel = sr[122];
            default: b_fc_sel = sr[123];
        endcase
    end
endmodule
