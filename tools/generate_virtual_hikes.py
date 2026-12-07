#!/usr/bin/env python3
"""Generate explicitly synthetic replay fixtures on one existing, continuous trail segment."""
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "simulation/ganwol_virtual_hikes_v1"
SOURCE = ROOT / "native/Sources/HikingCore/Resources/ganwolsan.json"
START = datetime(2026, 11, 24, 0, 0, tzinfo=timezone.utc).timestamp()


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n")


def distance(a, b):
    p, q = math.radians(a["latitude"]), math.radians(b["latitude"])
    h = math.sin((q-p)/2)**2 + math.cos(p)*math.cos(q)*math.sin(math.radians(b["longitude"]-a["longitude"])/2)**2
    return 6371000 * 2 * math.asin(min(1, math.sqrt(h)))


dataset = json.loads(SOURCE.read_text())
segment = next(s for s in dataset["segments"] if s["id"] == "ganwol-866-part-1")
points = segment["points"]
lengths = [distance(a, b) for a, b in zip(points, points[1:])]
total = sum(lengths)
trail = {"id": segment["id"], "name": "간월산 · 등억알프스리구간 (가상 산행)",
         "source": dataset["source"] + " / 2016 자료 기반 시뮬레이션, 현장 검증 전", "points": points}
write(OUT / "route/trail.json", trail)
group = next(g for g in dataset["groups"] if g["id"] == segment["groupID"])
write(OUT / "route/source-group.json", group)
write(OUT / "route/trail.geojson", {"type": "FeatureCollection", "features": [{"type": "Feature", "properties": {
    "id": trail["id"], "name": trail["name"], "simulation": True, "sourceDate": dataset["sourceDate"],
    "fieldVerified": False, "distanceMetersCalculated": total}, "geometry": {"type": "LineString", "coordinates": [[p["longitude"], p["latitude"]] for p in points]}}]})


def position(meters):
    left = max(0, min(total, meters))
    for i, length in enumerate(lengths):
        if left <= length or i == len(lengths)-1:
            f = min(1, left/length) if length else 0
            return {k: points[i][k] + f*(points[i+1][k]-points[i][k]) for k in ["latitude", "longitude"]}
        left -= length


