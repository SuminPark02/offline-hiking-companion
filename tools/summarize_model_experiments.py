#!/usr/bin/env python3
"""Summarize raw iPhone experiment JSON without treating schema passes as accuracy."""
import json
from pathlib import Path
import statistics

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "docs/data/model-comparison-2026-11-24"
ORDER = [f"qwen25_{size}-{stage}-Q4_K_M" for stage in ["v7", "base"] for size in ["0p5b", "1p5b", "3b"]]
THERMALS = ["nominal", "fair", "serious", "critical"]


def median(values):
    return statistics.median(values) if values else None


def number(value, digits=2):
    return "—" if value is None else f"{value:.{digits}f}"


reports = {}
for file in sorted(DATA.glob("iphone-benchmark-*.json")):
    value = json.loads(file.read_text())
    if value.get("requestedLLMRequests") == 10 and value["status"].startswith("completed"):
        reports[value["model"]] = (file, value)

summary = []
for model in ORDER:
    if model not in reports:
        continue
    file, report = reports[model]
    attempts = [r for r in report["rows"] if r["mode"] != "rule"]
    valid = [r for r in attempts if r.get("validated") and not r.get("error")]
    rejected = [r for r in attempts if r.get("error") in {"invalidStructuredOutput", "unsupportedTrainedWorkflow"}]
    other_failures = [r for r in attempts if r not in valid and r not in rejected]
    warm = [r for r in valid if r["mode"].startswith("warm")]
    warm_times = [r["seconds"] for r in warm]
    errors_by_code = {}
    for attempt in attempts:
        if attempt.get("error"):
            errors_by_code.setdefault(attempt["error"], []).append(attempt)
    start = report.get("measurementStartedAt", report["startedAt"])
    observations = [o for o in report["observations"] if o["date"] >= start]
    observations += [r[k] for r in attempts for k in ["before", "after"] if k in r]
    thermal = sorted({o["thermal"] for o in observations}, key=THERMALS.index)
    timeline = sorted(report["observations"], key=lambda o: o["uptime"])
    timeline = [o for o in timeline if o["date"] >= start]
    thermal_durations = {state: 0.0 for state in THERMALS}
    for before, after in zip(timeline, timeline[1:]):
        thermal_durations[before["thermal"]] += max(0, after["uptime"] - before["uptime"])
    first = attempts[0].get("before", {}) if attempts else {}
    last = attempts[-1].get("after", {}) if attempts else {}
    row = {
        "model": model, "report": file.name, "status": report["status"], "attempts": len(attempts),
        "contractPassRatePercent": 100 * len(valid) / len(attempts) if attempts else None,
        "rejectedAttempts": len(rejected),
        "rejectionRatePercent": 100 * len(rejected) / len(attempts) if attempts else None,
        "otherFailedAttempts": len(other_failures),
        "contractPasses": len(valid), "errors": [{"mode": r["mode"], "error": r.get("error")} for r in attempts if r.get("error")],
        "allAttemptElapsedMedianSeconds": median([r["seconds"] for r in attempts if r.get("seconds") is not None]),
        "failedAttemptElapsedMedianSeconds": median([r["seconds"] for r in attempts if r.get("error") and r.get("seconds") is not None]),
        "errorBreakdown": [{"error": code, "count": len(items), "elapsedMedianSeconds": median([r["seconds"] for r in items if r.get("seconds") is not None])} for code, items in sorted(errors_by_code.items())],
        "coldSeconds": next((r["seconds"] for r in valid if r["mode"] == "cold"), None),
        "warmSuccessfulN": len(warm), "warmMedianSeconds": median(warm_times),
        "warmMeanSeconds": statistics.mean(warm_times) if warm_times else None,
        "warmSampleSDSeconds": statistics.stdev(warm_times) if len(warm_times) > 1 else None,
        "warmMinSeconds": min(warm_times, default=None), "warmMaxSeconds": max(warm_times, default=None),
        "warmPrefillMedianSeconds": median([r["prefillSeconds"] for r in warm if "prefillSeconds" in r]),
        "warmGenerationMedianSeconds": median([r["generationSeconds"] for r in warm if "generationSeconds" in r]),
        "successfulGeneratedTokens": sum(r.get("generatedTokens", 0) for r in valid),
        "allAttemptGeneratedTokens": sum(r.get("generatedTokens", 0) for r in attempts),
        "observedFootprintMaxMiB": max((o.get("footprintBytes", 0) for o in observations), default=0) / 1024**2,
        "thermalStates": thermal, "startThermal": first.get("thermal"), "endThermal": last.get("thermal"),
        "sampledThermalDurationSeconds": thermal_durations,
        "coldBeforeBrightness": first.get("brightness"),
        "warmBeforeBrightnessMedian": median([r["before"]["brightness"] for r in attempts if r["mode"].startswith("warm")]),
        "startBatteryPercent": first.get("batteryPercent"), "endBatteryPercent": last.get("batteryPercent"),
        "chargingStates": sorted({o["batteryState"] for o in observations}),
        "lowPowerModeStates": sorted({o["lowPowerMode"] for o in observations}),
        "modelFileBytes": report.get("modelFileBytes"), "modelSHA256": report.get("expectedBundledModelSHA256"),
        "appFileBytes": report.get("appFileBytes"),
        "aggregateGenerationTokensPerSecond": sum(r.get("generatedTokens", 0) for r in valid) / sum(r.get("generationSeconds", 0) for r in valid) if sum(r.get("generationSeconds", 0) for r in valid) > 0 else None,
        "allAttemptAggregateGenerationTokensPerSecond": sum(r.get("generatedTokens", 0) for r in attempts) / sum(r.get("generationSeconds", 0) for r in attempts) if sum(r.get("generationSeconds", 0) for r in attempts) > 0 else None,
        "deviceTemperatureCelsius": None, "ambientTemperatureCelsius": None,
        "cooldownSeconds": report.get("cooldownSeconds"),
        "answers": sorted({r["answer"] for r in valid}),
    }
    summary.append(row)
