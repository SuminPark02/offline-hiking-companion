"""Package licensed XYZ PNG tiles from disk. No network requests or tile scraping."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import struct
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from backend.server import ID

def main():
    p=argparse.ArgumentParser();p.add_argument("folder");p.add_argument("--id",required=True);p.add_argument("--attribution",required=True);p.add_argument("--data",default=str(Path(__file__).resolve().parents[1]/"backend/data"));a=p.parse_args()
    if not ID.fullmatch(a.id) or not a.attribution.strip():p.error("valid id and attribution required")
    source=Path(a.folder).resolve();target=Path(a.data)/"maps"/a.id
    if target.exists():p.error("map id already exists; use a new version id")
    tiles=[];bounds=[];total=0
    for file in sorted(source.glob("*/*/*.png")):
        z,x,y=int(file.parent.parent.name),int(file.parent.name),int(file.stem)
        if not 0<=z<=18 or not 0<=x<2**z or not 0<=y<2**z:p.error("invalid XYZ coordinate")
        data=file.read_bytes();total+=len(data)
        if len(data)>2_000_000 or len(data)<24 or data[:8]!=b"\x89PNG\r\n\x1a\n" or struct.unpack(">II",data[16:24]) not in [(256,256),(512,512)]:p.error("expected 256px or 512px PNG tiles")
        tiles.append({"z":z,"x":x,"y":y,"sha256":hashlib.sha256(data).hexdigest()})
        n=2**z
        lat=lambda row:math.degrees(math.atan(math.sinh(math.pi*(1-2*row/n))))
        bounds.append((lat(y+1),x/n*360-180,lat(y),(x+1)/n*360-180))
    if not tiles or len(tiles)>10000 or total>500_000_000:p.error("require 1..10000 tiles, total <=500MB")
    manifest={"id":a.id,"attribution":a.attribution,"minZoom":min(t["z"] for t in tiles),"maxZoom":max(t["z"] for t in tiles),"south":min(b[0] for b in bounds),"west":min(b[1] for b in bounds),"north":max(b[2] for b in bounds),"east":max(b[3] for b in bounds),"tiles":tiles}
    target.mkdir(parents=True)
    try:
        for tile in tiles:
            relative=Path(str(tile["z"]))/str(tile["x"])/(str(tile["y"])+".png")
            out=target/relative;out.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(source/relative,out)
        (target/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False))
    except Exception:
        shutil.rmtree(target);raise
    print(target)
if __name__=="__main__":main()
