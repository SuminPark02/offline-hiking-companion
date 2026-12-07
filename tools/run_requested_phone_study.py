#!/usr/bin/env python3
"""Run the explicitly authorized six-model study; preserve partial/failure evidence."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import signal
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs/data/phone-study-ko-ten-2026-12-02"
PROTOCOL = "ko-pace-ten-unplugged-v3"
IDENTITY = "17113887F8682A700371A0E07493FD2B9B183A6C"
PLAN = [("3b", "v7"), ("0p5b", "v7"), ("1p5b", "v7"),
        ("0p5b", "base"), ("1p5b", "base"), ("3b", "base")]


def complete_report(report):
    rows = report.get("attempts", [])
    return (report.get("protocolID") == PROTOCOL and not report.get("demoOnly")
            and report.get("status", "").startswith("completed")
            and sum(r["phase"] == "cold" for r in rows) == 1
            and len(rows) == 10
            and sum(r["phase"] == "speed" for r in rows) == 9
            and all(r["scenario"] == "pace_question" for r in rows)
            and all(r[k]["batteryState"] == "unplugged" for r in rows for k in ("before", "after")))


def save(path, value):
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    temp.replace(path)


def status(**value):
    value["updatedAt"] = datetime.now(timezone.utc).isoformat()
    save(OUT / "runner-status.json", value)
    print(json.dumps(value, ensure_ascii=False), flush=True)


def run(parts, timeout=300, check=True):
    result = subprocess.run(parts, capture_output=True, text=True, timeout=timeout)
    with (OUT / "operations.log").open("a") as stream:
        stream.write(json.dumps(parts, ensure_ascii=False) + "\n" + result.stdout + result.stderr + "\n")
    if check and result.returncode:
        raise RuntimeError(result.stderr[-2000:] or result.stdout[-2000:])
    return result


def device(args, parts, **kwargs):
    return run(["xcrun", "devicectl", "device"] + parts[:2] + ["--device", args.device] + parts[2:], **kwargs)


def prepare(template, size, stage):
    model = f"qwen25_{size}-{stage}-Q4_K_M"
    app = Path("/tmp/hiking-requested-study-apps") / f"{model}.app"
    source = (ROOT / "ganwol_app_bundle_20261123/mobile_models" if stage == "v7"
              else ROOT / ".backups/baseline-v7-controls") / f"{model}.gguf"
    checksum = hashlib.sha256()
    with source.open("rb") as stream:
        for chunk in iter(lambda: stream.read(8 * 1024 * 1024), b""):
            checksum.update(chunk)
    digest = checksum.hexdigest()
    if app.exists():
        # Only our generated cache is replaced, never a user's source app.
        shutil.rmtree(app)
    app.parent.mkdir(parents=True, exist_ok=True)
    run(["cp", "-cR", str(template), str(app)])
    models = next(app.rglob("Models"))
    for old in models.glob("*.gguf"):
        old.unlink()
    run(["cp", "-c", str(source), str(models / source.name)])
    manifest_path = next(app.rglob("model-manifest.json"))
    manifest = json.loads(manifest_path.read_text())
    manifest.update(id=model, label=f"{'간월산 SFT v7' if stage == 'v7' else 'Qwen2.5 Instruct base'} · {size}",
                    sha256=digest, bytes=source.stat().st_size, domainFineTuned=stage == "v7",
                    training=(f"v7 epoch {'2' if size == '3b' else '1'} LoRA merged; Q4_K_M" if stage == "v7"
                              else "Matching Qwen2.5 Instruct checkpoint without domain LoRA; Q4_K_M"))
    save(manifest_path, manifest)
    license_path = ROOT / f"ganwol_app_bundle_20261123/models/qwen25_{size}/base/LICENSE"
    shutil.copy2(license_path, models / "Qwen-LICENSE.txt")
    entitlements = app.parent / "study-entitlements.plist"
    bundle_id = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
    entitlements.write_bytes(plistlib.dumps({"application-identifier": f"U9NRAC4XY5.{bundle_id}",
        "com.apple.developer.team-identifier": "U9NRAC4XY5", "get-task-allow": True}))
    run(["codesign", "--force", "--sign", IDENTITY, "--entitlements", str(entitlements),
         "--generate-entitlement-der", "--timestamp=none", str(app)])
    run(["codesign", "--verify", "--deep", "--strict", str(app)])
    save(OUT / f"{model}-manifest.json", manifest)
    return model, app


def collect(args, cache):
    result = device(args, ["copy", "from", "--domain-type", "appDataContainer",
        "--domain-identifier", args.bundle_id, "--source", "Library/Application Support/Hiking/requested-study",
        "--destination", str(cache), "--timeout", "30"], check=False, timeout=40)
    if result.returncode:
        return []
    reports = []
    for path in cache.rglob("study-*.json"):
        try:
            value = json.loads(path.read_text())
        except (ValueError, OSError):
            continue
        if value.get("protocolID") != PROTOCOL:
            continue
        reports.append((path, value))
        shutil.copy2(path, OUT / path.name)
    return reports


def wait_connected(args, model):
    """The user may be finishing an unplugged run; connection loss is not model failure."""
    started = time.monotonic()
    while time.monotonic() - started < 10800:
        path = OUT / "latest-device-connection.json"
        result = device(args, ["info", "details", "--timeout", "10", "--json-output", str(path)], check=False, timeout=20)
        if result.returncode == 0:
            value = json.loads(path.read_text()).get("result", {})
            if value.get("properties", {}).get("connection", {}).get("state") == "connected":
                return
        status(model=model, status="waiting_for_device_connection", note="Existing phone run preserved; reconnect after test finishes for collection")
        time.sleep(15)
    raise TimeoutError("Waiting for device connection; not a model failure")


def launch_study(args, model, launch_file, argument="--hiking-requested-study"):
    started = time.monotonic()
    while time.monotonic() - started < 1800:
        result = device(args, ["process", "launch", "--terminate-existing", "--json-output", str(launch_file),
            "--timeout", "20", "--", args.bundle_id, argument], check=False, timeout=30)
        if result.returncode == 0:
            return
        message = result.stdout + result.stderr
        if "Locked" not in message and "could not be, unlocked" not in message:
            raise RuntimeError(message[-2000:])
        status(model=model, status="waiting_for_device_unlock", note="App installed; unlock phone to start. No inference has started.")
        time.sleep(5)
    raise TimeoutError("Phone remained locked; no inference started")


def profile_memory(args, model, cache):
    """Separate profiling run: Instruments overhead never enters the speed study."""
    status(model=model, status="profiling_memory")
    started = time.time()
    trace = OUT / f"{model}-memory.trace"
    if trace.exists():
        trace = OUT / f"{model}-memory-{int(started)}.trace"
    log = (OUT / f"{model}-instruments.log").open("w")
    process = subprocess.Popen(["xcrun", "xctrace", "record", "--template", "Activity Monitor",
        "--device", args.device, "--all-processes", "--time-limit", "450s", "--output", str(trace)], stdout=log, stderr=log)
    # Xcode 27's per-process discovery can fail even when CoreDevice lists the PID.
    # Record the device, then select only our app's rows during export.
    for _ in range(20):
        if process.poll() is not None or "Starting recording" in (OUT / f"{model}-instruments.log").read_text():
            break
        time.sleep(1)
    device(args, ["process", "launch", "--terminate-existing", "--timeout", "30", "--", args.bundle_id, "--hiking-study-demo"])
    completed = None
    try:
        while time.time() - started < 450:
            for path, report in collect(args, cache):
                stamp = datetime.fromisoformat(report["startedAt"].replace("Z", "+00:00")).timestamp()
                if report["model"] == model and report["demoOnly"] and stamp >= started - 5 and report["status"].startswith(("completed", "failed", "cancelled")):
                    completed = path.name
            if completed:
                break
            time.sleep(10)
    finally:
        if process.poll() is None:
            process.send_signal(signal.SIGINT)
        try:
            process.wait(timeout=90)
        except subprocess.TimeoutExpired:
            process.terminate()
            try:
                process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                process.kill(); process.wait(timeout=10)
        log.close()
    save(OUT / f"{model}-profiling.json", {"model": model, "report": completed,
        "trace": trace.name if trace.exists() else None, "instrumentsExitCode": process.returncode,
        "separateFromSpeedMeasurements": True})
    if trace.exists():
        run(["xcrun", "xctrace", "export", "--input", str(trace), "--toc",
             "--output", str(OUT / f"{model}-memory-toc.xml")], check=False)


def film(args, cache):
    status(status="recording_app_demo")
    device(args, ["install", "app", str(args.template_app), "--timeout", "240"])
    launch_study(args, "demo-qwen25_1p5b-v7", OUT / "filming-launch.json", "--hiking-filming-demo")
    video = OUT / f"app-departure-hiking-arrival-{int(time.time())}.mp4"
    log = (OUT / "screen-record.log").open("a")
    record = subprocess.Popen(["xcrun", "devicectl", "device", "capture", "screen-record", "--device", args.device,
        "--destination", str(video), "--duration", "330"], stdout=log, stderr=log)
    seen = set()
    started = time.time()
    while time.time() - started < 325:
        collect(args, cache)
        for path in cache.rglob("filming-status.json"):
            value = json.loads(path.read_text())
            phase = value["phase"]
            if phase not in seen:
                seen.add(phase)
                status(status="recording_app_demo", phase=phase)
                save(OUT / f"filming-{phase}.json", value)
                if phase in {"start", "hiking", "question_answered", "arrival"}:
                    device(args, ["capture", "screenshot", "--destination", str(OUT / f"app-{phase}.png"), "--timeout", "20"], check=False)
            if phase == "completed":
                break
        if "completed" in seen or record.poll() is not None:
            break
        time.sleep(3)
    if record.poll() is None:
        record.send_signal(signal.SIGINT)
    try:
        record.wait(timeout=45)
    except subprocess.TimeoutExpired:
        record.terminate(); record.wait(timeout=15)
    log.close()
    save(OUT / "recording.json", {"video": video.name if video.exists() else None, "phases": sorted(seen),
        "exitCode": record.returncode, "synthetic": True,
        "demonstrationOnly": True, "includedInTenCallMeasurements": False,
        "arrivalMeaning": "selected segment endpoint, not verified summit", "model": "qwen25_1p5b-v7-Q4_K_M"})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default="00008110-001A02312E91401E")
    parser.add_argument("--bundle-id", default="com.sumin.offlinehiking2026")
    parser.add_argument("--template-app", type=Path, default=Path("/tmp/hiking-study-20261202/Build/Products/Release-iphoneos/OfflineHiking.app"))
    parser.add_argument("--only", help="Optional model ID to run one condition")
    parser.add_argument("--reuse-installed", help="Known currently installed model ID; restart without replacing the app")
    parser.add_argument("--instruments", action="store_true", help="Retry separate Instruments capture; OS peak/samples are always collected")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    evidence = OUT / "source"
    for relative in ["native/iOS/HikeModel.swift", "native/iOS/HikingApp.swift",
                     "native/Sources/HikingLLM/QwenRuntime.swift", "native/Sources/HikingLLM/InferenceMetrics.swift"]:
        target = evidence / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / relative, target)
    save(OUT / "protocol.json", {
        "models": [f"qwen25_{s}-{t}-Q4_K_M" for s, t in PLAN],
        "totalRequestsPerModel": 10, "coldRequestsPerModel": 1, "warmRequestsPerModel": 9,
        "protocolID": PROTOCOL,
        "powerControl": "All 10 calls unplugged; minimum 120-second cooldown after disconnect and nominal thermal state",
        "scenarios": ["pace_question: 내 페이스 어때? (NORMAL fixed synthetic pace)"],
        "exactUserQuestion": "내 페이스 어때?",
        "supersedes": "English-question study ../phone-study-2026-12-02 is preserved separately; its results are excluded",
        "stressSeconds": 0, "experimentalStressCadenceSeconds": None,
        "thermalBattery": "Measured simultaneously during exactly 10 calls; no additional 10-minute run; actual duration recorded",
        "productionPeriodicLLMCadenceSeconds": None,
        "productionLLMTrigger": "user question; auto navigation is rule based",
        "cooldownMinimumSeconds": 120, "cooldownRequiredThermalState": "nominal",
        "runtime": "llama.cpp b11785 / Metal / Q4_K_M",
        "contextTokens": 8192, "threads": 2, "threadsBatch": 2,
        "batchTokens": 128, "microBatchTokens": 64, "gpuLayers": 99,
        "sampling": "grammar-constrained greedy", "maxTokensA": 768, "maxTokensB": 512,
        "inferenceBudgetSecondsAfterModelLoad": 120, "idleReleaseSeconds": 45,
        "batteryTestRequires": "unplugged",
        "instrumentation": "first JSON token TTFT, A/B raw text, 250ms generation footprint and OS lifetime peak",
        "instruments": "opt-in retry only; prior device capture yielded no process-memory rows. No Instruments-derived peak is claimed.",
        "recording": "separate demonstration, not benchmark timing runs",
        "crashPolicy": "preserve checkpoint and distinguish confirmed process exit from transport loss",
    })
    cache = Path("/tmp/hiking-requested-study-reports")
    outcomes = []
    for size, stage in PLAN:
        expected = f"qwen25_{size}-{stage}-Q4_K_M"
        if args.only and args.only != expected:
            continue
        prior = [json.loads(p.read_text()) for p in OUT.glob("study-*.json")]
        if any(r["model"] == expected and complete_report(r) for r in prior):
            status(model=expected, status="already_complete")
            continue
        model = expected
        wait_connected(args, model)
        existing = collect(args, cache)
        if any(r["model"] == model and complete_report(r) for _, r in existing):
            status(model=model, status="collected_complete_existing_run")
            continue
        current = max((r for _, r in existing if not r["demoOnly"]),
                      key=lambda r: r["startedAt"], default=None)
        resume = False
        if current and current["model"] == model and not current["status"].startswith(("completed", "failed", "cancelled")):
            process_path = OUT / "resume-processes.json"
            result = device(args, ["info", "processes", "--search", "OfflineHiking", "--json-output", str(process_path), "--timeout", "15"], check=False)
            if result.returncode != 0:
                status(model=model, status="resume_connection_check_failed", note="Existing phone run preserved; no reinstall attempted")
                raise RuntimeError("Could not confirm existing app process; preserving phone state")
            processes = json.loads(process_path.read_text()).get("result", {}).get("runningProcesses", [])
            resume = any(model + ".app/OfflineHiking" in p.get("executable", "") for p in processes)
        if resume:
            status(model=model, status="resuming_existing_run", reportStartedAt=current["startedAt"])
            launched = datetime.fromisoformat(current["startedAt"].replace("Z", "+00:00")).timestamp()
        else:
            if args.reuse_installed != model:
                status(model=expected, status="preparing_app")
                model, app = prepare(args.template_app, size, stage)
        try:
            if not resume:
                if args.reuse_installed != model:
                    status(model=model, status="installing")
                    device(args, ["install", "app", str(app), "--timeout", "240"])
                else:
                    status(model=model, status="restarting_installed_app")
                launch_file = OUT / f"{model}-launch.json"
                launch_study(args, model, launch_file)
                launched = time.time()
        except Exception as error:
            status(model=model, status="install_or_launch_failed", error=str(error))
            outcomes.append({"model": model, "status": "install_or_launch_failed", "error": str(error)})
            save(OUT / "outcomes.json", outcomes)
            # A connection failure is not evidence that a model cannot run. Wait for human/device recovery.
            raise
        no_process_count = 0
        last_progress = None
        while time.time() - launched < 10800:
            reports = collect(args, cache)
            matching = [(p, r) for p, r in reports if r["model"] == model and not r["demoOnly"]
                        and datetime.fromisoformat(r["startedAt"].replace("Z", "+00:00")).timestamp() >= launched - 60]
            if matching:
                path, report = max(matching, key=lambda v: v[1]["startedAt"])
                progress = (report["status"], report["phase"], len(report["attempts"]), len(report["minutes"]))
                if progress != last_progress:
                    status(model=model, status=report["status"], phase=report["phase"], attempts=len(report["attempts"]),
                           minutes=len(report["minutes"]), report=path.name)
                    last_progress = progress
                if report["status"].startswith(("completed", "failed", "cancelled")):
                    outcomes.append({"model": model, "status": report["status"], "report": path.name,
                                     "completeRequestedProtocol": complete_report(report)})
                    save(OUT / "outcomes.json", outcomes)
                    if report["status"].startswith("completed") and args.instruments:
                        try:
                            profile_memory(args, model, cache)
                        except Exception as error:
                            save(OUT / f"{model}-profiling-error.json", {"error": str(error),
                                "note": "Speed/battery evidence preserved; on-device OS peak and generation samples remain available."})
                    break
            process_file = OUT / "latest-processes.json"
            process = device(args, ["info", "processes", "--search", "OfflineHiking", "--json-output", str(process_file), "--timeout", "15"], check=False, timeout=25)
            if process.returncode == 0:
                data = json.loads(process_file.read_text())
                if "runningProcesses" not in data.get("result", {}):
                    raise RuntimeError("Unexpected process-list schema; refusing to infer app exit")
                processes = data["result"]["runningProcesses"]
                no_process_count = no_process_count + 1 if not processes else 0
                if no_process_count >= 3:
                    incident = {"model": model, "status": "unexpected_process_exit", "report": matching[-1][0].name if matching else None,
                                "note": "Three successful process-list queries found no app; inspect crash logs for cause."}
                    save(OUT / f"{model}-interruption.json", incident)
                    outcomes.append(incident); save(OUT / "outcomes.json", outcomes)
                    device(args, ["copy", "from", "--domain-type", "systemCrashLogs", "--source", ".",
                                  "--destination", str(OUT / "crash-logs"), "--timeout", "30"], check=False, timeout=45)
                    break
            else:
                status(model=model, status="transport_unavailable", note="Not counted as model failure; app may still be running")
            time.sleep(15)
        else:
            status(model=model, status="host_wait_timeout", note="Partial records preserved; not classified as crash")
            raise TimeoutError(model)
    if not args.only:
        film(args, cache)
    status(status="all_conditions_finished", outcomes=outcomes)


if __name__ == "__main__":
    main()