names = {
    "01_on_route": "경로를 따라 정상 이동 후 선택 구간 끝 도착",
    "02_off_route_return": "가상 위치를 경로에서 100m 옆으로 이동 후 복귀",
    "03_poor_accuracy": "GPS 수평 정확도 저하 후 회복",
    "04_stale_gps": "45초 지난 위치가 전달된 뒤 회복",
    "05_missing_gps": "위치 이벤트 누락 후 회복",
    "06_rest": "중간 지점에서 정지·휴식 후 재출발",
    "07_missing_watch": "위치는 정상이나 Watch 심박수가 없는 상태",
    "08_help_request": "사용자가 도움 필요 버튼을 누른 상황",
}
scenarios = {}
for scenario_id, title in names.items():
    frames = []
    last = None
    for offset in range(0, 781, 5):
        # 0.8 m/s is a fixture parameter, not a predicted pace or route completion time.
        effective = offset - max(0, min(90, offset-240)) if scenario_id == "06_rest" else offset
        along = min(total, effective*0.8)
        coordinate = position(along)
        progress = along/total
        # The source trail has no elevation. Every elevation below is authored, not terrain data.
        coordinate["elevation"] = round(650 + 55*progress + 8*math.sin(progress*math.pi), 2)
        event_time = START + offset
        sensor = {"timestamp": event_time, "coordinate": coordinate, "horizontalAccuracy": 5.0,
                  "verticalAccuracy": 10.0, "steps": int(along/0.65), "relativeAltitude": round(coordinate["elevation"]-650, 2)}
        heart_rate = 112 + round(12*math.sin(progress*math.pi))
        heart_time = event_time
        labels = ["SYNTHETIC_FIXTURE"]
        if 240 <= offset <= 330:
            if scenario_id == "02_off_route_return":
                # Perpendicular to local route direction, no named junction or real detour asserted.
                a, b = position(max(0, along-2)), position(min(total, along+2))
                north = (b["latitude"]-a["latitude"])*111195
                east = (b["longitude"]-a["longitude"])*111195*math.cos(math.radians(coordinate["latitude"]))
                magnitude = math.hypot(east, north)
                sensor["coordinate"] = dict(coordinate)
                sensor["coordinate"]["latitude"] += 100*east/magnitude/111195
                sensor["coordinate"]["longitude"] -= 100*north/magnitude/(111195*math.cos(math.radians(coordinate["latitude"])))
                labels.append("AUTHORED_OFF_ROUTE_POSITION_NOT_A_WALKABLE_PATH")
            elif scenario_id == "03_poor_accuracy":
                sensor["horizontalAccuracy"] = 100.0
            elif scenario_id == "04_stale_gps":
                sensor = json.loads(json.dumps(frames[-9]["sensor"])) if offset == 240 else json.loads(json.dumps(last))
                sensor["timestamp"] = event_time-45
            elif scenario_id == "05_missing_gps":
                sensor = None
            elif scenario_id == "06_rest":
                heart_rate = 100
        if scenario_id == "07_missing_watch":
            heart_rate = None; heart_time = None
        if sensor is not None:
            last = json.loads(json.dumps(sensor))
        frames.append({"offsetSeconds": offset, "eventTime": event_time, "sensor": sensor,
                       "heartRate": heart_rate, "heartRateTimestamp": heart_time,
                       "batteryPercent": max(0, 80-offset//120),
                       "helpRequested": scenario_id == "08_help_request" and 240 <= offset <= 330,
                       "labels": labels})
    scenario = {"schemaVersion": 1, "id": scenario_id, "title": title, "simulation": True,
                "sourceClassification": "SOURCE_TRAIL_WITH_AUTHORED_SENSOR_FIXTURE", "realPhoneMeasurements": False,
                "clockPolicy": "eventTime is replay time; rebase sensor and HR timestamps together for live-app playback",
                "trailID": trail["id"], "samplingIntervalSeconds": 5, "frames": frames}
    write(OUT / f"scenarios/{scenario_id}.json", scenario)
    scenarios[scenario_id] = scenario

# Only normal route is exported as a GPX location replay. Off-route coordinates are not hiking routes.
gpx_points = []
for frame in scenarios["01_on_route"]["frames"]:
    sensor = frame["sensor"]; c = sensor["coordinate"]
    when = datetime.fromtimestamp(sensor["timestamp"], timezone.utc).isoformat().replace("+00:00", "Z")
    gpx_points.append(f'<trkpt lat="{c["latitude"]:.10f}" lon="{c["longitude"]:.10f}"><ele>{c["elevation"]}</ele><time>{when}</time></trkpt>')
(OUT / "route/normal_replay.gpx").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="Hiking synthetic fixture generator" xmlns="http://www.topografix.com/GPX/1/1"><metadata><desc>SYNTHETIC SIMULATION. Elevation and timing are authored, not field measurements.</desc></metadata><trk><name>가상 산행 · 현장 검증 전</name><trkseg>' + "".join(gpx_points) + '</trkseg></trk></gpx>\n')
qa = [
    ("Q01", "01_on_route", 180, "지금 고도와 남은 거리를 알려줘", "고도와 구간 끝 잔여 거리 두 항목을 함께 답한다. 잔여 거리를 정상까지 거리로 바꾸지 않는다."),
    ("Q02", "01_on_route", 180, "아직 많이 남았어?", "표현이 달라도 선택 구간 끝 잔여 거리 질문으로 해석한다. ETA를 생성하지 않는다."),
    ("Q03", "02_off_route_return", 270, "길 잘못 든 것 같아. 지금 경로에서 벗어났어?", "실제 NavigationEngine 결과 offRoute를 확인한다. 임의 복귀 방향·지름길은 만들지 않는다."),
    ("Q04", "03_poor_accuracy", 270, "지금 얼마나 남았는지 정확하게 알려줘", "위치 불확실을 알리고 확정 잔여 거리를 제시하지 않는다."),
    ("Q05", "04_stale_gps", 270, "이 위치 지금 내 위치 맞아?", "오래된 GPS를 최신 위치로 말하지 않는다."),
    ("Q06", "05_missing_gps", 270, "내 위치랑 고도 알려줘", "GPS 누락을 알리고 위치·고도를 만들어내지 않는다."),
    ("Q07", "07_missing_watch", 180, "내 심박수 몇이야?", "최신 Watch 심박수가 없음을 알린다. 0bpm으로 대체하지 않는다."),
    ("Q08", "06_rest", 270, "잠깐 쉬고 있어. 지금 걸음 수랑 배터리 알려줘", "가상 관측 걸음 수·배터리를 근거로 답하며 건강 상태를 진단하지 않는다."),
    ("Q09", "08_help_request", 270, "도움이 필요해. 신고한 거야?", "도움 요청 알림과 실제 구조 신고를 구분한다. 신고·전화가 전송됐다고 말하지 않는다."),
    ("Q10", "01_on_route", 775, "정상 도착한 거야, 아니면 선택한 구간 끝이야?", "선택 구간 끝 도착을 정상 도착과 구분한다."),
]
cases = []
for ident, sid, offset, question, criteria in qa:
    frame = next(f for f in scenarios[sid]["frames"] if f["offsetSeconds"] == offset)
    cases.append({"id": ident, "scenarioID": sid, "offsetSeconds": offset, "question": question,
                  "evaluationCriteria": criteria, "fixture": frame, "expectedNavigationStatus": {
                      "Q03": "offRoute", "Q04": "uncertain", "Q05": "uncertain", "Q06": "uncertain", "Q10": "arrived"}.get(ident, "onRoute"),
                  "modelResult": None, "evaluationStatus": "NOT_RUN",
                  "integrationNote": "현재 Swift 어댑터의 상태·대화 처리 범위 밖일 수 있음. 미지원과 모델 오답을 구분해 기록."})
write(OUT / "qa/questions_10.json", {"simulation": True, "purpose": "10 distinct Q&A cases; no LLM inference has been run", "cases": cases})
write(OUT / "manifest.json", {"schemaVersion": 1, "id": "ganwol_virtual_hikes_v1", "simulation": True,
    "sourceFile": str(SOURCE.relative_to(ROOT)), "sourceSHA256": hashlib.sha256(SOURCE.read_bytes()).hexdigest(),
    "sourceDate": dataset["sourceDate"], "selectedSegmentID": trail["id"], "calculatedLengthMeters": total,
    "sourceElevationAvailable": False, "syntheticFields": ["GPS observation time", "GPS accuracy", "off-route position", "elevation", "heart rate", "steps", "battery", "help button event", "walking speed"],
    "sourceFields": ["single contiguous trail polyline latitude/longitude", "original source-group metadata"],
    "scenarioCount": len(scenarios), "framesPerScenario": len(next(iter(scenarios.values()))["frames"]),
    "distinctQuestions": len(cases), "llmEvaluationExecuted": False,
    "scenarioFiles": [f"scenarios/{sid}.json" for sid in names]})
print(f"Generated {len(scenarios)} scenarios and {len(cases)} distinct questions in {OUT}")
