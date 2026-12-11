#!/usr/bin/env python3
"""Render a GTKWave-style waveform PNG from a VCD file.

usage: plot_vcd.py file.vcd out.png t0_ns t1_ns "title" sig1 sig2 ...
Signal names are hierarchical paths relative to the top scope, e.g. dut.tx_shift.
A name may be followed by :label to rename it on the plot.
"""
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt


def parse_vcd(path):
    ids, scope, data, t = {}, [], {}, 0
    timescale_ns = 1e-6  # GHDL writes fs
    with open(path) as f:
        tokens_mode = None
        for line in f:
            s = line.strip()
            if not s:
                continue
            if s.startswith("$timescale"):
                tokens_mode = "ts"
                rest = s[len("$timescale"):].replace("$end", "").strip()
                if rest:
                    timescale_ns = _ts(rest)
                    tokens_mode = None
                continue
            if tokens_mode == "ts":
                if s != "$end":
                    timescale_ns = _ts(s)
                tokens_mode = None
                continue
            if s.startswith("$scope"):
                scope.append(s.split()[2])
                continue
            if s.startswith("$upscope"):
                scope.pop()
                continue
            if s.startswith("$var"):
                p = s.split()
                width, code, name = int(p[2]), p[3], p[4]
                full = ".".join(scope[1:] + [name.split("[")[0]])
                ids.setdefault(code, []).append(full)
                data.setdefault(code, {"w": width, "ch": []})
                continue
            if s[0] == "#":
                t = int(s[1:]) * timescale_ns
                continue
            if s[0] in "01xzXZUuWwLlHh-":
                code = s[1:]
                if code in data:
                    data[code]["ch"].append((t, s[0].lower()))
                continue
            if s[0] in "bB":
                v, code = s[1:].split()
                if code in data:
                    data[code]["ch"].append((t, v.lower()))
            if s[0] in "rR":
                pass
    sigs = {}
    for code, names in ids.items():
        for n in names:
            sigs[n] = data[code]
    return sigs


def _ts(s):
    s = s.replace(" ", "")
    num = "".join(c for c in s if c.isdigit()) or "1"
    unit = s[len(num):]
    mult = {"fs": 1e-6, "ps": 1e-3, "ns": 1, "us": 1e3, "ms": 1e6, "s": 1e9}[unit]
    return int(num) * mult


def value_at(ch, t):
    v = None
    for tt, vv in ch:
        if tt <= t:
            v = vv
        else:
            break
    return v


def to_hex(v, w):
    if any(c in "xzu-w" for c in v):
        return "X"
    n = int(v, 2)
    return f"{n:0{(w + 3) // 4}X}"


def main():
    vcd, out, t0, t1, title = sys.argv[1:6]
    t0, t1 = float(t0), float(t1)
    req = sys.argv[6:]
    sigs = parse_vcd(vcd)
    rows = []
    for r in req:
        name, _, label = r.partition(":")
        if name not in sigs:
            raise SystemExit(f"no signal {name}; have: {sorted(sigs)[:60]}")
        rows.append((label or name, sigs[name]))

    BG, FG, GRID, BUS, XC, ZC = "#000000", "#00ff00", "#2a2a2a", "#00ff00", "#ff3030", "#ffd000"
    n = len(rows)
    fig_h = 0.42 * n + 0.9
    fig = plt.figure(figsize=(16, fig_h), dpi=110, facecolor="#1e1e1e")
    lw = 0.14
    ax_lab = fig.add_axes([0.0, 0.08, lw, 0.84], facecolor="#1e1e1e")
    ax = fig.add_axes([lw, 0.08, 1 - lw - 0.01, 0.84], facecolor=BG)
    ax.set_xlim(t0, t1)
    ax.set_ylim(-0.5, n - 0.2)
    ax_lab.set_xlim(0, 1)
    ax_lab.set_ylim(-0.5, n - 0.2)
    ax_lab.axis("off")
    ax.set_yticks([])
    for sp in ax.spines.values():
        sp.set_color("#555")
    ax.tick_params(axis="x", colors="#ccc", labelsize=8)
    ax.set_xlabel("time, ns", color="#ccc", fontsize=8)
    ax.grid(axis="x", color=GRID, lw=0.6)
    fig.suptitle(title, color="#eee", fontsize=10, y=0.985)

    span = t1 - t0
    for i, (label, s) in enumerate(rows):
        y = n - 1 - i
        ax_lab.text(0.96, y + 0.3, label, color="#e0e0e0", ha="right", va="center",
                    fontsize=9, family="monospace")
        ch = [(t, v) for t, v in s["ch"]]
        v0 = value_at(ch, t0)
        seg = [(t0, v0)] + [(t, v) for t, v in ch if t0 < t < t1]
        seg.append((t1, None))
        if s["w"] == 1:
            for k in range(len(seg) - 1):
                ta, va = seg[k]
                tb = seg[k + 1][0]
                lo, hi = y, y + 0.6
                if va == "1":
                    ax.plot([ta, tb], [hi, hi], color=FG, lw=1.2)
                elif va == "0":
                    ax.plot([ta, tb], [lo, lo], color=FG, lw=1.2)
                elif va == "z":
                    ax.plot([ta, tb], [(lo + hi) / 2] * 2, color=ZC, lw=1.2)
                else:
                    ax.fill_between([ta, tb], lo, hi, color=XC, alpha=0.35, lw=0)
                if k + 1 < len(seg) - 1:
                    vb = seg[k + 1][1]
                    def lvl(v):
                        return hi if v == "1" else lo if v == "0" else (lo + hi) / 2
                    ax.plot([tb, tb], [lvl(va), lvl(vb)], color=FG, lw=1.2)
        else:
            d = span * 0.0025
            for k in range(len(seg) - 1):
                ta, va = seg[k]
                tb = seg[k + 1][0]
                lo, hi, mid = y, y + 0.6, y + 0.3
                txt = to_hex(va, s["w"]) if va is not None else "X"
                col = XC if txt == "X" else BUS
                ax.plot([ta, ta + d, tb - d, tb], [mid, hi, hi, mid], color=col, lw=1.0)
                ax.plot([ta, ta + d, tb - d, tb], [mid, lo, lo, mid], color=col, lw=1.0)
                if (tb - ta) > span * 0.02:
                    ax.text((ta + tb) / 2, mid, txt, color="#ffffff", ha="center",
                            va="center", fontsize=8, family="monospace")
    fig.savefig(out, facecolor=fig.get_facecolor())


if __name__ == "__main__":
    main()
