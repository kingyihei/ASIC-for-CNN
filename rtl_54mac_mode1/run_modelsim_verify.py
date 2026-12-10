"""Generate Mode-1 hex vectors and run full ModelSim RTL verification for rtl_54mac_mode1."""
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

RTL_DIR = Path(__file__).resolve().parent
DATA_DIR = next(
    (p / "input_expected_data" for p in RTL_DIR.parents if (p / "input_expected_data").exists()),
    RTL_DIR.parent / "input_expected_data",
)
SIM_DIR = next(
    (p for p in RTL_DIR.parents if (p / "sim_54mac_cycle_accurate.py").exists()),
    RTL_DIR.parent,
)

sys.path.insert(0, str(SIM_DIR))
from sim_54mac_cycle_accurate import load_int_lines, s8_to_u8, pack_u16_stream, sw_reference_cnn


def write_hex(path: Path, vals, width_bits: int):
    mask = (1 << width_bits) - 1
    digits = (width_bits + 3) // 4
    path.write_text("".join(f"{v & mask:0{digits}x}\n" for v in vals), encoding="ascii")


def generate_vectors(vec_dir: Path):
    vec_dir.mkdir(parents=True, exist_ok=True)
    w_c1 = load_int_lines(str(DATA_DIR / "input/w_conv1_s8.txt"))[0]
    b_c1 = load_int_lines(str(DATA_DIR / "input/b_conv1_s8.txt"))[0]
    w_c2 = load_int_lines(str(DATA_DIR / "input/w_conv2_s8.txt"))[0]
    b_c2 = load_int_lines(str(DATA_DIR / "input/b_conv2_s8.txt"))[0]
    b_fc = load_int_lines(str(DATA_DIR / "input/b_fc_s8.txt"))[0]
    imgs = load_int_lines(str(DATA_DIR / "input/image_u8.txt"))
    wfcs = load_int_lines(str(DATA_DIR / "input/w_fc_s8.txt"))
    exp_nibs = load_int_lines(str(DATA_DIR / "expected/out_nibbles_u4.txt"))

    # Mode-1 weight streams:
    #   - Conv stream (in_type=01): w_conv1(27) + b_conv1(3) + w_conv2(81) + b_conv2(3) = 114B = 57 words
    #   - FC stream   (in_type=10): w_fc(270) + b_fc(10) = 280B = 140 words
    pub_conv_words = pack_u16_stream([s8_to_u8(x) for x in (w_c1 + b_c1 + w_c2 + b_c2)])
    pub_fc_words = pack_u16_stream([s8_to_u8(x) for x in (wfcs[0] + b_fc)])
    pub_img_words = [w for img in imgs for w in pack_u16_stream(img)]
    pub_exp_flat = [n for row in exp_nibs for n in row]

    assert len(pub_conv_words) == 57
    assert len(pub_fc_words) == 140

    write_hex(vec_dir / "pub_conv_w.hex", pub_conv_words, 16)
    write_hex(vec_dir / "pub_fc_w.hex", pub_fc_words, 16)
    write_hex(vec_dir / "pub_imgs.hex", pub_img_words, 16)
    write_hex(vec_dir / "pub_exp_nib.hex", pub_exp_flat, 4)

    rng = random.Random(20261205)
    # Adversarial FIFO stress image: rows 0..12 100% dense (255), rows 13..27 100% zero
    adv_dense_top = [255 if r <= 12 else 0 for r in range(28) for _ in range(28)]

    stress = [
        (imgs[0], w_c1, b_c1, w_c2, b_c2, wfcs[0], b_fc),
        ([0] * 784, [-128] * 27, [-128, 0, 127], [-128] * 81, [-128, 0, 127], [-128] * 270, [-128] * 10),
        ([255] * 784, [127] * 27, [127] * 3, [127] * 81, [127] * 3, [127] * 270, [127] * 10),
        ([255 if (r + c) % 2 else 0 for r in range(28) for c in range(28)],
         [127 if i % 2 else -128 for i in range(27)], [127, -128, 64],
         [127 if i % 3 else -128 for i in range(81)], [127, 0, -128],
         [127 if i % 2 else -128 for i in range(270)], [10, -10] * 5),
        ([0] * 784, [0] * 27, [0] * 3, [0] * 81, [0] * 3, [0] * 270, [5] * 10),
        ([rng.randrange(256) for _ in range(784)],
         [rng.randrange(-128, 128) for _ in range(27)], [rng.randrange(-128, 128) for _ in range(3)],
         [rng.randrange(-128, 128) for _ in range(81)], [rng.randrange(-128, 128) for _ in range(3)],
         [rng.randrange(-128, 128) for _ in range(270)], [-100] * 9 + [127]),
        (adv_dense_top, w_c1, b_c1, w_c2, b_c2, wfcs[0], b_fc),
    ]
    s_convs, s_fcs, s_imgs, s_nibs = [], [], [], []
    for img, w1, b1, w2, b2, wfc, bfc in stress:
        s_convs.extend(pack_u16_stream([s8_to_u8(x) for x in (w1 + b1 + w2 + b2)]))
        s_fcs.extend(pack_u16_stream([s8_to_u8(x) for x in (wfc + bfc)]))
        s_imgs.extend(pack_u16_stream(img))
        _, _, _, _, _, _, nibs = sw_reference_cnn(img, w1, b1, w2, b2, wfc, bfc)
        s_nibs.extend(nibs)

    write_hex(vec_dir / "str_conv_w.hex", s_convs, 16)
    write_hex(vec_dir / "str_fc_w.hex", s_fcs, 16)
    write_hex(vec_dir / "str_imgs.hex", s_imgs, 16)
    write_hex(vec_dir / "str_exp_nib.hex", s_nibs, 4)


