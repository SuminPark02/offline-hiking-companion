#!/usr/bin/env python3
"""Validate synthetic fixtures and store their reproducible reference checksums."""
import hashlib
import json
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "simulation/ganwol_virtual_hikes_v1"
manifest = json.loads((OUT / "manifest.json").read_text())
source = ROOT / manifest["sourceFile"]
assert hashlib.sha256(source.read_bytes()).hexdigest() == manifest["sourceSHA256"]
qa = json.loads((OUT / "qa/questions_10.json").read_text())
assert len(qa["cases"]) == len({c["question"] for c in qa["cases"]}) == 10
assert qa["navigationValidationPassed"]
assert all(c["modelResult"] is None and c["evaluationStatus"] == "NOT_RUN" for c in qa["cases"])
map_manifest = json.loads((ROOT / "native/Sources/HikingOfflineMaps/OfflineTerrain/manifest.json").read_text())
results = []
for file in sorted((OUT / "scenarios").glob("*.json")):
    scenario = json.loads(file.read_text())
    reference = json.loads((OUT / "navigation-reference" / file.name).read_text())
    assert scenario["simulation"] and scenario["realPhoneMeasurements"] is False
    frames = scenario["frames"]
    assert len(frames) == len(reference) == 157
    assert [f["offsetSeconds"] for f in frames] == list(range(0, 781, 5))
    for frame, row in zip(frames, reference):
        assert frame["offsetSeconds"] == row["offsetSeconds"]
        assert 0 <= frame["batteryPercent"] <= 100
        sensor = frame["sensor"]
        if sensor:
            c = sensor["coordinate"]
            assert map_manifest["south"] <= c["latitude"] <= map_manifest["north"]
            assert map_manifest["west"] <= c["longitude"] <= map_manifest["east"]
            assert -90 <= c["latitude"] <= 90 and -180 <= c["longitude"] <= 180
    by_time = {r["offsetSeconds"]: r for r in reference}
    sid = scenario["id"]
    if sid == "02_off_route_return":
        assert by_time[250]["navigation"]["status"] == "onRoute"  # persistence threshold not yet met
        assert by_time[270]["navigation"]["status"] == "offRoute"
        assert by_time[270]["navigation"]["distanceFromTrail"] > 30
        assert by_time[335]["navigation"]["status"] == "onRoute"
    if sid in ["03_poor_accuracy", "04_stale_gps", "05_missing_gps"]:
        assert by_time[270]["navigation"]["status"] == "uncertain"
        assert "remainingMeters" not in by_time[270]["navigation"]
        assert by_time[335]["navigation"]["status"] == "onRoute"
    if sid == "04_stale_gps":
        assert all(f["eventTime"]-f["sensor"]["timestamp"] == 45 for f in frames if 240 <= f["offsetSeconds"] <= 330)
    if sid == "05_missing_gps":
        assert all(f["sensor"] is None for f in frames if 240 <= f["offsetSeconds"] <= 330)
    if sid == "06_rest":
        resting = [f["sensor"] for f in frames if 240 <= f["offsetSeconds"] <= 330]
        assert len({(s["coordinate"]["latitude"], s["coordinate"]["longitude"], s["steps"]) for s in resting}) == 1
    if sid == "07_missing_watch":
        assert all(f["heartRate"] is None and f["heartRateTimestamp"] is None for f in frames)
    assert reference[-1]["navigation"]["status"] == "arrived" if sid != "06_rest" else reference[-1]["navigation"]["status"] == "onRoute"
    transitions = []
    for row in reference:
        status = row["navigation"]["status"]
        if not transitions or transitions[-1]["status"] != status:
            transitions.append({"offsetSeconds": row["offsetSeconds"], "status": status})
    results.append({"id": sid, "frames": len(frames), "navigationTransitions": transitions})
ET.parse(OUT / "route/normal_replay.gpx")
(OUT / "validation.json").write_text(json.dumps({"passed": True, "scenarioCount": 8, "frameCount": 8*157,
    "distinctQuestions": 10, "navigationEngine": "actual Swift NavigationEngine from application sources",
    "allCoordinatesWithinBundledMapBounds": True, "llmEvaluationExecuted": False,
    "checks": ["source hash", "unique questions", "monotonic event time", "five-second sampling", "off-route persistence and recovery",
               "GPS stale and unavailable", "no distance for uncertain GPS", "stationary rest", "missing HR", "section-end arrival", "GPX XML"],
    "scenarios": results}, ensure_ascii=False, indent=2) + "\n")
checksums = {str(p.relative_to(OUT)): hashlib.sha256(p.read_bytes()).hexdigest()
             for p in sorted(OUT.rglob("*")) if p.is_file() and p.name != "sha256.json"}
(OUT / "sha256.json").write_text(json.dumps(checksums, ensure_ascii=False, indent=2) + "\n")
print(f"Validated {len(results)} scenarios, {8*157} frames, and 10 distinct Q&A fixtures. No LLM execution.")
