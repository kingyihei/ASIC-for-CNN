// =============================================================================
// Testbench : tb_cnn_top (Unified RTL / DC Gate-Level / ICC Post-Route SDF + SAIF)
// Notes     :
//   - Samples out_valid / out_data on negedge clk (half-cycle after posedge clk),
//     making it immune to CTS insertion delay in SDF back-annotated simulations.
//   - Drives inputs on negedge clk (full half-cycle setup & hold margin).
//   - Plusargs:
//       +VEC_DIR=sim_vectors   (default: sim_vectors)
//       +MAX_FRAMES=100        (1..100, default: 100)
//       +FAST_ONLY=1           (run only Zero-Skip ON public frames — ideal for SAIF)
//       +SAIF_OUT=file.saif    (output path when compiled with +define+DUMP_SAIF)
//   - Compile defines:
//       +define+CLK_PERIOD=8.0
//       +define+SDF_FILE="reports/icc_54mac_8.0ns/cnn_top_postroute.sdf"
//       +define+DUMP_SAIF
// =============================================================================
`timescale 1ns/1ps

`ifndef CLK_PERIOD
`define CLK_PERIOD 8.0
`endif

module tb_cnn_top;
    localparam MAX_PUBLIC  = 100;
    localparam NUM_STRESS  = 6;
    localparam real HALF_CLK = (`CLK_PERIOD) / 2.0;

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

`ifdef SDF_FILE
    initial begin
        $display("INFO: Annotating SDF: %s", `SDF_FILE);
        $sdf_annotate(`SDF_FILE, dut, , , "MAXIMUM");
    end
`endif

    always #(HALF_CLK) clk = ~clk;

    reg [15:0] init_words   [0:61];
    reg [15:0] pub_imgs     [0:MAX_PUBLIC*392-1];
    reg [15:0] pub_wfcs     [0:MAX_PUBLIC*135-1];
    reg [3:0]  pub_exp_nib  [0:MAX_PUBLIC*31-1];

    reg [15:0] str_inits    [0:NUM_STRESS*62-1];
    reg [15:0] str_imgs     [0:NUM_STRESS*392-1];
    reg [15:0] str_wfcs     [0:NUM_STRESS*135-1];
    reg [3:0]  str_exp_nib  [0:NUM_STRESS*31-1];

    integer cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    reg        chk_enable = 1'b0;
    reg        chk_is_stress = 1'b0;
    integer    chk_frame_idx = 0;
    integer    chk_nib_cnt = 0;
    integer    chk_frames_done = 0;
    integer    chk_total_nibbles = 0;
    integer    last_frame_end_cyc = 0;

    reg [3:0] exp_n;

    // Sample outputs safely at negedge clk (half-cycle after launch posedge)
    always @(negedge clk) begin
        if (rst_n && chk_enable) begin
            if (out_valid === 1'b1) begin
                if (chk_is_stress)
                    exp_n = str_exp_nib[chk_frame_idx * 31 + chk_nib_cnt];
                else
                    exp_n = pub_exp_nib[chk_frame_idx * 31 + chk_nib_cnt];

                if (out_data !== exp_n) begin
                    $display("FAIL [stress=%0d frame=%0d nib=%0d cyc=%0d]: got 0x%1h, expected 0x%1h",
                             chk_is_stress, chk_frame_idx, chk_nib_cnt, cyc, out_data, exp_n);
                    $fatal(1, "Output nibble mismatch!");
                end

                chk_nib_cnt = chk_nib_cnt + 1;
                chk_total_nibbles = chk_total_nibbles + 1;

                if (chk_nib_cnt == 31) begin
                    chk_nib_cnt = 0;
                    chk_frame_idx = chk_frame_idx + 1;
                    chk_frames_done = chk_frames_done + 1;
                    last_frame_end_cyc = cyc;
                end
            end else if (out_valid === 1'bx || out_valid === 1'bz) begin
                $display("FAIL [stress=%0d frame=%0d cyc=%0d]: out_valid is X/Z!",
                         chk_is_stress, chk_frame_idx, cyc);
                $fatal(1, "out_valid X/Z!");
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
            while (in_ready !== 1'b1) @(posedge clk);
        end
    endtask

    task automatic do_reset;
        begin
            @(negedge clk);
            rst_n    = 1'b0;
            in_valid = 1'b0;
            in_ctrl  = 3'b000;
            chk_enable = 1'b0;
            chk_nib_cnt = 0;
            chk_frame_idx = 0;
            chk_frames_done = 0;
            repeat (4) @(negedge clk);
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

    task automatic run_public_frames(
        input integer n_frames,
        input reg     disable_skip,
        input integer max_bubble,
        input reg     record_saif,
        input string  saif_path,
        input string  tag
    );
        integer f, w, b, start_c, end_c;
        begin
            do_reset();
            in_ctrl = {1'b0, disable_skip, 1'b0};
            load_pub_weights();

            chk_is_stress   = 1'b0;
            chk_frame_idx   = 0;
            chk_nib_cnt     = 0;
            chk_frames_done = 0;
            chk_enable      = 1'b1;

`ifdef DUMP_SAIF
            if (record_saif) begin
                $display("INFO: Starting SAIF toggle capture -> %s (%0d frames)", saif_path, n_frames);
                $set_toggle_region(tb_cnn_top.dut);
                $toggle_start();
            end
`endif

            start_c = cyc;
            for (f = 0; f < n_frames; f = f + 1) begin
                for (w = 0; w < 392; w = w + 1) begin
                    b = (max_bubble > 0) ? ($urandom % (max_bubble + 1)) : 0;
                    send_word(2'b00, pub_imgs[f*392 + w], b);
                end

                // Direction A: req_fc_w rises on the 392nd image handshake posedge ->
                // zero-gap streaming directly into 135 FC weight words!
                for (w = 0; w < 135; w = w + 1) begin
                    b = (max_bubble > 0) ? ($urandom % (max_bubble + 1)) : 0;
                    send_word(2'b10, pub_wfcs[f*135 + w], b);
                end
            end
            @(negedge clk);
            in_valid = 1'b0;

            while (chk_frames_done < n_frames) @(posedge clk);
            end_c = last_frame_end_cyc;
            chk_enable = 1'b0;

`ifdef DUMP_SAIF
            if (record_saif) begin
                $toggle_stop();
                $toggle_report(saif_path, 1.0e-9, tb_cnn_top.dut);
                $display("INFO: SAIF toggle report written -> %s", saif_path);
            end
`endif

            $display("[PASS] %-34s | %0d frames = %0d cycles | avg = %0.2f cyc/img",
                     tag, n_frames, (end_c - start_c), (end_c - start_c) * 1.0 / n_frames);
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

                while (req_fc_w !== 1'b1) @(posedge clk);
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
            @(negedge clk);
            rst_n = 1'b0;
            repeat (3) @(negedge clk);
            if (out_valid !== 1'b0) $fatal(1, "Reset failed to clear out_valid!");
            rst_n = 1'b1;

            load_pub_weights();
            chk_is_stress   = 1'b0;
            chk_frame_idx   = 0;
            chk_nib_cnt     = 0;
            chk_frames_done = 0;
            chk_enable      = 1'b1;

            for (w = 0; w < 392; w = w + 1) send_word(2'b00, pub_imgs[w], 0);
            @(negedge clk); in_valid = 1'b0;
            while (req_fc_w !== 1'b1) @(posedge clk);
            for (w = 0; w < 135; w = w + 1) send_word(2'b10, pub_wfcs[w], 0);
            @(negedge clk); in_valid = 1'b0;
            while (chk_frames_done < 1) @(posedge clk);
            chk_enable = 1'b0;
            $display("[PASS] Mid-frame async reset recovery + Image #0 replay passed");
        end
    endtask

    string  vec_dir;
    string  saif_out;
    integer max_frames;
    integer fast_only;

    initial begin
        if (!$value$plusargs("VEC_DIR=%s", vec_dir))       vec_dir    = "sim_vectors";
        if (!$value$plusargs("SAIF_OUT=%s", saif_out))     saif_out   = "cnn_activity.saif";
        if (!$value$plusargs("MAX_FRAMES=%d", max_frames)) max_frames = MAX_PUBLIC;
        if (!$value$plusargs("FAST_ONLY=%d", fast_only))   fast_only  = 0;
        if (max_frames > MAX_PUBLIC) max_frames = MAX_PUBLIC;

        $readmemh({vec_dir, "/pub_init.hex"},    init_words);
        $readmemh({vec_dir, "/pub_imgs.hex"},    pub_imgs);
        $readmemh({vec_dir, "/pub_wfcs.hex"},    pub_wfcs);
        $readmemh({vec_dir, "/pub_exp_nib.hex"}, pub_exp_nib);
        $readmemh({vec_dir, "/str_inits.hex"},   str_inits);
        $readmemh({vec_dir, "/str_imgs.hex"},    str_imgs);
        $readmemh({vec_dir, "/str_wfcs.hex"},    str_wfcs);
        $readmemh({vec_dir, "/str_exp_nib.hex"}, str_exp_nib);

        $display("======================================================================");
        $display(" tb_cnn_top | CLK_PERIOD=%0.2f ns | MAX_FRAMES=%0d | FAST_ONLY=%0d",
                 `CLK_PERIOD, max_frames, fast_only);
        $display("======================================================================");

        run_public_frames(max_frames, 1'b0, 0, 1'b1, saif_out, "Public (Zero-Skip ON)");

        if (!fast_only) begin
            run_public_frames(max_frames, 1'b1, 0, 1'b0, "", "Public (Zero-Skip OFF)");
            run_public_frames(max_frames, 1'b0, 2, 1'b0, "", "Public (Zero-Skip ON+Bubbles)");
            run_stress_suite();
            run_mid_frame_reset_test();
        end

        $display("======================================================================");
        $display("ALL TESTS PASSED! Total verified output nibbles = %0d (0 errors)", chk_total_nibbles);
        $display("======================================================================");
        $finish;
    end

    initial begin
        #100000000;
        $fatal(1, "Simulation timeout!");
    end
endmodule
