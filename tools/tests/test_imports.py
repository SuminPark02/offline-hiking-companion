import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zlib
import struct
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from import_trail import convert

class ImportTests(unittest.TestCase):
    def test_namespaced_gpx_and_disconnected_track_rejection(self):
        with tempfile.TemporaryDirectory() as temp:
            file=Path(temp)/'route.gpx'
            xml='<gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg><trkpt lat="35.55" lon="129"/><trkpt lat="35.56" lon="129"><ele>800</ele></trkpt></trkseg></trk></gpx>'
            file.write_text(xml)
            trail=convert(file,'ganwol','간월산','test fixture')
            self.assertEqual(trail['points'][-1]['elevation'],800)
            self.assertIsNone(trail['verifiedAt'])
            file.write_text(xml.replace('</trkseg>','</trkseg><trkseg/>'))
            with self.assertRaises(ValueError):convert(file,'ganwol','간월산','test')
    def test_entity_and_invalid_coordinates_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            file=Path(temp)/'route.gpx';file.write_text('<!DOCTYPE gpx><gpx/>')
            with self.assertRaises(ValueError):convert(file,'test','test','test')
            file.write_text('<gpx><rte><rtept lat="91" lon="129"/><rtept lat="35" lon="129"/></rte></gpx>')
            with self.assertRaises(ValueError):convert(file,'test','test','test')
    def test_tile_pack_generates_checked_manifest(self):
        def chunk(name,data):return struct.pack('>I',len(data))+name+data+struct.pack('>I',zlib.crc32(name+data)&0xffffffff)
        image=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',256,256,8,2,0,0,0))+chunk(b'IDAT',zlib.compress((b'\x00'+b'\x80\x80\x80'*256)*256))+chunk(b'IEND',b'')
        with tempfile.TemporaryDirectory() as temp:
            folder=Path(temp)/'tiles/10/878';folder.mkdir(parents=True);(folder/'403.png').write_bytes(image)
            script=Path(__file__).resolve().parents[1]/'import_tiles.py'
            result=subprocess.run([sys.executable,str(script),str(Path(temp)/'tiles'),'--id','ganwol-v1','--attribution','test source','--data',str(Path(temp)/'data')],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            manifest=json.loads(Path(temp,'data/maps/ganwol-v1/manifest.json').read_text())
            self.assertEqual(len(manifest['tiles']),1);self.assertEqual(len(manifest['tiles'][0]['sha256']),64)
            self.assertLess(manifest['south'],manifest['north'])

if __name__=='__main__':unittest.main()
