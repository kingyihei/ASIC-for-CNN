// =============================================================================
// Testbench : tb_cnn_top (for rtl_54mac)
// Verifies  :
//   1. 100 public MNIST frames (true zero-gap back-to-back overlapped streaming,
//      Zero-Skip ON -> ~533.7 cycles/img!)
//   2. 100 public MNIST frames (Zero-Skip OFF -> 560.3 cycles/img deterministic!)
//   3. 100 public MNIST frames (Zero-Skip ON + random 0..2 input valid bubbles)
//   4. 6 directed extreme stress cases (all-0, all-255, checkerboard, tie-break,
//      dense random class-9 winner)
//   5. Mid-frame async rst_n recovery + Image #0 replay
// Checks ALL 31 continuous output nibbles (digit + 10 x S12 scores) with 0 gaps!
// =============================================================================
`timescale 1ns/1ps

module tb_cnn_top;
    localparam MAX_PUBLIC = 100;
    localparam NUM_STRESS = 6;

    reg         clk      = 1'b0;
    reg         rst_n    = 1'b0;
    reg         in_valid = 1'b0;
    reg  [1:0]  in_type  = 2'b00;
    reg  [2:0]  in_ctrl  = 3'b000;
    reg  [15:0] in_data  = 16'd0;
    wire [3:0]  out_data;
    wire        out_valid;
    wire [1:0]  out_ctrl;

    wire in_ready = out_ctrl[0];
    wire req_fc_w = out_ctrl[1];

    cnn_top dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (in_valid),
        .in_type   (in_type),
        .in_ctrl   (in_ctrl),
        .in_data   (in_data),
        .out_data  (out_data),
        .out_valid (out_valid),
        .out_ctrl  (out_ctrl)
    );

    always #5 clk = ~clk; // 100 MHz functional clock

    reg [15:0] init_words  [0:61];
    reg [15:0] pub_imgs    [0:MAX_PUBLIC*392-1];
    reg [15:0] pub_wfcs    [0:MAX_PUBLIC*135-1];
    reg [3:0]  pub_exp_nib [0:MAX_PUBLIC*31-1];

    reg [15:0] str_inits   [0:NUM_STRESS*62-1];
    reg [15:0] str_imgs    [0:NUM_STRESS*392-1];
    reg [15:0] str_wfcs    [0:NUM_STRESS*135-1];
    reg [3:0]  str_exp_nib [0:NUM_STRESS*31-1];

    integer cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    // Autonomous output checker (runs concurrently with next-frame RX!)
    reg     chk_enable        = 1'b0;
    reg     chk_is_stress     = 1'b0;
    integer chk_frame_idx     = 0;
    integer chk_nib_cnt       = 0;
    integer chk_frames_done   = 0;
    integer chk_total_nibbles = 0;
    integer last_frame_end_cyc = 0;

    reg [3:0] exp_n;
    always @(posedge clk) begin
        #1;
        if (rst_n && chk_enable) begin
            if (out_valid) begin
                if (chk_is_stress)
                    exp_n = str_exp_nib[chk_frame_idx * 31 + chk_nib_cnt];
                else
                    exp_n = pub_exp_nib[chk_frame_idx * 31 + chk_nib_cnt];

                if (out_data !== exp_n) begin
                    $display("FAIL [stress=%0d frame=%0d nib=%0d cyc=%0d]: got 0x%1h, expected 0x%1h",
                             chk_is_stress, chk_frame_idx, chk_nib_cnt, cyc, out_data, exp_n);
                    $fatal(1, "Output nibble mismatch!");
                end

                chk_nib_cnt       = chk_nib_cnt + 1;
                chk_total_nibbles = chk_total_nibbles + 1;

                if (chk_nib_cnt == 31) begin
                    chk_nib_cnt        = 0;
                    chk_frame_idx      = chk_frame_idx + 1;
                    chk_frames_done    = chk_frames_done + 1;
                    last_frame_end_cyc = cyc;
                end
            end else if (chk_nib_cnt > 0) begin
                $display("FAIL [stress=%0d frame=%0d]: out_valid dropped mid-frame after %0d nibbles!",
                         chk_is_stress, chk_frame_idx, chk_nib_cnt);
                $fatal(1, "Non-continuous out_valid!");
            end
        end
    end

    task automatic send_word(input [1:0] kind, input [15:0] val, input integer bubbles);
        integer g;
        begin
            for (g = 0; g < bubbles; g = g + 1) begin
                @(negedge clk);
                in_valid = 1'b0;
            end
            @(negedge clk);
            in_type  = kind;
            in_data  = val;
            in_valid = 1'b1;
            @(posedge clk);
            while (!in_ready) @(posedge clk);
        end
    endtask

    task automatic do_reset;
        begin
            @(negedge clk);
            rst_n           = 1'b0;
            in_valid        = 1'b0;
            in_ctrl         = 3'b000;
            chk_enable      = 1'b0;
            chk_nib_cnt     = 0;
            chk_frame_idx   = 0;
            chk_frames_done = 0;
            repeat (3) @(negedge clk);
            rst_n = 1'b1;
        end
    endtask

    task automatic load_pub_weights;
        integer i;
        begin
            for (i = 0; i < 62; i = i + 1)
                send_word(2'b01, init_words[i], 0);
            @(negedge clk);
            in_valid = 1'b0;
        end
    endtask

    task automatic run_100_public(input reg disable_skip, input integer max_bubble, input string tag);
        integer f, w, b, start_c, end_c, steady_end_c;
        begin
            do_reset();
            in_ctrl = {1'b0, disable_skip, 1'b0};
            load_pub_weights();

            chk_is_stress   = 1'b0;
            chk_frame_idx   = 0;
            chk_nib_cnt     = 0;
            chk_frames_done = 0;
            chk_enable      = 1'b1;

            start_c = cyc;
            for (f = 0; f < MAX_PUBLIC; f = f + 1) begin
                // Stream 392 image words
                for (w = 0; w < 392; w = w + 1) begin
                    b = (max_bubble > 0) ? ($urandom % (max_bubble + 1)) : 0;
                    send_word(2'b00, pub_imgs[f*392 + w], b);
                end

                // Direction A: zero-gap Image -> FC handoff!
                // Wait only if req_fc_w is not already asserted after 392nd handshake
                #1;
                if (!req_fc_w) begin
                    @(negedge clk);
                    in_valid = 1'b0;
                    while (!req_fc_w) begin
                        @(posedge clk);
                        #1;
                    end
                end

                // Stream 135 FC weight words immediately!
                for (w = 0; w < 135; w = w + 1) begin
                    b = (max_bubble > 0) ? ($urandom % (max_bubble + 1)) : 0;
                    send_word(2'b10, pub_wfcs[f*135 + w], b);
                end
            end
            @(negedge clk);
            in_valid = 1'b0;
            steady_end_c = cyc;

            // Wait for final frame's 31 nibbles to finish
            while (chk_frames_done < MAX_PUBLIC) @(posedge clk);
            end_c = last_frame_end_cyc;
            chk_enable = 1'b0;

            $display("[PASS] %-34s | steady = %0.2f cyc/img | 100-frame incl tail = %0d (%0.2f cyc/img)",
                     tag,
                     (steady_end_c - start_c) * 1.0 / MAX_PUBLIC,
                     (end_c - start_c),
                     (end_c - start_c) * 1.0 / MAX_PUBLIC);
        end
    endtask

    task automatic run_stress_suite;
        integer s, w, b;
        begin
            for (s = 0; s < NUM_STRESS; s = s + 1) begin
                do_reset();
                in_ctrl = 3'b000;
                for (w = 0; w < 62; w = w + 1)
                    send_word(2'b01, str_inits[s*62 + w], (s % 2));
                @(negedge clk);
                in_valid = 1'b0;

                chk_is_stress   = 1'b1;
                chk_frame_idx   = s;
                chk_nib_cnt     = 0;
                chk_frames_done = 0;
                chk_enable      = 1'b1;

                for (w = 0; w < 392; w = w + 1) begin
                    b = (s == 0 || s == 3 || s == 4) ? ($urandom % 3) : 0;
                    send_word(2'b00, str_imgs[s*392 + w], b);
                end
                @(negedge clk);
                in_valid = 1'b0;

                while (!req_fc_w) begin
                    @(posedge clk);
                    #1;
                end

                for (w = 0; w < 135; w = w + 1) begin
                    b = (s == 0 || s == 3 || s == 4) ? ($urandom % 3) : 0;
                    send_word(2'b10, str_wfcs[s*135 + w], b);
                end
                @(negedge clk);
                in_valid = 1'b0;

                while (chk_frames_done < 1) @(posedge clk);
                chk_enable = 1'b0;
            end
            $display("[PASS] Directed extreme + bubble stress suite: %0d/%0d passed (0 errors)",
                     NUM_STRESS, NUM_STRESS);
        end
    endtask

    task automatic run_mid_frame_reset_test;
        integer w;
        begin
            do_reset();
            load_pub_weights();
            for (w = 0; w < 120; w = w + 1)
                send_word(2'b00, pub_imgs[w], 0);
            @(negedge clk);
            in_valid = 1'b0;
            repeat (10) @(posedge clk);
            rst_n = 1'b0;
            #1;
            if (out_valid !== 1'b0) $fatal(1, "Reset failed to clear out_valid!");
            repeat (3) @(negedge clk);
            rst_n = 1'b1;

            load_pub_weights();
            chk_is_stress   = 1'b0;
            chk_frame_idx   = 0;
            chk_nib_cnt     = 0;
            chk_frames_done = 0;
            chk_enable      = 1'b1;

            for (w = 0; w < 392; w = w + 1) send_word(2'b00, pub_imgs[w], 0);
            @(negedge clk); in_valid = 1'b0;
            while (!req_fc_w) begin
                @(posedge clk);
                #1;
            end
            for (w = 0; w < 135; w = w + 1) send_word(2'b10, pub_wfcs[w], 0);
            @(negedge clk); in_valid = 1'b0;
            while (chk_frames_done < 1) @(posedge clk);
            chk_enable = 1'b0;
            $display("[PASS] Mid-frame async reset recovery + Image #0 replay passed");
        end
    endtask

    string vec_dir;
    initial begin
        if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "sim_vectors";
        $readmemh({vec_dir, "/pub_init.hex"},    init_words);
        $readmemh({vec_dir, "/pub_imgs.hex"},    pub_imgs);
        $readmemh({vec_dir, "/pub_wfcs.hex"},    pub_wfcs);
        $readmemh({vec_dir, "/pub_exp_nib.hex"}, pub_exp_nib);
        $readmemh({vec_dir, "/str_inits.hex"},   str_inits);
        $readmemh({vec_dir, "/str_imgs.hex"},    str_imgs);
        $readmemh({vec_dir, "/str_wfcs.hex"},    str_wfcs);
        $readmemh({vec_dir, "/str_exp_nib.hex"}, str_exp_nib);

        run_100_public(1'b0, 0, "100 Public (Zero-Skip ON)");
        run_100_public(1'b1, 0, "100 Public (Zero-Skip OFF)");
        run_100_public(1'b0, 2, "100 Public (Zero-Skip ON+Bubbles)");
        run_stress_suite();
        run_mid_frame_reset_test();

        $display("======================================================================");
        $display("ALL RTL_54MAC TESTS PASSED! Verified output nibbles = %0d (0 errors)", chk_total_nibbles);
        $display("======================================================================");
        $finish;
    end

    initial begin
        #50000000;
        $fatal(1, "Simulation timeout!");
    end
endmodule
