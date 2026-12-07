#!/usr/bin/env python3
"""Export archived phone evidence, explicitly separating it from requested new tests."""
import hashlib
import json
from pathlib import Path
import statistics

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs/data/model-comparison-2026-11-24"
OUT = ROOT / "docs/data/benchmark-request-2026-12-02"


def read(path):
    return json.loads(path.read_text())


def stats(values):
    values = [v for v in values if v is not None]
    return {
        "n": len(values),
        "mean": statistics.mean(values) if values else None,
        "sampleSD": statistics.stdev(values) if len(values) > 1 else None,
    }


def metrics(rows):
    return {
        "ttftSeconds": {"n": 0, "mean": None, "sampleSD": None},
        "totalResponseSeconds": stats([r.get("seconds") for r in rows]),
        "generationSeconds": stats([r.get("generationSeconds") for r in rows]),
        "generatedTokens": stats([r.get("generatedTokens") for r in rows]),
        "generationTokensPerSecond": stats([
            r["generatedTokens"] / r["generationSeconds"]
            for r in rows if r.get("generationSeconds", 0) > 0 and "generatedTokens" in r
        ]),
    }


def display(value):
    return "미측정/해당 없음" if value is None else f"{value:.3f}"


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    index = read(SOURCE / "summary.json")["results"]
    results = []
    for item in index:
        path = SOURCE / item["report"]
        raw = read(path)
        rows = [r for r in raw["rows"] if r["mode"] != "rule"]
        assert len(rows) == 10 and raw["status"].startswith("completed"), path
        successes = [r for r in rows if r.get("validated") and not r.get("error")]
        failures = [r for r in rows if r not in successes]
        warm_successes = [r for r in successes if r["mode"].startswith("warm")]
        warm_failures = [r for r in failures if r["mode"].startswith("warm")]
        cold = next(r for r in rows if r["mode"] == "cold")
        results.append({
            "model": raw["model"],
            "stage": "SFT-v7" if "-v7-" in raw["model"] else "Qwen2.5-Instruct-no-domain-LoRA",
            "sourceFile": str(path.relative_to(ROOT)),
            "sourceSHA256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "requestedScenariosMeasured": False,
            "actualQuestion": raw["question"],
            "actualSyntheticInput": raw["syntheticInput"],
            "attempts": len(rows), "successfulAppResponses": len(successes),
            "failedAppResponses": len(failures),
            "crashStatus": "no crash recorded in this completed batch; no separate crash-log analysis",
            "coldStart": {"row": cold, "ttftSeconds": None},
            "initialModelLoadSeconds": cold.get("loadSeconds"),
            "warmSuccessfulResponses": metrics(warm_successes),
            "warmFailedAttempts": metrics(warm_failures),
            "allSuccessfulResponsesIncludingCold": metrics(successes),
            "allFailedAttemptsIncludingCold": metrics(failures),
            "memory": {
                "generationPeakBytes": None,
                "xcodeOrInstrumentsPeakBytes": None,
                "observedAppFootprintMaxMiB": item["observedFootprintMaxMiB"],
                "method": "0.5-second app phys_footprint samples and request boundaries; measurement period excluding cooldown",
                "limitation": "not instantaneous peak, not generation-only, not model-only RAM",
            },
            "thermalAndBattery": {
                "requestedTenMinutePeriodicTest": "not performed",
                "startBatteryPercent": item["startBatteryPercent"],
                "endBatteryPercent": item["endBatteryPercent"],
                "chargingStates": item["chargingStates"],
                "thermalStates": item["thermalStates"],
                "startThermal": item["startThermal"], "endThermal": item["endThermal"],
                "cooldownSeconds": raw.get("cooldownSeconds"),
                "cooldownMethod": "wait for nominal; no fixed 60–120 second minimum",
                "batteryConsumptionConclusion": None,
                "limitation": "USB charging; these levels do not measure battery consumption",
            },
            "outputs": [{"mode": r["mode"], "answer": r.get("answer"),
                         "error": r.get("error"), "validated": r.get("validated", False)} for r in rows],
            "rawModelTokenText": None,
            "rawModelTokenTextStatus": "A/B JSON token text was not retained; answer is app-rendered text, not raw generation",
            "archivedPhoneReport": raw,
        })
    result = {
        "schemaVersion": 1,
        "preparedDateAsiaSeoul": "2026-12-02", "measurementDate": "2026-11-24",
        "status": "existing_results_only; requested new experiment not performed",
        "device": "iPhone 14 (iPhone14,7)",
        "actualProtocol": read(SOURCE / "experiment-protocol.json"),
        "appCallSchedule": {
            "basis": "current workspace source inspected 2026-12-02; not verification of installed binary",
            "llm": "on user question; no fixed periodic inference timer",
            "paceObservationWindowSeconds": 30,
            "navigationGuidance": "rule engine; explain() does not invoke LLM",
            "navigationRefresh": "on navigation status change or >=120 seconds, foreground with a location update",
            "ragObservationCaptureSeconds": 300,
            "ragObservationCaptureInvokesLLM": False,
            "evidence": ["native/iOS/HikeModel.swift", "native/iOS/Naismith.swift",
                         "native/Sources/HikingLLM/QwenRuntime.swift"],
        },
        "requestedCoverage": {
            "models": "all three SFT and all three Instruct controls measured under OLD protocol",
            "uphillFastAutomaticAlert": "not measured; current automatic navigation path uses rules",
            "howsMyPaceQuestion": "not measured",
            "normalPaceMaintenance": "not measured",
            "tenWarmRepeatsPerScenario": "not measured; old test has 1 cold + 9 warm per model for one different question",
            "ttft": "not recorded; prefill time cannot substitute for TTFT",
            "modelLoadOnce": "recorded in first request",
            "generationPeakMemory": "not measured; sampled app footprint available",
            "tenMinuteThermalBatteryAtAppCadence": "not performed",
            "allSavedAppOutputs": "included; raw A/B JSON outputs were not retained",
            "freeQuestionScreenshot": "not present in selected evidence; not captured in this export",
        },
        "metricDefinitions": {
            "sampleSD": "sample standard deviation, ddof=1; null when n<2",
            "warmStatistics": "9 reuse attempts; successful and failed attempts separated",
            "totalResponseSeconds": "actor execution to return; includes load, A/B prefill/generation, validation and rendering; excludes queue, speech and UI",
            "generatedTokens": "A+B structured JSON token counts; not displayed answer token count",
            "generationSeconds": "sum of A/B generation time; excludes prefill and loading",
            "generationTokensPerSecond": "per-request generatedTokens/generationSeconds, then arithmetic mean and sample SD",
            "contractPass": "app schema and selection validation, not general semantic accuracy",
            "cold": "model not resident; OS/GPU caches not controlled",
            "failure": "partial or rejected app workflow; not necessarily a crash or inability to run model",
        },
        "pretrained3BInstallIncident": read(SOURCE / "last-condition-install-error.json"),
        "results": results,
    }
    (OUT / "results.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    lines = [
        "기존 iPhone 실험 결과 정리 — 작성 2026-12-02 / 측정 2026-11-24",
        "새 실험은 실행하지 않았습니다. 요청한 세 시나리오의 결과가 아닙니다.",
        "기기: iPhone 14. 각 모델 질문 하나를 1 cold + 9 warm, 총 10회 반복.",
        "질문: 지금 고도와 남은 거리를 알려줘",
        "입력: 고도 812m / 잔여 거리 1250m / 심박수 112bpm / 걸음 2100 (가상)",
        "모델: SFT v7 및 도메인 LoRA 미병합 Qwen2.5 Instruct, Q4_K_M.",
        "현재 소스 기준 LLM은 사용자 질문 시 호출. 30초는 페이스 계산 구간.",
        "자동 경로 안내는 규칙 엔진. 5분 관측 저장도 LLM 추론이 아님.",
        "현재 설치된 앱 바이너리의 호출 주기를 검증한 것은 아닙니다.",
        "",
        "미측정: 요청한 세 시나리오, 시나리오별 10 warm 반복, TTFT, 생성 중 peak memory,",
        "10분 주기 호출 발열·배터리 시험, 해당 시험의 1분 간격 thermalState, 화면 캡처.",
        "저장 응답 전부를 아래에 수록. 모델 원시 A/B JSON 텍스트는 당시 저장하지 않음.",
        "토큰은 화면 문장이 아닌 A+B 구조화 JSON 생성 토큰. TTFT를 prefill로 대체하지 않음.",
        "메모리는 관측된 앱 footprint 최대이며 절대 peak가 아님. USB 충전 중이므로 배터리 소모 추정 불가.",
        "base의 실패는 앱 계약 검증/지원 범위 오류이며 모델 실행 불가나 앱 크래시로 분류하지 않음.",
        "학습 전 3B 설치 공간 부족은 이후 해결되어 10회 측정 완료. JSON에 사건 원본 포함.",
        "평균±표준편차는 warm 성공/실패를 구분하며 표본 표준편차(ddof=1) 사용.",
    ]
    for r in results:
        lines += ["", r["model"], f"앱 응답 완료 {r['successfulAppResponses']}/10; 실패 {r['failedAppResponses']}/10",
                  f"cold 전체 {display(r['coldStart']['row'].get('seconds'))}초; 최초 모델 로드 {display(r['initialModelLoadSeconds'])}초"]
        for label, key in [("warm 성공", "warmSuccessfulResponses"), ("warm 실패 종료까지", "warmFailedAttempts")]:
            m = r[key]
            lines.append(f"{label} n={m['totalResponseSeconds']['n']}")
            for name in ["totalResponseSeconds", "generationSeconds", "generatedTokens", "generationTokensPerSecond"]:
                lines.append(f"  {name}: {display(m[name]['mean'])} ± {display(m[name]['sampleSD'])}")
        t = r["thermalAndBattery"]
        lines += [f"관측 앱 footprint 최대 {r['memory']['observedAppFootprintMaxMiB']:.2f} MiB",
                  f"thermal {t['startThermal']} → {t['endThermal']}; 관측 상태 {', '.join(t['thermalStates'])}",
                  f"배터리 {display(t['startBatteryPercent'])}% → {display(t['endBatteryPercent'])}% ({', '.join(t['chargingStates'])})",
                  f"nominal까지 냉각 대기 {display(t['cooldownSeconds'])}초; 고정 1–2분 휴식 조건 아님",
                  f"원본: {r['sourceFile']}", "저장된 앱 응답/오류 전부:"]
        for o in r["outputs"]:
            lines.append(f"  [{o['mode']}] answer={json.dumps(o['answer'], ensure_ascii=False)}; error={json.dumps(o['error'], ensure_ascii=False)}")
    (OUT / "results.txt").write_text("\n".join(lines) + "\n")
    print(json.dumps({"output": str(OUT), "models": len(results), "attempts": sum(r["attempts"] for r in results)}, ensure_ascii=False))


if __name__ == "__main__":
    main()
