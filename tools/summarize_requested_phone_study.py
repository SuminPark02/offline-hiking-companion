#!/usr/bin/env python3
"""Summarize only new phone-study evidence, keeping incomplete runs and errors visible."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import statistics

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "docs/data/phone-study-ko-ten-2026-12-02"


def stats(rows, field):
    values = [r[field] for r in rows if r.get(field) is not None]
    return {"n": len(values), "mean": statistics.mean(values) if values else None,
            "sampleSD": statistics.stdev(values) if len(values) > 1 else None}


def group(rows):
    return {key: stats(rows, key) for key in ["firstTokenSeconds", "totalSeconds", "generationSeconds",
                                           "generatedTokens", "tokensPerSecond"]}


def number(value):
    return "미측정/해당 없음" if value is None else f"{value:.3f}"


def main():
    DATA.mkdir(parents=True, exist_ok=True)
    results = []
    runs = [(p, json.loads(p.read_text())) for p in sorted(DATA.glob("study-*.json"))]
    runs = [(p, r) for p, r in runs if not r["demoOnly"] and r.get("protocolID") == "ko-pace-ten-unplugged-v3"]
    latest = {}
    for path, raw in runs:
        if raw["model"] not in latest or raw["startedAt"] > latest[raw["model"]][1]["startedAt"]:
            latest[raw["model"]] = (path, raw)
    archived = [{"model": r["model"], "report": p.name, "status": r["status"],
                 "attempts": len(r["attempts"]), "includedInCurrentStatistics": False,
                 "outputs": [{k: a.get(k) for k in ["phase", "repetition", "answer", "error", "rawStages"]} for a in r["attempts"]]}
                for p, r in runs if p != latest[r["model"]][0]]
    for path, raw in latest.values():
        if raw["demoOnly"] or raw.get("protocolID") != "ko-pace-ten-unplugged-v3":
            continue
        rows = raw["attempts"]
        scenarios = []
        for scenario in raw["scenarios"]:
            if scenario["id"] != "pace_question":
                continue
            selected = [r for r in rows if r["phase"] == "speed" and r["scenario"] == scenario["id"]]
            successful = [r for r in selected if not r.get("error") and "answer" in r]
            failed = [r for r in selected if r not in successful]
            scenarios.append({"id": scenario["id"], "input": scenario["state"],
                "productionPath": scenario["productionPath"], "requestedTotalAttempts": 10, "requestedWarmAttempts": 9,
                "observedWarmAttempts": len(selected), "successfulAppResponses": len(successful),
                "pipelineCompletedResponses": len(successful),
                "successFieldMeaning": "App pipeline returned after schema/selection validation; not a semantic correctness score",
                "semanticAccuracy": "not formally scored; inspect saved answers against the scenario",
                "failedAppResponses": len(failed), "warmSuccessfulStatistics": group(successful),
                "warmFailureTerminationStatistics": group(failed),
                "errors": dict(Counter(r["error"] for r in failed)),
                "sampledGenerationPeakBytes": max((r.get("sampledGenerationPeakBytes", 0) for r in selected), default=0) or None,
            })
        stress = [s["observation"] for s in raw["samples"] if s["phase"] in {"cold", "speed"}]
        battery_states = sorted({s["batteryState"] for s in stress})
        battery_valid = (len(rows) == 10 and bool(stress) and battery_states == ["unplugged"]
                         and raw.get("batteryStart", {}).get("batteryState") == "unplugged"
                         and raw.get("batteryEnd", {}).get("batteryState") == "unplugged")
        start = raw.get("batteryStart", {}).get("batteryPercent")
        end = raw.get("batteryEnd", {}).get("batteryPercent")
        cold = [r for r in rows if r["phase"] == "cold"]
        active_power = [s["observation"]["batteryState"] for s in raw["samples"] if s["phase"] in {"cold", "speed", "stress"}]
        boundary_power = [r[k]["batteryState"] for r in rows for k in ("before", "after")]
        speed_power = [s["observation"]["batteryState"] for s in raw["samples"] if s["phase"] in {"cold", "speed"}]
        speed_power += [r[k]["batteryState"] for r in rows if r["phase"] in {"cold", "speed"} for k in ("before", "after")]
        results.append({"model": raw["model"], "modelSHA256": raw["modelSHA256"], "report": path.name,
            "reportSHA256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "status": raw["status"], "device": raw["device"], "operatingSystem": raw["operatingSystem"],
            "startedAt": raw["startedAt"], "finishedAt": raw.get("finishedAt"),
            "powerControl": {"recordedActivePowerStates": sorted(set(active_power + boundary_power)),
                "speedRecordedPowerStates": sorted(set(speed_power)),
                "allRecordedInferenceSamplesUnplugged": bool(active_power) and set(active_power + boundary_power) == {"unplugged"}},
            "coldStart": cold, "initialLoadSeconds": cold[0].get("loadSeconds") if cold else None,
            "scenarios": scenarios,
            "measurement": {"requestedCalls": 10, "completedCalls": len(rows),
                "additionalTenMinuteTest": False, "minutes": raw["minutes"],
                "actualDurationSeconds": raw["batteryEnd"]["uptime"] - raw["batteryStart"]["uptime"]
                    if raw.get("batteryStart") and raw.get("batteryEnd") else None,
                "batteryStartPercent": start, "batteryEndPercent": end,
                "batteryStates": battery_states, "validUnpluggedBatteryTest": battery_valid,
                "batteryDropPercentagePoints": start - end if battery_valid and start is not None and end is not None else None,
                "note": "Battery and thermal measured during the 10 calls. Duration differs by model; not a fixed-duration power comparison. OS percentage resolution; not watts or joules."},
            "memory": {"sampledGenerationPeakBytes": max((r.get("sampledGenerationPeakBytes", 0) for r in rows), default=0) or None,
                "processLifetimePeakBytes": max((s["observation"].get("lifetimePeakFootprintBytes", 0) for s in raw["samples"]), default=0) or None,
                "instrumentsArtifacts": [p.name for p in DATA.glob(raw["model"] + "-memory*")],
                "instrumentsStatus": json.loads((DATA / (raw["model"] + "-profiling.json")).read_text())
                    if (DATA / (raw["model"] + "-profiling.json")).exists() else None,
                "verifiedInstrumentsPeakBytes": None,
                "method": "250ms generation-phase app footprint lower bound; OS lifetime peak includes loading/UI; separate Instruments Activity Monitor trace if available"},
            "outputs": [{k: r.get(k) for k in ["id", "phase", "scenario", "repetition", "answer", "error", "rawStages"]} for r in rows],
            "limitations": raw["limitations"],
        })
    summary = {"protocol": "ko-pace-ten-unplugged-v3", "exactUserQuestion": "내 페이스 어때?", "totalCallsPerModel": 10, "results": results,
        "archivedRuns": archived,
        "successDefinition": "successfulAppResponses/warmSuccessfulStatistics describe app pipeline completion only; they do not establish relevant or correct answers",
        "statistic": "arithmetic mean ± sample SD (ddof=1); success and failures separate",
        "ttft": "first A JSON generation token from actor entry; visible response is not streamed",
        "productionSchedule": "on user question; automatic guidance is rule-based; no 30-second LLM timer",
        "newVsOld": "Only Korean-question v2 study files included. Earlier English-question study and November 24 evidence excluded. Actual charging states retained.",
        "incidents": [json.loads(p.read_text()) for p in DATA.glob("*-interruption.json")],
        "recording": json.loads((DATA / "recording.json").read_text()) if (DATA / "recording.json").exists() else None}
    (DATA / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n")
    lines = ["한국어 질문 재측정 — 2026-12-02 · 모델당 총 10회", "질문: 내 페이스 어때? / 실행 순서: SFT 3B → 0.5B → 1.5B → 학습 전 0.5B → 1.5B → 3B", "첫 cold 1회 + warm 9회. 비충전 상태에서 속도·메모리·발열·배터리를 함께 측정. 별도 10분 시험 없음.", "", "진행 중인 기록도 포함합니다. status와 시도 수를 확인하세요.",
        "이전 영어 질문 결과는 별도 보존하며 이번 집계에 섞지 않습니다. 충전 여부는 원본에 보존합니다.",
        "실제 앱 LLM은 사용자 질문 시 호출. 이번에는 같은 NORMAL 가상 페이스로 질문을 연속 10회 반복합니다.",
        "TTFT는 첫 A JSON 토큰까지이며, 화면 응답은 생성 완료 후 한 번에 표시됩니다.",
        "앱 처리 완료는 형식·선택 검증을 통과해 반환됐다는 뜻이며 답변 정확도가 아닙니다. 현재 확인된 일반 안내·질문과 무관한 답변도 처리 완료에 포함됩니다.",
        "토큰은 A+B JSON 기준. 평균±표준편차는 warm 처리 완료/실패를 분리한 표본 통계입니다.",
        "생성 중 메모리는 250ms 앱 footprint 샘플 최대(하한), OS 최고치는 로딩·UI를 포함한 프로세스 전체 lifetime peak입니다.",
        "Instruments 기록은 시도했지만 유효한 메모리 표를 얻지 못해 Instruments 수치를 제시하지 않습니다.", ""]
    for r in results:
        lines += [f"{r['model']} — {r['status']}", f"원본: {r['report']}",
                  f"최초 모델 로드: {number(r['initialLoadSeconds'])} s"]
        for cold in r["coldStart"]:
            lines.append("  cold: " + "; ".join(f"{k}={number(cold.get(k))}" for k in
                ["firstTokenSeconds", "totalSeconds", "loadSeconds", "generationSeconds", "generatedTokens", "tokensPerSecond"]))
            if cold.get("error"):
                lines.append("  cold error: " + cold["error"])
        for s in r["scenarios"]:
            lines.append(f"  {s['id']}: warm {s['observedWarmAttempts']}/9, 앱 처리 완료 {s['successfulAppResponses']}, 처리 실패 {s['failedAppResponses']}")
            for label, field in [("처리 완료", "warmSuccessfulStatistics"), ("실패 종료", "warmFailureTerminationStatistics")]:
                if s[field]["totalSeconds"]["n"] == 0:
                    continue
                for key, v in s[field].items():
                    lines.append(f"    {label} {key}: n={v['n']}; {number(v['mean'])} ± {number(v['sampleSD'])}")
        memory = r["memory"]
        lines += ["  생성 중 관측 앱 메모리 최대: " + number(memory['sampledGenerationPeakBytes'] / 1024**2 if memory['sampledGenerationPeakBytes'] is not None else None) + " MiB (250ms 샘플, 하한)",
                  "  OS 프로세스 전체 메모리 최고치: " + number(memory['processLifetimePeakBytes'] / 1024**2 if memory['processLifetimePeakBytes'] is not None else None) + " MiB (로딩·UI 포함)",
                  "  속도 시험 관측 충전 상태: " + ", ".join(r['powerControl']['speedRecordedPowerStates'])]
        t = r["measurement"]
        lines += [f"  완료 요청 {t['completedCalls']}/10; 실제 측정 시간 {number(t['actualDurationSeconds'])}초; 별도 10분 시험 없음",
                  f"  배터리: {number(t['batteryStartPercent'])}% → {number(t['batteryEndPercent'])}%; 비충전 시험 유효={t['validUnpluggedBatteryTest']}",
                  "  분별 thermalState: " + ", ".join(f"{m['minute']}분={m['observation']['thermal']}" for m in t["minutes"]),
                  "  저장 출력 전체 (rawStages는 모델 원시 JSON, answer는 앱 조립 문장):"]
        for o in r["outputs"]:
            lines.append(json.dumps(o, ensure_ascii=False))
        lines.append("")
    (DATA / "results.txt").write_text("\n".join(lines) + "\n")
    print(json.dumps({"reports": len(results), "complete": sum(r["status"].startswith("completed") for r in results)}, ensure_ascii=False))


if __name__ == "__main__":
    main()
