#!/usr/bin/env python3
"""Parse DC and ICC report directories for rtl_54mac_mode1 into a Markdown PPA table."""
import re
from pathlib import Path

RTL_DIR = Path(__file__).resolve().parent.parent
REPORTS_DIR = RTL_DIR / "reports"
AVG_CYC_PER_IMG = 392.34  # rtl_54mac_mode1 v3 verified Mode-1 streaming (100 public MNIST)
AREA_LIMIT_UM2 = 375440.0


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore") if path.exists() else ""


def find_float(pattern: str, text: str):
    m = re.search(pattern, text, re.MULTILINE)
    return float(m.group(1)) if m else None


def find_int(pattern: str, text: str):
    m = re.search(pattern, text, re.MULTILINE)
    return int(m.group(1)) if m else None


def parse_power_mw(text: str):
    m_top = re.search(
        r"^\s*cnn_top\s+[\d.eE+-]+\s+[\d.eE+-]+\s+[\d.eE+-]+\s+([\d.eE+-]+)\s+100\.0",
        text,
        re.MULTILINE,
    )
    if m_top:
        return float(m_top.group(1))
    for m in re.finditer(
        r"^\s*Total\s+.*?\s([\d.eE+-]+)\s*(mW|uW|nW|W)\s*$",
        text,
        re.MULTILINE,
    ):
        val, unit = float(m.group(1)), m.group(2)
        if unit == "W":
            return val * 1000.0
        if unit == "uW":
            return val / 1000.0
        if unit == "nW":
            return val / 1e6
        return val
    dyn = re.search(r"Total Dynamic Power\s*=\s*([\d.eE+-]+)\s*(mW|uW|nW|W)", text)
    if dyn:
        val, unit = float(dyn.group(1)), dyn.group(2)
        return val * 1000.0 if unit == "W" else (val / 1000.0 if unit == "uW" else val)
    return None


def parse_qor(text: str):
    # With multiple path groups (INPUTS/OUTPUTS/COMBO/clk), take the WORST (minimum)
    # Critical Path Slack across all groups, and reconcile against overall Design WNS!
    all_slacks = [float(x) for x in re.findall(r"Critical Path Slack:\s*([-\d.]+)", text)]
    setup_slack = min(all_slacks) if all_slacks else None
    wns = find_float(r"Design\s+WNS:\s*([-\d.]+)", text)
    if wns is not None and wns > 0:
        setup_slack = -abs(wns) if setup_slack is None else min(setup_slack, -abs(wns))
    elif setup_slack is None and wns is not None:
        setup_slack = wns

    setup_viol = find_int(r"Design\s+WNS:.*?Number of Violating Paths:\s*(\d+)", text)
    if setup_viol is None:
        setup_viol = find_int(r"No\. of Violating Paths:\s*(\d+)", text)

    hold_wns = find_float(r"Design\s+\(Hold\)\s+WNS:\s*([-\d.]+)", text)
    if hold_wns is None:
        hold_wns = find_float(r"Hold\s+WNS:\s*([-\d.]+)", text)
    all_hold = [float(x) for x in re.findall(r"Worst Hold Violation:\s*([-\d.]+)", text)]
    hold_slack = (-abs(hold_wns) if (hold_wns is not None and hold_wns > 0) else hold_wns)
    if all_hold:
        min_h = min(all_hold)
        hold_slack = min_h if hold_slack is None else min(hold_slack, min_h)

    hold_viol = find_int(r"Design\s+\(Hold\).*?Number of Violating Paths:\s*(\d+)", text)
    cell_area = find_float(r"Cell Area:\s*([\d.]+)", text)
    return setup_slack, setup_viol, hold_slack, hold_viol, cell_area


def parse_icg(text: str):
    icgs = find_int(r"Number of Clock gating elements\s*\|\s*(\d+)", text)
    gated_pct = find_float(r"Number of Gated registers\s*\|\s*\d+\s*\(\s*([\d.]+)%\s*\)", text)
    return icgs, gated_pct


def extract_clk_ns(dirname: str):
    m = re.search(r"_(\d+(?:\.\d+)?)ns$", dirname)
    return float(m.group(1)) if m else None


def fmt(v, spec="{:.2f}", default="-"):
    return default if v is None else spec.format(v)