(DATA / "summary.json").write_text(json.dumps({"results": summary, "temperatureMeasurement": "not measured; no external instrument"}, ensure_ascii=False, indent=2) + "\n")

lines = ["# iPhone 모델 학습 전·후 반복 실험 — 2026-11-24", "", f"완료된 조건: {len(summary)}/6. 각 조건은 첫 요청 1회와 재사용 9회, 총 10회다.", "",
         "| 조건 | 계약 통과 | 첫 요청(초) | 재사용 중앙값(초) | 재사용 최소–최대(초) | 관측 앱 메모리 최대(MiB) | OS 발열 등급 |",
         "|---|---:|---:|---:|---:|---:|---|"]
if len(summary) < 6 and (DATA / "last-condition-install-error.json").exists():
    lines[4:4] = ["마지막 학습 전 3B는 iPhone 설치 공간 부족으로 아직 측정을 시작하지 못했다. 설치 실패는 모델 추론 실패나 계약 검증 0/10으로 집계하지 않는다. 현재 결과는 5개 조건 50회인 중간 결과다.", ""]
for r in summary:
    size = "0.5B" if "0p5" in r["model"] else "1.5B" if "1p5" in r["model"] else "3B"
    name = ("학습 후 " if "-v7-" in r["model"] else "학습 전 ") + size
    lines.append(f"| {name} | {r['contractPasses']}/{r['attempts']} | {number(r['coldSeconds'])} | {number(r['warmMedianSeconds'])} | {number(r['warmMinSeconds'])}–{number(r['warmMaxSeconds'])} | {number(r['observedFootprintMaxMiB'], 1)} | {', '.join(r['thermalStates'])} |")
lines += ["", "## 모델별 성공률·거절률", "",
          "거절률 = (`invalidStructuredOutput` + `unsupportedTrainedWorkflow` 요청 수) ÷ 모델별 전체 요청 수 × 100. 기타 오류·취소는 거절과 별도로 집계한다.", "",
          "| 조건 | 요청 수 | 계약 통과율 | 거절 수 | 거절률 | 기타 실패 수 | 주요 거절 사유 |",
          "|---|---:|---:|---:|---:|---:|---|"]
for r in summary:
    size = "0.5B" if "0p5" in r["model"] else "1.5B" if "1p5" in r["model"] else "3B"
    name = ("학습 후 " if "-v7-" in r["model"] else "학습 전 ") + size
    reasons = ", ".join(f"{item['error']} ({item['count']}회)" for item in r["errorBreakdown"] if item["error"] in {"invalidStructuredOutput", "unsupportedTrainedWorkflow"}) or "없음"
    lines.append(f"| {name} | {r['attempts']} | {number(r['contractPassRatePercent'], 0)}% | {r['rejectedAttempts']} | {number(r['rejectionRatePercent'], 0)}% | {r['otherFailedAttempts']} | {reasons} |")
