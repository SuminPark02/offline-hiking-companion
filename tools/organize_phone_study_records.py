#!/usr/bin/env python3
"""Package the completed Korean ten-call evidence without changing app outputs."""
from collections import Counter
from datetime import datetime
import hashlib
import json
from pathlib import Path
import shutil
import zipfile
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "docs/data/phone-study-ko-ten-2026-12-02"
DEST = DATA / "organized-records"


def fmt(v):
    return "NA" if v is None else f"{v:.3f}"


def main():
    summary = json.loads((DATA / "summary.json").read_text())
    DEST.mkdir(parents=True, exist_ok=True)
    raw_dest = DEST / "raw"
    raw_dest.mkdir(exist_ok=True)
    completed, incomplete, evidence = [], [], []
    for model in summary["results"]:
        path = DATA / model["report"]
        content = path.read_bytes()
        raw = json.loads(content)
        (raw_dest / path.name).write_bytes(content)
        evidence.append({"file": "raw/" + path.name, "sha256": hashlib.sha256(content).hexdigest()})
        if not (raw["status"].startswith("completed") and len(raw["attempts"]) == 10):
            incomplete.append({"model": raw["model"], "lastRecordedStatus": raw["status"],
                "recordedCalls": len(raw["attempts"]), "report": "raw/" + path.name,
                "note": "Automatic sequence stopped by user; not treated as a completed benchmark or model inference failure."})
            continue
        assert sum(a["phase"] == "cold" for a in raw["attempts"]) == 1
        assert sum(a["phase"] == "speed" for a in raw["attempts"]) == 9
        classifications = Counter()
        answers = Counter()
        for call in raw["attempts"]:
            if call.get("answer") is not None:
                answers[call["answer"]] += 1
            for stage in call.get("rawStages", []):
                if stage["stage"] != "A":
                    continue
                try:
                    a = json.loads(stage["text"])
                except ValueError:
                    continue
                classifications[json.dumps({"stateIDs": [f["state_id"] for f in a.get("findings", [])],
                    "queryIDs": a.get("query_ids", [])}, ensure_ascii=False, sort_keys=True)] += 1
        item = dict(model)
        item["calls"] = raw["attempts"]
        item["answerVariants"] = [{"count": n, "text": text} for text, n in answers.items()]
        item["stageASelections"] = [{**json.loads(key), "count": n} for key, n in classifications.items()]
        active = [s["observation"] for s in raw["samples"] if s["phase"] in {"cold", "speed"}]
        item["thermalStatesDuringCalls"] = sorted({s["thermal"] for s in active})
        item["rawReport"] = "raw/" + path.name
        completed.append(item)
    for archived in summary["archivedRuns"]:
        path = DATA / archived["report"]
        content = path.read_bytes()
        (raw_dest / path.name).write_bytes(content)
        evidence.append({"file": "raw/" + path.name, "sha256": hashlib.sha256(content).hexdigest()})
    completed.sort(key=lambda m: {"0p5b": 0, "1p5b": 1, "3b": 2}[m["model"].split("_")[1].split("-")[0]])
    now = datetime.now(ZoneInfo("Asia/Seoul")).isoformat(timespec="seconds")
    result = {"preparedAtAsiaSeoul": now, "protocol": summary["protocol"],
        "question": "내 페이스 어때?", "requestsPerModel": "cold 1 + warm 9 = total 10",
        "input": completed[0]["scenarios"][0]["input"] if completed else None,
        "completedModels": completed, "incompleteOrNotMeasured": incomplete,
        "notStartedModels": [m for m in ["qwen25_1p5b-base-Q4_K_M", "qwen25_3b-base-Q4_K_M"]
            if not any(r["model"] == m for r in summary["results"])],
        "archivedInterruptedRuns": summary["archivedRuns"],
        "definitions": {"pipelineCompletion": "App schema/selection checks passed; not answer correctness",
            "ttft": "Actor entry to first A JSON token; includes model load; app text is returned after complete processing",
            "tokens": "A+B structured JSON tokens, not app-rendered prose tokens",
            "sd": "Sample standard deviation, ddof=1; warm statistics exclude cold",
            "memory": "250ms generation footprint samples (lower bound) and OS process-lifetime peak including load/UI; Instruments produced no valid memory rows",
            "battery": "Change over actual ten-call duration; durations differ by model; not a fixed ten-minute energy comparison"},
        "additionalTenMinuteTest": False,
        "recordingAndScreenshot": "Not yet created in this study; no recording claimed in this package",
        "evidence": evidence}
    historical_source = ROOT / "docs/data/benchmark-request-2026-12-02"
    historical_dest = DEST / "pretrained-2026-11-24"
    historical_dest.mkdir(exist_ok=True)
    historical = json.loads((historical_source / "pretrained-results.json").read_text())
    historical_evidence = []
    for name in ["pretrained-results.json", "pretrained-results.txt"]:
        shutil.copy2(historical_source / name, historical_dest / name)
    for model in historical["results"]:
        original = ROOT / model["sourceFile"]
        content = original.read_bytes()
        assert hashlib.sha256(content).hexdigest() == model["sourceSHA256"]
        assert json.loads(content) == model["archivedPhoneReport"]
        target = historical_dest / "raw" / original.name
        target.parent.mkdir(exist_ok=True)
        target.write_bytes(content)
        historical_evidence.append({"file": str(target.relative_to(DEST)),
            "sha256": hashlib.sha256(content).hexdigest()})
    (historical_dest / "README.txt").write_text(
        "학습 전 모델 기존 실험 — 2026-11-24\n"
        "Qwen2.5 Instruct 0.5B / 1.5B / 3B, 도메인 SFT 미적용, Q4_K_M.\n"
        "질문: 지금 고도와 남은 거리를 알려줘. 가상 고도 812m, 잔여 거리 1250m, 심박수 112bpm, 걸음 2100.\n"
        "모델당 cold 1회 + warm 9회, 총 30회 시도.\n"
        "세 모델 모두 앱 검증 통과 0/10. 0.5B: invalidStructuredOutput, 1.5B/3B: unsupportedTrainedWorkflow.\n"
        "추론은 실행됐지만 최종 답변 문장은 없으며, 모델 원시 A/B JSON 텍스트는 당시 저장하지 않았음.\n"
        "TTFT는 미측정. USB 충전 중 관측 배터리 잔량으로 소모량을 판단할 수 없음.\n"
        "이번 한국어 ‘내 페이스 어때?’ 10회 실험과 질문·앱 파이프라인 등 조건이 다르므로 동일 조건 비교나 통계 합산에 사용하지 않음.\n"
        "pretrained-results.json에는 원본 보고서도 포함. raw/에는 원본 3개를 그대로 복사.\n")
    result["historicalPretrainedResults"] = {
        "measurementDate": "2026-11-24", "models": len(historical["results"]), "attempts": 30,
        "folder": "pretrained-2026-11-24", "includedInCurrentStatistics": False,
        "reason": "Different question and app pipeline; historical evidence only",
        "evidence": historical_evidence}
    (DEST / "records.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    lines = ["한국어 페이스 질문 실험 기록", f"정리 시각: {now}", "질문: 내 페이스 어때?",
        "기기: iPhone 14 / 고정 가상 입력: 최근 30초, 이동 속도 3.20km/h, 보정 등가속도 4.00km/h, NORMAL, 오르막",
        "완료: SFT 0.5B·1.5B·3B 각 10회, 총 30회. 각 첫 cold 1회와 warm 9회를 분리.",
        "전부 비충전 상태. 속도·메모리·발열·배터리를 같은 실행에서 기록. 별도 10분 시험 없음.",
        "앱 처리 완료는 답변 정확도를 뜻하지 않음. 실제 답변과 모델의 상태/조회 선택을 함께 보존.",
        "모델 토큰은 A+B 구조화 JSON 기준. 표시 문장은 앱이 자료를 조립한 결과.",
        "TTFT는 첫 A JSON 토큰까지. 화면은 전체 처리 완료 후 표시하며 UI 표시 시간은 직접 측정하지 않음.",
        "메모리는 250ms 생성 중 footprint 샘플 최대(하한)와 OS 프로세스 lifetime peak(로딩/UI 포함). Instruments 유효 메모리 표 없음.",
        "배터리는 모델마다 다른 실제 실행 시간의 시작/끝 잔량. W/J 또는 동일 시간 전력 비교가 아님.",
        "아래 warm 수치는 평균 ± 표본 표준편차(ddof=1), 시간 단위 초."]
    for m in completed:
        warm = m["scenarios"][0]["warmSuccessfulStatistics"]
        cold = m["coldStart"][0]
        measurement = m["measurement"]
        lines += ["", m["model"], f"기록: {m['status']}, 총 {len(m['calls'])}회; 앱 처리 완료 {sum(not a.get('error') for a in m['calls'])}회",
            "cold: " + "; ".join(f"{key}={fmt(cold.get(key))}" for key in
                ["firstTokenSeconds", "totalSeconds", "loadSeconds", "generationSeconds", "generatedTokens", "tokensPerSecond"])]
        for key, values in warm.items():
            lines.append(f"warm {key}: {fmt(values['mean'])} ± {fmt(values['sampleSD'])} (n={values['n']})")
        mem = m["memory"]
        lines += [f"생성 중 관측 앱 메모리 최대: {mem['sampledGenerationPeakBytes'] / 1024**2:.2f} MiB",
            f"OS 프로세스 전체 메모리 최고치: {mem['processLifetimePeakBytes'] / 1024**2:.2f} MiB",
            f"측정 시간: {fmt(measurement['actualDurationSeconds'])}초; 배터리: {measurement['batteryStartPercent']:.0f}% → {measurement['batteryEndPercent']:.0f}%",
            "관측 발열 상태: " + ", ".join(m["thermalStatesDuringCalls"]),
            "분별 발열: " + ", ".join(f"{v['minute']}분 {v['observation']['thermal']}" for v in measurement["minutes"]),
            "실제 답변 (같은 문장 반복은 횟수로 묶음):"]
        for answer in m["answerVariants"]:
            lines += [f"[{answer['count']}회]", answer["text"]]
        lines.append("원시 A 단계 상태/조회 선택:")
        lines += [json.dumps(x, ensure_ascii=False) for x in m["stageASelections"]]
        lines.append("회차별 TTFT/전체시간/생성시간/토큰/tokens-per-second/오류:")
        for a in m["calls"]:
            lines.append(f"{a['repetition']:2d} {a['phase']}: " + " / ".join(fmt(a.get(k)) for k in
                ["firstTokenSeconds", "totalSeconds", "generationSeconds", "generatedTokens", "tokensPerSecond"]) + f" / {a.get('error', '')}")
    lines += ["", "기타 기록", "3B 중단본: 9회 저장(8회 반환 + 취소 1회). 완료된 새 10회 통계에 합치지 않음.",
        "학습 전 0.5B는 최종 회수 기록 기준 냉각 중 0회. 사용자 요청으로 자동 실험 중단.",
        "학습 전 1.5B·3B는 이번 한국어 10회 조건 미측정. 11월 24일 및 앞선 영어 질문 결과는 별도 자료이며 혼합하지 않음.",
        "11월 24일 학습 전 모델 결과 3종·30회는 pretrained-2026-11-24/에 별도 포함. 조건이 달라 위 통계와 합산하지 않음.",
        "앱 녹화·화면 캡처는 아직 생성하지 않음.",
        "records.json에 전체 30회 지표와 원시 A/B 출력, raw/에 원본 전체 관측 기록 보존."]
    (DEST / "records.txt").write_text("\n".join(lines) + "\n")
    for name in ["protocol.json", "runner-status.json"]:
        if (DATA / name).exists():
            shutil.copy2(DATA / name, DEST / name)
    archive = DATA / "organized-records.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
        for path in sorted(DEST.rglob("*")):
            if path.is_file():
                z.write(path, path.relative_to(DEST))
    print(json.dumps({"completedModels": len(completed), "calls": sum(len(m["calls"]) for m in completed),
        "json": str(DEST / "records.json"), "txt": str(DEST / "records.txt"), "zip": str(archive)}, ensure_ascii=False))


if __name__ == "__main__":
    main()
