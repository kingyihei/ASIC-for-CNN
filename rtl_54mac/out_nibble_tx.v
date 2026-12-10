// =============================================================================
// Module : out_nibble_tx (v2 — Shift-Register Score Readout, ZERO 10:1 MUX!)
// Role   : Autonomous 31-cycle continuous 4-bit nibble transmitter (no gaps).
//          - Cycle 0    : best_digit (4-bit unsigned 0..9)
//          - Cycles 1..30: class 0..9 S12 scores, [11:8] -> [7:4] -> [3:0]
// v2 PPA :
//   - Emits out_adv_cls on nib_cnt==2 so fc_stream_unit_54 simply shifts
//     fc_scores_sr[0..9] -> eliminates 10:1 x 12-bit read MUX!
// =============================================================================
module out_nibble_tx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        out_start,
    input  wire [3:0]  best_digit,
    input  wire [11:0] out_score_s12,
    output wire        out_adv_cls,
    output reg  [3:0]  out_data,
    output reg         out_valid,
    output wire        out_busy
);
    reg       active;
    reg [3:0] cls_cnt;
    reg [1:0] nib_cnt;

    assign out_busy    = active;
    assign out_adv_cls = active && (nib_cnt == 2'd2);

    reg [3:0] nib_sel;
    always @(*) begin
        case (nib_cnt)
            2'd0:    nib_sel = out_score_s12[11:8];
            2'd1:    nib_sel = out_score_s12[7:4];
            default: nib_sel = out_score_s12[3:0];
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active    <= 1'b0;
            cls_cnt   <= 4'd0;
            nib_cnt   <= 2'd0;
            out_valid <= 1'b0;
            out_data  <= 4'd0;
        end else begin
            if (out_start) begin
                active    <= 1'b1;
                cls_cnt   <= 4'd0;
                nib_cnt   <= 2'd0;
                out_valid <= 1'b1;
                out_data  <= best_digit;
            end else if (active) begin
                out_valid <= 1'b1;
                out_data  <= nib_sel;
                if (nib_cnt == 2'd2) begin
                    nib_cnt <= 2'd0;
                    if (cls_cnt == 4'd9) begin
                        active  <= 1'b0;
                        cls_cnt <= 4'd0;
                    end else begin
                        cls_cnt <= cls_cnt + 4'd1;
                    end
                end else begin
                    nib_cnt <= nib_cnt + 2'd1;
                end
            end else begin
                out_valid <= 1'b0;
                out_data  <= 4'd0;
            end
        end
    end
endmodule