lines += ["", "이 값은 **같은 질문 하나를 10번 반복한 당시 앱 파이프라인의 거절률**이다. 일반적인 Q&A 오답률이나 모델의 안전상 답변 거부율이 아니다. 전체 RAG를 연결하기 전 버전의 결과이며 현재 RAG 버전 성능으로 재사용하지 않는다.", ""]
if len(summary) == 6 and (DATA / "last-condition-install-error.json").exists():
    lines += ["마지막 학습 전 3B는 저장 공간 부족으로 한 차례 설치가 중단된 뒤 재개했다. 기존 50회는 다시 실행하지 않았다. 최종 원본 6개에서 각 10회, 총 60회의 기록을 확인했다.", ""]
lines += ["", "## 측정 방법", "", "- iPhone 14, 같은 로컬 llama.cpp b11785/Metal 런타임과 A/B 구조화 JSON 파이프라인을 사용했다. 모델은 한 번에 하나만 앱에 포함했다.",
          "- 학습 전은 전달 패키지의 Qwen2.5 Instruct 베이스이며 도메인 LoRA를 병합하지 않았다. 같은 변환 소스와 Q4_K_M 양자화를 적용했다.",
          "- 질문은 ‘지금 고도와 남은 거리를 알려줘’ 하나를 반복했다. 고도 812m·잔여 거리 1250m·심박수 112bpm·걸음 2100은 가상 입력이다.",
          "- 첫 요청 cold는 모델이 메모리에 없다는 뜻이다. OS 파일 캐시와 GPU 캐시를 비우지 않았다.",
          "- 호출 시간은 모델 로딩·A/B 입력 처리·생성·검증·문장 조립을 포함하며 음성 인식·UI 표시·대기열은 제외한다.",
          "- 0.5초 간격으로 앱 phys_footprint, OS 발열 등급, 배터리·충전 상태, 밝기, 저전력 모드를 저장했다. 각 요청 전후 관측과 토큰·오류·답변도 원본에 있다. 앱의 지도·GPS 미리보기 등 다른 작업이 함께 실행될 수 있다.",
          "- 첫 1.5B는 nominal에서 시작했고, 이후 조건은 nominal을 기다렸다. 냉각 중만 화면을 어둡게 하고 측정 직전 원래 밝기로 복원을 요청했다. 초기 관측값에 5%가 남은 경우가 있어 첫 요청의 밝기가 완전히 동일했다고 주장하지 않는다. 실제 관측값은 아래 표와 원본을 기준으로 한다.", "",
          "## 해석의 한계", "", "- **섭씨 기기 온도·배터리 온도·주변 온도는 미측정이다.** 외부 온도계가 없었다. OS 발열 등급을 섭씨로 환산하지 않았다.",
          "- 계약 통과는 JSON 스키마와 검색 ID 선택 검증이다. 전반적인 답변 정확도·의료 안전성·학습 성능 점수가 아니다. 고정 질문 하나의 반복이므로 질문 분포 전체로 일반화할 수 없다. 이것은 10번의 독립 cold-start 시험이 아니라 한 프로세스에서 첫 요청 1회와 연속 재사용 9회다.",
          "- 재사용 지연 통계는 성공한 요청만 집계하며 실패 수를 별도로 표시한다. 실패한 A만의 시간을 완성된 A+B 응답과 섞지 않는다. 미완료 조건은 실행한 작업량이 다르므로 발열·메모리의 직접적인 효율 우열도 단정하지 않는다.",
          "- 실행 순서는 무작위화하지 않았다. 충전·잔량·밝기 차이, 잔여 열과 OS 작업의 영향을 완전히 통제하지 않았다. 모델만의 인과 효과라고 단정하지 않는다.",
          "- 충전 중 배터리 잔량 변화를 전력 효율로 해석하지 않는다. 직접 전력(W)·에너지(J)·CPU 사용률·GPU 메모리는 측정하지 않았다.",
          "- 메모리는 관측된 앱 footprint 최대이며 순간 절대 최고치·모델 단독 RAM·GPU 전체 할당량이 아니다. 열 등급 상승과 지연 증가가 함께 나타나도 스로틀링의 직접 측정은 아니다.", "",
          "## 실제 측정 조건", "", "| 모델 ID | 시작/끝 발열 | 첫 요청 직전 밝기 | 재사용 직전 밝기 중앙값 | 배터리 시작→끝 | 충전 상태 | 냉각 대기(초) |", "|---|---|---:|---:|---|---|---:|"]
