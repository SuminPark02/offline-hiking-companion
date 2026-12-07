#!/usr/bin/env python3
"""Collect the running trained 3B batch, then test the three prepared controls."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--device", required=True)
parser.add_argument("--bundle-id", required=True)
args = parser.parse_args()
OUT = ROOT / "docs/data/model-comparison-2026-11-24"
OUT.mkdir(parents=True, exist_ok=True)
CACHE = Path("/tmp/hiking-v7-experiments")
PLAN = [
    ("qwen25_3b-v7-Q4_K_M", None),
    ("qwen25_0p5b-base-Q4_K_M", "/tmp/hiking-base-device-0p5"),
    ("qwen25_1p5b-base-Q4_K_M", "/tmp/hiking-base-device-1p5"),
    ("qwen25_3b-base-Q4_K_M", "/tmp/hiking-base-device-3b"),
]


def command(parts):
    with (OUT / "device-operations.log").open("a") as log:
        subprocess.run(["xcrun", "devicectl"] + parts, check=True, stdout=log, stderr=log, timeout=300)


def save_status(value):
    value["updatedAt"] = datetime.now(timezone.utc).isoformat()
    path = OUT / "runner-status.json"
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    temp.replace(path)


for model, build in PLAN:
    print("MODEL", model, flush=True)
    completed = []
    for file in OUT.glob("iphone-benchmark-*.json"):
        prior = json.loads(file.read_text())
        rows = [r for r in prior.get("rows", []) if r["mode"] != "rule"]
        if prior.get("model") == model and prior.get("requestedLLMRequests") == 10 and prior["status"].startswith("completed") and len(rows) == 10:
            completed.append(file)
    if completed:
        print("BATCH_ALREADY_COMPLETE", model, flush=True)
        continue
    if build:
        app = Path(build) / "Build/Products/Release-iphoneos/OfflineHiking.app"
        manifest = json.loads(next(app.rglob("model-manifest.json")).read_text())
        models = list(app.rglob("*.gguf"))
        assert manifest["id"] == model and len(models) == 1
        assert models[0].stat().st_size == manifest["bytes"]
        save_status({"model": model, "status": "installing"})
        command(["device", "install", "app", "--device", args.device, str(app)])
        command(["device", "process", "launch", "--device", args.device, "--terminate-existing", "--", args.bundle_id, "--hiking-performance-test"])
    last = None
    started = time.monotonic()
    while time.monotonic() - started < 2400:
        command(["device", "copy", "from", "--device", args.device, "--domain-type", "appDataContainer", "--domain-identifier", args.bundle_id,
                 "--source", "Library/Application Support/Hiking/performance", "--destination", str(CACHE)])
        matches = []
        for path in CACHE.glob("*.json"):
            report = json.loads(path.read_text())
            if report.get("model") == model and report.get("requestedLLMRequests") == 10:
                matches.append((path, report))
        if matches:
            path, report = sorted(matches, key=lambda pair: pair[0].name)[-1]
            rows = [r for r in report["rows"] if r["mode"] != "rule"]
            thermal = report.get("observations", [{}])[-1].get("thermal", "unknown")
            value = {"model": model, "status": report["status"], "completedAttempts": len(rows),
                     "activeMode": report.get("activeMode"), "thermal": thermal, "report": path.name}
            save_status(value)
            progress = (report["status"], len(rows), report.get("activeMode"), thermal)
            if progress != last:
                print(json.dumps(value, ensure_ascii=False), flush=True)
                last = progress
            # Preserve every collected run, including pre-inference cooldown and partial failures.
            shutil.copy2(path, OUT / path.name)
            if report["status"].startswith("completed"):
                assert len(rows) == 10, "Incomplete batch must not be counted as ten attempts"
                print("BATCH_COMPLETE", model, flush=True)
                break
            if report["status"] == "cancelled" or report["status"].startswith("failed"):
                raise RuntimeError("Batch interrupted: " + json.dumps(value, ensure_ascii=False))
        else:
            save_status({"model": model, "status": "waiting_for_report"})
        time.sleep(20)
    else:
        raise TimeoutError("Batch did not complete: " + model)
save_status({"status": "all_batches_complete"})
print("ALL_BATCHES_COMPLETE", flush=True)
