#!/usr/bin/env python3
"""Summarize one results folder.  Usage: analyze.py RESULTS_DIR [VM_VCPUS=4]"""
import csv, glob, json, os, statistics as st, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

res = sys.argv[1]
ncpu = int(sys.argv[2]) if len(sys.argv) > 2 else 4
ARMS = ["direct", "ssh", "tailscale"]
LABEL = {"direct": "Direct TCP", "ssh": "SSH local fwd", "tailscale": "Tailscale"}
WARMUP = 10  # discard first RTT probes

def busy(path):
    """Per-second busy % (100 - %idle) from 'all' rows of LC_ALL=C mpstat."""
    vals = []
    with open(path) as fh:
        for line in fh:
            p = line.split()
            if len(p) > 2 and p[0] != "Average:" and p[1] == "all":
                try:
                    vals.append(100.0 - float(p[-1]))
                except ValueError:
                    pass
    return vals

base = st.mean(busy(os.path.join(res, "baseline_mpstat.txt")))
rows, errors = [], []
for jp in sorted(glob.glob(os.path.join(res, "r*_*.iperf.json"))):
    tag = os.path.basename(jp)[:-len(".iperf.json")]
    rnd, arm = tag.split("_", 1)
    try:
        it = json.load(open(jp))
        end = it["end"]
        recv = end["sum_received"]
        rtts = json.load(open(os.path.join(res, tag + ".rtt.json")))["rtts_ms"][WARMUP:]
        cpu = busy(os.path.join(res, tag + ".mpstat.txt"))
        if not rtts or not cpu:
            raise ValueError("empty rtt or mpstat")
    except Exception as exc:
        errors.append(f"{tag}: {exc}")
        continue
    gb = recv["bytes"] / 1e9
    cpu_s = max(st.mean(cpu) - base, 0.0) / 100.0 * ncpu * len(cpu)
    rtt_sorted = sorted(rtts)
    rows.append({
        "round": int(rnd[1:]), "arm": arm,
        "thr_gbps": recv["bits_per_second"] / 1e9,
        "retrans": end.get("sum_sent", {}).get("retransmits", 0),
        "rtt_med_us": st.median(rtts) * 1000,
        "rtt_p95_us": rtt_sorted[int(0.95 * (len(rtt_sorted) - 1))] * 1000,
        "cpu_s_per_gb": cpu_s / gb if gb else float("nan"),
        "cpu_busy_pct": st.mean(cpu),
    })

for e in errors:
    print("ERROR", e)
keys = ["round", "arm", "thr_gbps", "retrans", "rtt_med_us", "rtt_p95_us", "cpu_s_per_gb", "cpu_busy_pct"]
with open(os.path.join(res, "summary.csv"), "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=keys)
    w.writeheader()
    w.writerows(sorted(rows, key=lambda r: (r["arm"], r["round"])))

print(f"baseline server busy: {base:.2f}% of {ncpu} vCPU")
hdr = f"{'arm':<15}{'n':>3}{'thr med':>9}{'[min,max]':>16}{'RTT med us':>12}{'p95 us':>9}{'CPU s/GB':>10}{'retr':>6}"
print(hdr)
tex = []
for arm in ARMS:
    s = [r for r in rows if r["arm"] == arm]
    if not s:
        continue
    t = [r["thr_gbps"] for r in s]
    m = lambda k: st.median([r[k] for r in s])
    print(f"{LABEL[arm]:<15}{len(s):>3}{st.median(t):>9.2f}  [{min(t):>5.2f},{max(t):>6.2f}]"
          f"{m('rtt_med_us'):>12.1f}{m('rtt_p95_us'):>9.1f}{m('cpu_s_per_gb'):>10.3f}{m('retrans'):>6.0f}")
    tex.append(f"{LABEL[arm]} & {len(s)} & {st.median(t):.2f} [{min(t):.2f}, {max(t):.2f}] & "
               f"{m('rtt_med_us'):.0f} & {m('rtt_p95_us'):.0f} & {m('cpu_s_per_gb'):.3f} & {m('retrans'):.0f} \\\\")
with open(os.path.join(res, "table.tex"), "w") as fh:
    fh.write("\n".join(tex) + "\n")

panels = [("thr_gbps", "Throughput (Gbit/s)"),
          ("rtt_med_us", "Idle RTT, median (µs)"),
          ("cpu_s_per_gb", "Server CPU (s per GB)")]
fig, axes = plt.subplots(1, 3, figsize=(7.0, 2.4))
for ax, (k, title) in zip(axes, panels):
    data = [[r[k] for r in rows if r["arm"] == a] for a in ARMS]
    ax.boxplot(data, widths=0.5)
    ax.set_xticks([1, 2, 3])
    ax.set_xticklabels(["Direct", "SSH -L", "Tailscale"], fontsize=7)
    ax.set_title(title, fontsize=8)
    ax.tick_params(axis="y", labelsize=7)
fig.tight_layout()
fig.savefig(os.path.join(res, "results.pdf"))
fig.savefig(os.path.join(res, "results.png"), dpi=200)
print("wrote summary.csv, table.tex, results.pdf/png in", res)