for r in summary:
    lines.append(f"| {r['model']} | {r['startThermal']} / {r['endThermal']} | {number((r['coldBeforeBrightness'] or 0)*100, 1)}% | {number((r['warmBeforeBrightnessMedian'] or 0)*100, 1)}% | {number(r['startBatteryPercent'], 1)}% → {number(r['endBatteryPercent'], 1)}% | {', '.join(r['chargingStates'])} | {number(r['cooldownSeconds'])} |")
lines += ["", "## 원본과 재현 자료", "", "- [집계 JSON](data/model-comparison-2026-11-24/summary.json)", "- [실험 설정](data/model-comparison-2026-11-24/experiment-protocol.json)", "- [학습 전 변환 출처·해시](data/model-comparison-2026-11-24/pretrained-control-provenance.json)"]
lines += [f"- [{r['model']} 원본](data/model-comparison-2026-11-24/{r['report']})" for r in summary]
lines += ["", "## 미완료·거절 사유", "",
          "현재 앱은 사실·센서 질문에 대한 제한된 Swift 어댑터이며, 전달 패키지의 Python 상태·의료·대화 런타임 전체를 이식한 상태가 아니다. 같은 A/B 프롬프트를 사용했지만 각 모델이 선택하는 의도·응답 종류가 달라 뒤 단계에 진입하지 못할 수 있다.", "",
          "- `invalidStructuredOutput`: A/B 스키마 검사 또는 B의 검색 ID·행동 선택 일치 검사를 통과하지 못했다. 이 오류 코드만으로 어느 단계인지 세분할 수 없다.",
          "- `unsupportedTrainedWorkflow`: A JSON을 파싱한 뒤 현재 Swift 어댑터가 지원하는 사실 질문 범위 밖으로 분류됐다. JSON 문법 오류나 일반적인 언어 이해 실패를 뜻하지 않는다. B까지 완료되지 않은 요청이다.",
          "- 이러한 거절을 포함한 앱 파이프라인 완료율을 일반적인 모델 정확도나 원본 Python 런타임의 성능 점수로 사용하지 않는다.", "",
          "| 모델 | 사유 | 횟수 | 실패/거절 종료까지 중앙값(초) |", "|---|---|---:|---:|"]
for r in summary:
    for item in r["errorBreakdown"]:
        lines.append(f"| {r['model']} | {item['error']} | {item['count']} | {number(item['elapsedMedianSeconds'])} |")
lines += ["", "## 그래프", "", "![회차별 지연과 입력 처리 시간](data/model-comparison-2026-11-24/latency-per-request.png)", "", "![OS 발열 등급과 앱 메모리 관측값](data/model-comparison-2026-11-24/thermal-and-memory.png)", "",
          "## 회차별 기록", "", "시간 단위는 초다. 토큰 수는 A+B 생성 토큰 합계이며, 지연에는 A/B 전체 호출이 포함된다.", "",
          "| 모델 | 회차 | 전체 | 로딩 | 입력 처리 | 생성 | 토큰 | 계약 통과 | 시작→끝 발열 | 오류 |", "|---|---|---:|---:|---:|---:|---:|---|---|---|"]
for result in summary:
    report = json.loads((DATA / result["report"]).read_text())
    for row in report["rows"]:
        if row["mode"] == "rule":
            continue
        lines.append(f"| {result['model']} | {row['mode']} | {number(row.get('seconds'))} | {number(row.get('loadSeconds'))} | {number(row.get('prefillSeconds'))} | {number(row.get('generationSeconds'))} | {row.get('generatedTokens', '—')} | {bool(row.get('validated'))} | {row.get('before', {}).get('thermal', '—')} → {row.get('after', {}).get('thermal', '—')} | {row.get('error', '')} |")
(ROOT / "docs/MODEL_COMPARISON_2026-11-24.md").write_text("\n".join(lines) + "\n")
print(json.dumps([{k:r[k] for k in ["model", "contractPasses", "attempts", "warmMedianSeconds", "thermalStates"]} for r in summary], ensure_ascii=False, indent=2))