def run_modelsim(use_gate_tb: bool = False):
    vsim = shutil.which("vsim")
    if not vsim:
        raise RuntimeError("vsim not found in PATH")
    bin_dir = Path(vsim).parent
    vlib = str(bin_dir / "vlib.exe")
    vlog = str(bin_dir / "vlog.exe")

    rtl_files = [
        "mac9_s0_54.v",
        "mac_core_54_m1.v",
        "param_regfile_m1.v",
        "input_linebuf_sr.v",
        "post_pool_buf_m1.v",
        "fc_pipe_1mac.v",
        "out_nibble_tx.v",
        "ctrl_fsm_m1.v",
        "cnn_top.v",
    ]
    tb_src = (RTL_DIR / "scripts/tb_cnn_top_gate.sv") if use_gate_tb else (RTL_DIR / "tb_cnn_top.sv")
    tb_name = tb_src.name

    generate_vectors(RTL_DIR / "sim_vectors")

    tmp_dir = Path(tempfile.mkdtemp(prefix="ic2_54mac_m1_sim_"))
    try:
        vec_dir = tmp_dir / "sim_vectors"
        shutil.copytree(RTL_DIR / "sim_vectors", vec_dir)
        for f in rtl_files:
            shutil.copy2(RTL_DIR / f, tmp_dir / f)
        shutil.copy2(tb_src, tmp_dir / tb_name)

        work_dir = tmp_dir / "work"
        subprocess.run([vlib, str(work_dir)], check=True, cwd=str(tmp_dir))

        r_rtl = subprocess.run(
            [vlog, "-work", str(work_dir), "-vlog01compat", "-lint", *rtl_files],
            cwd=str(tmp_dir), capture_output=True, encoding="utf-8", errors="replace",
        )
        print("=== VLOG RTL (Verilog-2001 -lint) ===")
        print((r_rtl.stdout or "") + (r_rtl.stderr or ""))
        if r_rtl.returncode != 0:
            raise RuntimeError("RTL compile failed")

        tb_cmd = [vlog, "-work", str(work_dir), "-sv"]
        if use_gate_tb:
            tb_cmd.append("+define+CLK_PERIOD=10.0")
        tb_cmd.append(tb_name)
        r_tb = subprocess.run(
            tb_cmd, cwd=str(tmp_dir), capture_output=True, encoding="utf-8", errors="replace",
        )
        print(f"=== VLOG TB ({tb_name}) ===")
        print((r_tb.stdout or "") + (r_tb.stderr or ""))
        if r_tb.returncode != 0:
            raise RuntimeError("TB compile failed")

        r_sim = subprocess.run(
            [vsim, "-c", "-work", str(work_dir), "tb_cnn_top",
             f"+VEC_DIR={vec_dir.as_posix()}", "-do", "run -all; quit -f"],
            cwd=str(tmp_dir), capture_output=True, encoding="utf-8", errors="replace",
        )
        print("=== VSIM SIMULATION ===")
        print((r_sim.stdout or "") + (r_sim.stderr or ""))
        if r_sim.returncode != 0 or "PASSED" not in (r_sim.stdout or ""):
            raise RuntimeError("Simulation failed")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    run_modelsim(use_gate_tb=("--gate-tb" in sys.argv))
