#!/usr/bin/env python3
"""Package the finished 6 x 10 study, including raw evidence but no model weights."""
import hashlib
import argparse
import json
from pathlib import Path
import shutil
import zipfile

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "docs/data/model-comparison-2026-11-24"
summary = json.loads((DATA / "summary.json").read_text())["results"]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--partial", action="store_true")
args = parser.parse_args()
total = sum(r["attempts"] for r in summary)
assert total == len(summary) * 10
assert all(r["attempts"] == 10 for r in summary)
if not args.partial:
    assert len(summary) == 6 and total == 60
    assert json.loads((DATA / "runner-status.json").read_text())["status"] == "all_batches_complete"
for source in (ROOT / "tools").glob("*model_experiments.py"):
    dest = DATA / "benchmark-source/current/tools" / source.name
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, dest)
for row in summary:
    manifest = json.loads((DATA / "model-manifests" / (row["model"] + ".json")).read_text())
    assert row["modelSHA256"] == manifest["sha256"]
    assert row["modelFileBytes"] == manifest["bytes"]
checksums = {str(p.relative_to(DATA)): hashlib.sha256(p.read_bytes()).hexdigest()
             for p in sorted(DATA.rglob("*")) if p.is_file() and p.name != "evidence-sha256.json"}
(DATA / "evidence-sha256.json").write_text(json.dumps(checksums, ensure_ascii=False, indent=2) + "\n")
output = ROOT / (f"Hiking-LLM-{total}Runs-Partial-2026-11-24.zip" if args.partial else "Hiking-LLM-6Models-10Runs-2026-11-24.zip")
with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
    archive.writestr("Hiking-LLM-Experiments/README.txt", f"실험 요약: docs/MODEL_COMPARISON_2026-11-24.md\n원본 JSON·그림·설정·해시·코드: docs/data/model-comparison-2026-11-24/\n현재 완료된 {len(summary)}개 조건을 각각 10회, 총 {total}회 측정한 자료입니다. 전체 계획은 6개 조건 60회입니다. 섭씨 온도는 외부 계측기가 없어 미측정입니다. 계약 검증 통과는 일반 정확도가 아닙니다.\n")
    report = ROOT / "docs/MODEL_COMPARISON_2026-11-24.md"
    archive.write(report, "Hiking-LLM-Experiments/" + str(report.relative_to(ROOT)))
    for file in sorted(DATA.rglob("*")):
        if file.is_file():
            archive.write(file, "Hiking-LLM-Experiments/" + str(file.relative_to(ROOT)))
with zipfile.ZipFile(output) as archive:
    assert archive.testzip() is None
print(output)
print(f"{output.stat().st_size / 1e6:.2f} MB; {len(summary)} conditions, {total} attempts; ZIP verified")
