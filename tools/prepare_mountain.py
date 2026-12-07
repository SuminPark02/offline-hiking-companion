"""Convert a user-supplied Forest Service Esri JSON mountain archive, preserving multipart paths.
Requires tools/requirements-gis.txt; only conversion uses pyproj, not the app.
"""
import argparse
import hashlib
import io
import json
import math
from pathlib import Path
import zipfile

MAX_MEMBER = 20_000_000

def archive_members(data):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        if sum(i.file_size for i in archive.infolist()) > 50_000_000:
            raise ValueError('Archive too large')
        for item in archive.infolist():
            if item.is_dir():continue
            if item.file_size > MAX_MEMBER:raise ValueError('Member too large')
            yield item.filename, archive.read(item)

def meters(a,b):
    p,q=math.radians(a['latitude']),math.radians(b['latitude'])
    h=math.sin((q-p)/2)**2+math.cos(p)*math.cos(q)*math.sin(math.radians(b['longitude']-a['longitude'])/2)**2
    return 6371000*2*math.asin(min(1,math.sqrt(h)))

def convert(archive_path):
    from pyproj import CRS, Transformer
    raw=Path(archive_path).read_bytes()
    inner=[data for name,data in archive_members(raw) if name.endswith('_geojson.zip')]
    if len(inner)!=1:raise ValueError('Expected exactly one _geojson.zip')
    documents=[json.loads(data) for name,data in archive_members(inner[0]) if name.endswith('.json')]
    line_documents=[doc for doc in documents if doc.get('geometryType')=='esriGeometryPolyline']
    if len(line_documents)!=1 or not line_documents[0].get('features'):raise ValueError('Expected one nonempty line dataset')
    features=line_documents[0]['features'];mountain=features[0]['attributes']['MNTN_NM'].strip();mountain_code=str(features[0]['attributes']['MNTN_CODE'])
    slug={'간월산':'ganwol','신불산':'sinbul'}.get(mountain)
    if slug is None:raise ValueError('Unsupported mountain: '+mountain)
    dataset_name='ganwolsan' if slug=='ganwol' else 'sinbulsan'
    dates=sorted(set(f['attributes'].get('DATA_STDR_','2016-12-31').strip() for f in features))
    dataset={'schemaVersion':1,'id':dataset_name+'-'+mountain_code+'-2016-v1','title':mountain,'source':'산림청 등산로 · 사용자 제공 파일','sourceDate':dates[-1],'segments':[],'groups':[],'pointsOfInterest':[]}
    counts={}
    for name,data in archive_members(inner[0]):
        if not name.endswith('.json'):continue
        doc=json.loads(data)
        reference=doc.get('spatialReference',{})
        if 'wkt' not in reference:raise ValueError('Missing source CRS')
        transform=Transformer.from_crs(CRS.from_wkt(reference['wkt']),CRS.from_epsg(4326),always_xy=True)
        def coordinate(x,y):
            lon,lat=transform.transform(x,y,errcheck=True)
            if not math.isfinite(lat) or not math.isfinite(lon) or not -90<=lat<=90 or not -180<=lon<=180:raise ValueError('Invalid coordinate')
            return {'latitude':round(lat,10),'longitude':round(lon,10)}
        for feature in doc['features']:
            attrs=feature['attributes'];geometry=feature['geometry']
            if doc['geometryType']=='esriGeometryPolyline':
                code=str(attrs['PMNTN_SN']);paths=geometry['paths'];counts[code]=len(paths)
                def numeric(key, scale=1):
                    value=attrs.get(key)
                    if value is None or (isinstance(value,str) and not value.strip()):return None
                    value=float(value)*scale
                    if not math.isfinite(value) or value<0:raise ValueError('Invalid attribute '+key)
                    return value
                dataset['groups'].append({'id':code,'name':attrs['PMNTN_NM'].strip(),'distanceMeters':numeric('PMNTN_LT',1000),'difficulty':attrs.get('PMNTN_DFFL','').strip(),'uphillMinutes':numeric('PMNTN_UPPL'),'downhillMinutes':numeric('PMNTN_GODN'),'sourceDate':attrs.get('DATA_STDR_',dataset['sourceDate']).strip(),'rawAttributes':attrs})
                for index,path in enumerate(paths):
                    points=[coordinate(point[0],point[1]) for point in path]
                    if len(points)<2 or not any(meters(a,b)>0.1 for a,b in zip(points,points[1:])):raise ValueError('Degenerate path')
                    dataset['segments'].append({'id':slug+'-'+code+'-part-'+str(index+1),'groupID':code,'name':attrs['PMNTN_NM'].strip(),'part':index+1,'partCount':len(paths),'difficulty':attrs.get('PMNTN_DFFL','').strip(),'points':points})
            elif doc['geometryType']=='esriGeometryPoint':
                safe='SAFE_SPOT2' in attrs
                detail=attrs['SAFE_SPOT2'] if safe else attrs.get('DETAIL_SPO',attrs.get('MANAGE_SP2','주요 지점'))
                code=str(attrs['SAFE_SPOT1'] if safe else attrs['PMNTN_SPOT'])
                sign=str(attrs.get('SAFE_SPOT3','')).strip()
                dataset['pointsOfInterest'].append({'id':('safe-' if safe else 'spot-')+code,'kind':'safety' if safe else 'junction' if '분기' in detail else 'waypoint','name':detail.strip()+(' '+sign if sign else ''),'coordinate':coordinate(geometry['x'],geometry['y'])})
    if not dataset['segments']:raise ValueError('No valid paths')
    provenance={'sourceArchive':Path(archive_path).name,'sha256':hashlib.sha256(raw).hexdigest(),'dataDate':dataset['sourceDate'],'format':'Esri JSON (not RFC 7946 GeoJSON)','sourceCRS':'Original embedded ITRF2000 TM WKT','destinationCRS':'EPSG:4326, longitude/latitude axis via always_xy','sourceFeaturePathCounts':counts,'sourceFeatureCount':len(features),'mountain':mountain,'sourceDates':dates,'segmentCount':len(dataset['segments']),'pointCount':len(dataset['pointsOfInterest']),'elevation':'omitted: source GPX elevations are zero placeholders','connectionPolicy':'each original geometry.paths member remains separate; no interpolation between members'}
    return dataset,provenance

def main():
    parser=argparse.ArgumentParser();parser.add_argument('archive');parser.add_argument('--output',required=True);parser.add_argument('--report',required=True);args=parser.parse_args()
    dataset,report=convert(args.archive)
    for target,value in [(args.output,dataset),(args.report,report)]:
        path=Path(target);path.parent.mkdir(parents=True,exist_ok=True);path.write_text(json.dumps(value,ensure_ascii=False,indent=2,allow_nan=False))
    print('Preserved %d paths, %d POIs.'%(len(dataset['segments']),len(dataset['pointsOfInterest'])))
if __name__=='__main__':main()
