"""Import one continuous GPX track/route; never join disconnected segments."""
import argparse
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from backend.server import validate_trail

def convert(path, route_id, name, source, verified_at=None):
    data=Path(path).read_bytes()
    if len(data)>10_000_000 or b"<!DOCTYPE" in data.upper() or b"<!ENTITY" in data.upper():raise ValueError("unsafe/oversized GPX")
    root=ET.fromstring(data)
    def tag(e):return e.tag.rsplit("}",1)[-1]
    segments=[e for e in root.iter() if tag(e)=="trkseg"]
    routes=[e for e in root.iter() if tag(e)=="rte"]
    containers=segments or routes
    if len(containers)!=1:raise ValueError("select one continuous track segment or route")
    points=[]
    for p in containers[0]:
        if tag(p) not in ("trkpt","rtept"):continue
        point={"latitude":float(p.attrib["lat"]),"longitude":float(p.attrib["lon"])}
        for child in p:
            if tag(child)=="ele":point["elevation"]=float(child.text)
        points.append(point)
    value={"id":route_id,"name":name,"source":source,"verifiedAt":verified_at,"points":points}
    validate_trail(value);return value

def main():
    p=argparse.ArgumentParser();p.add_argument("gpx");p.add_argument("--id",required=True);p.add_argument("--name",required=True);p.add_argument("--source",required=True);p.add_argument("--verified-at");p.add_argument("--data",default=str(Path(__file__).resolve().parents[1]/"backend/data"));a=p.parse_args()
    value=convert(a.gpx,a.id,a.name,a.source,a.verified_at)
    output=Path(a.data)/"trails"/(a.id+".json");output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(value,ensure_ascii=False,allow_nan=False));print(output)
if __name__=="__main__":main()
