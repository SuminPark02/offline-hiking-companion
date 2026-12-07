#!/usr/bin/env python3
"""Static report figures from completed on-device runs; thermal state is ordinal."""
import json
from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "docs/data/model-comparison-2026-11-24"
summary = json.loads((DATA / "summary.json").read_text())["results"]
colors = {"0p5b": "#16846a", "1p5b": "#d18215", "3b": "#a94355"}
fig, axes = plt.subplots(1, 2, figsize=(12, 4.6))
fig2, ax2 = plt.subplots(1, 2, figsize=(12, 4.6))
for result in summary:
    report = json.loads((DATA / result["report"]).read_text())
    model = result["model"]
    size = next(s for s in colors if ("_" + s + "-") in model)
    label = ("Fine-tuned " if "-v7-" in model else "Base ") + {"0p5b": "0.5B", "1p5b": "1.5B", "3b": "3B"}[size]
    style = "-" if "-v7-" in model else "--"
    rows = [r for r in report["rows"] if r["mode"] != "rule"]
    x = [i + 1 for i, r in enumerate(rows) if r.get("validated")]
    y = [r["seconds"] for r in rows if r.get("validated")]
    prefill = [r.get("prefillSeconds", 0) for r in rows if r.get("validated")]
    if x:
        axes[0].plot(x, y, color=colors[size], linestyle=style, marker="o", markersize=3, label=label)
        axes[1].plot(x, prefill, color=colors[size], linestyle=style, marker="o", markersize=3, label=label)
    rejected = [(i + 1, r) for i, r in enumerate(rows) if not r.get("validated")]
    if rejected:
        axes[0].scatter([i for i, r in rejected], [r.get("seconds", 0) for i, r in rejected], color=colors[size], marker="x", label=label + " rejected")
        axes[1].scatter([i for i, r in rejected], [r.get("prefillSeconds", 0) for i, r in rejected], color=colors[size], marker="x", label=label + " rejected")
    if rows:
        first_uptime = rows[0]["before"]["uptime"]
        obs = [o for o in report["observations"] if o["uptime"] >= first_uptime]
        t = [(o["uptime"] - first_uptime) / 60 for o in obs]
        states = ["nominal", "fair", "serious", "critical"]
        ax2[0].step(t, [states.index(o["thermal"]) for o in obs], color=colors[size], linestyle=style, where="post", label=label)
        ax2[1].plot(t, [o["footprintBytes"] / 1024**2 for o in obs], color=colors[size], linestyle=style, label=label)

for ax, title in zip(axes, ["Request elapsed time (x = rejected)", "A+B input processing time"]):
    ax.set(title=title, xlabel="Request (1 = model not resident)", ylabel="Seconds", xticks=range(1, 11))
    ax.grid(alpha=.2)
    ax.legend(fontsize=8)
ax2[0].set(title="OS thermal state (not degrees Celsius)", xlabel="Minutes since first inference", yticks=range(4), yticklabels=["nominal", "fair", "serious", "critical"], ylim=(-.15, 3.15))
ax2[1].set(title="Observed app memory footprint", xlabel="Minutes since first inference", ylabel="MiB")
for ax in ax2:
    ax.grid(alpha=.2)
    ax.legend(fontsize=8)
for figure, name in [(fig, "latency-per-request.png"), (fig2, "thermal-and-memory.png")]:
    figure.tight_layout()
    figure.savefig(DATA / name, dpi=180, bbox_inches="tight")
    plt.close(figure)
print("Saved latency, thermal-state and footprint figures")
