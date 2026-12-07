#!/usr/bin/env python3
"""Select exactly one merged v7 GGUF for the next app build (0.5/1.5/3)."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil


def checksum(stream):
    result = hashlib.sha256()
    for chunk in iter(lambda: stream.read(8 * 1024 * 1024), b""):
        result.update(chunk)
    return result.hexdigest()


ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("size", choices=["0.5", "1.5", "3"])
parser.add_argument("--base", action="store_true", help="Use the matching pretrained control without LoRA")
args = parser.parse_args()
slug = {"0.5": "0p5b", "1.5": "1p5b", "3": "3b"}[args.size]
bundle = ROOT / "ganwol_app_bundle_20261123"
name = f"qwen25_{slug}-{'base' if args.base else 'v7'}-Q4_K_M"
source = (ROOT / ".backups/baseline-v7-controls" if args.base else bundle / "mobile_models") / (name + ".gguf")
with source.open("rb") as stream:
    if stream.read(4) != b"GGUF":
        raise ValueError("Expected a GGUF file")
    stream.seek(0)
    digest = checksum(stream)
target = ROOT / "native/Sources/HikingLLM/Models"
backup = ROOT / ".backups/experiment-v7-models"
backup.mkdir(parents=True, exist_ok=True)
for old in target.glob("*.gguf"):
    if old.name != source.name:
        saved = backup / old.name
        if saved.exists():
            old.unlink()  # Original is also retained in the untouched handoff bundle.
        else:
            shutil.move(str(old), saved)
if not (target / source.name).exists():
    shutil.copy2(source, target / source.name)
with (target / source.name).open("rb") as stream:
    if checksum(stream) != digest:
        raise ValueError("Copied model checksum mismatch")
manifest = {
    "id": name, "label": f"{'학습 전' if args.base else '간월산 v7'} · Qwen {args.size}B", "sha256": digest,
    "bytes": source.stat().st_size,
    "training": "Pretrained Qwen2.5 Instruct, no domain LoRA; Q4_K_M" if args.base else f"v7 epoch {'2' if args.size == '3' else '1'} selected LoRA merged; Q4_K_M",
    "domainFineTuned": not args.base,
    "integration": "Native bounded A/B factual adapter; Python state/medical/session runtime not ported",
    "source": bundle.name,
}
resource = ROOT / "native/Sources/HikingLLM/Resources/model-manifest.json"
resource.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
shutil.copy2(bundle / "models" / ("qwen25_" + slug) / "base/LICENSE", target / "Qwen-LICENSE.txt")
assert len(list(target.glob("*.gguf"))) == 1
print(json.dumps(manifest, ensure_ascii=False, indent=2))