def main():
    if not REPORTS_DIR.exists():
        print(f"No reports directory found at {REPORTS_DIR}")
        return

    dc_dirs = sorted(REPORTS_DIR.glob("dc_54mac_m1_*ns"), key=lambda p: extract_clk_ns(p.name) or 999.0, reverse=True)
    icc_dirs = sorted(REPORTS_DIR.glob("icc_54mac_m1_*ns"), key=lambda p: extract_clk_ns(p.name) or 999.0, reverse=True)

    print(f"### 1. DC Synthesis Summary (rtl_54mac_mode1 | SMIC180 UHD + ICG | {AVG_CYC_PER_IMG:.2f} cyc/img)")
    print("| Target | Freq (MHz) | Cell Area (um2) | Budget (%) | ICGs / Gated% | Setup Slack | FF Hold WNS | Power (mW) | Latency (us/img) | FPS |")
    print("| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |")
    for d in dc_dirs:
        clk = extract_clk_ns(d.name)
        freq = (1000.0 / clk) if clk else None
        qor = read_text(d / "qor.rpt")
        area_txt = read_text(d / "area.rpt")
        ff_qor = read_text(d / "ff_qor.rpt")
        pwr_txt = read_text(d / "power.rpt")
        cg_txt = read_text(d / "clock_gating.rpt")

        setup_wns, _, _, _, cell_area = parse_qor(qor)
        if cell_area is None:
            cell_area = find_float(r"Total cell area:\s*([\d.]+)", area_txt)
        _, _, ff_hold_wns, _, _ = parse_qor(ff_qor)
        pwr = parse_power_mw(pwr_txt)
        icgs, gpct = parse_icg(cg_txt)
        icg_str = f"{icgs} / {gpct:.1f}%" if (icgs is not None and gpct is not None) else "-"

        pct = (100.0 * cell_area / AREA_LIMIT_UM2) if cell_area else None
        lat_us = (AVG_CYC_PER_IMG * clk / 1000.0) if clk else None
        fps = (1e6 / lat_us) if lat_us else None
        print(
            f"| {d.name} | {fmt(freq)} | {fmt(cell_area, '{:,.1f}')} | {fmt(pct, '{:.2f}%')} "
            f"| {icg_str} | {fmt(setup_wns, '{:+.3f} ns')} | {fmt(ff_hold_wns, '{:.3f} ns')} "
            f"| {fmt(pwr)} | {fmt(lat_us)} | {fmt(fps, '{:,.0f}')} |"
        )

    print("\n### 2. ICC Post-Route Signoff Summary (rtl_54mac_mode1 | SMIC180 UHD + ICG)")
    print("| Target | Freq (MHz) | Die Box (um) | Cell Area (um2) | Setup WNS | Hold WNS | Zroute DRCs | Antenna | Power (mW) | Latency (us/img) | FPS |")
    print("| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |")
    for d in icc_dirs:
        clk = extract_clk_ns(d.name)
        freq = (1000.0 / clk) if clk else None
        qor = read_text(d / "05_postroute_qor.rpt")
        area_txt = read_text(d / "05_postroute_area.rpt")
        pwr_txt = read_text(d / "05_postroute_power.rpt")
        drc_txt = read_text(d / "05_drc_zrt.rpt")
        fp_txt = read_text(d / "02_floorplan_summary.rpt")

        setup_wns, _, hold_wns, _, cell_area = parse_qor(qor)
        if cell_area is None:
            cell_area = find_float(r"Total cell area:\s*([\d.]+)", area_txt)
        pwr = parse_power_mw(pwr_txt)
        drcs = find_int(r"Total number of DRCs\s*=\s*(\d+)", drc_txt)
        ant_n = find_int(r"Total number of antenna violations\s*=\s*(\d+)", drc_txt)
        if ant_n is not None:
            ant_str = str(ant_n)
        elif "no antenna rules defined" in drc_txt:
            ant_str = "SKIPPED"
        else:
            ant_str = "-"
        m_die = re.search(r"Die\s+Box\s*:\s*([\d.]+ x [\d.]+)", fp_txt)
        die_str = m_die.group(1) if m_die else "-"

        lat_us = (AVG_CYC_PER_IMG * clk / 1000.0) if clk else None
        fps = (1e6 / lat_us) if lat_us else None
        print(
            f"| {d.name} | {fmt(freq)} | {die_str} | {fmt(cell_area, '{:,.1f}')} "
            f"| {fmt(setup_wns, '{:+.3f} ns')} | {fmt(hold_wns, '{:+.3f} ns')} "
            f"| {fmt(drcs, '{}')} | {ant_str} | {fmt(pwr)} | {fmt(lat_us)} | {fmt(fps, '{:,.0f}')} |"
        )


if __name__ == "__main__":
    main()
