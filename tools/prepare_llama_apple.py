"""Rebuild the pinned Apple runtime with the missing iOS Simulator slice.

Normal Xcode builds use the checked-in Vendor framework and do not run this tool.
Developer rebuilds require Xcode, CMake and network access (or the cached archives).
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import urllib.request

TAG = "b11785"
RUNTIME_SHA = "9b1d4cf628f14f939647b01b693764e29ef8766d01e999a30ede412e111742ad"
SOURCE_SHA = "b1a3b8c883f319b75e32e24dc15b9c5e337c7d55b325188524e9f625e7d331ca"


def download(url, path, expected):
    if not path.exists():
        temporary = path.with_suffix(".part")
        with urllib.request.urlopen(url, timeout=90) as response, temporary.open("wb") as file:
            shutil.copyfileobj(response, file)
        temporary.rename(path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        raise ValueError(f"Archive digest mismatch: {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=Path("/tmp/hiking-llama-apple-rebuild"))
    args = parser.parse_args()
    if not shutil.which("cmake"):
        parser.error("CMake must be on PATH for a developer rebuild")
    cache = args.cache.resolve(); cache.mkdir(parents=True, exist_ok=True)
    vendor = Path(__file__).resolve().parents[1] / "native/Vendor"
    output = vendor / "llama.xcframework"
    if output.exists():
        parser.error("Vendor runtime already exists; move it aside before rebuilding")
    vendor.mkdir(parents=True, exist_ok=True)
    runtime_zip = cache / f"llama-{TAG}-xcframework.zip"
    source_tar = cache / f"source-{TAG}.tar.gz"
    download(f"https://github.com/ggml-org/llama.cpp/releases/download/{TAG}/llama-{TAG}-xcframework.zip", runtime_zip, RUNTIME_SHA)
    download(f"https://codeload.github.com/ggml-org/llama.cpp/tar.gz/refs/tags/{TAG}", source_tar, SOURCE_SHA)
    upstream = cache / "upstream"
    if not upstream.exists():
        # Preserve macOS framework symlinks.
        subprocess.run(["ditto", "-x", "-k", str(runtime_zip), str(upstream)], check=True)
    sources = cache / "source"
    if not sources.exists():
        sources.mkdir()
        # Digest-pinned official archive; use system tar for Xcode's Python 3.9 compatibility.
        subprocess.run(["tar", "-xzf", str(source_tar), "-C", str(sources)], check=True)
    source = sources / f"llama.cpp-{TAG}"
    subprocess.run(["bash", "build-xcframework.sh", "ios-sim"], cwd=source, check=True)
    original = next(upstream.rglob("llama.xcframework"))
    simulator = source / "build-apple/llama.xcframework/ios-arm64_x86_64-simulator/llama.framework"
    subprocess.run([
        "xcodebuild", "-create-xcframework",
        "-framework", str(original / "ios-arm64/llama.framework"),
        "-framework", str(original / "macos-arm64_x86_64/llama.framework"),
        "-framework", str(simulator), "-output", str(output)
    ], check=True)
    metadata = plistlib.loads((output / "Info.plist").read_bytes())
    if not any(x.get("SupportedPlatformVariant") == "simulator" and x["SupportedPlatform"] == "ios" for x in metadata["AvailableLibraries"]):
        raise ValueError("Missing iOS Simulator library in rebuilt framework")
    manifest = {
        "version": TAG, "upstreamArchiveSHA256": RUNTIME_SHA, "sourceArchiveSHA256": SOURCE_SHA,
        "simulator": "Built from matching upstream source using build-xcframework.sh ios-sim",
        "platforms": metadata["AvailableLibraries"],
        "note": "Xcode embeds only the selected platform slice; simulator binaries are not installed on a physical iPhone."
    }
    (vendor / "runtime-provenance.json").write_text(json.dumps(manifest, indent=2)+"\n")
    print(output)


if __name__ == "__main__":
    main()
