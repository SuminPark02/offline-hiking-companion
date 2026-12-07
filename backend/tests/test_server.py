import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from backend.server import HikingServer, validate_hike, validate_trail

class APITests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.server = HikingServer(("127.0.0.1", 0), self.temp.name, "test-token-abcdefghijklmnopqrstuvwxyz")
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True); self.thread.start()
    def tearDown(self):
        self.server.shutdown(); self.server.server_close(); self.thread.join(); self.temp.cleanup()
    def request(self, method, path, value=None, auth=True):
        connection = http.client.HTTPConnection(*self.server.server_address)
        headers = {"Content-Type": "application/json"}
        if auth: headers["Authorization"] = "Bearer test-token-abcdefghijklmnopqrstuvwxyz"
        connection.request(method,path,body=json.dumps(value) if value is not None else None,headers=headers)
        response = connection.getresponse(); body = response.read(); connection.close()
        return response.status, json.loads(body)
    def hike(self):
        return {"id":"test-hike", "startedAt":100,"endedAt":200,"samples":[{"timestamp":110,"coordinate":{"latitude":35.5,"longitude":129},"horizontalAccuracy":5}]}
    def test_auth_and_health(self):
        self.assertEqual(self.request("GET","/health",auth=False)[0],200)
        self.assertEqual(self.request("GET","/v1/trails",auth=False)[0],401)
    def test_persistence_idempotency_and_conflict(self):
        value=self.hike()
        self.assertEqual(self.request("PUT","/v1/hikes/test-hike",value)[0],200)
        self.assertEqual(self.request("PUT","/v1/hikes/test-hike",value)[0],200)
        self.assertEqual(self.request("GET","/v1/hikes/test-hike")[1],value)
        value["endedAt"]=201
        self.assertEqual(self.request("PUT","/v1/hikes/test-hike",value)[0],409)
    def test_bad_sensor_payload_and_traversal(self):
        value=self.hike();value["samples"][0]["coordinate"]["latitude"]=91
        self.assertEqual(self.request("PUT","/v1/hikes/test-hike",value)[0],400)
        self.assertEqual(self.request("GET","/v1/maps/../../secret")[0],400)
    def test_catalog_does_not_invent_ganwolsan(self):
        self.assertEqual(self.request("GET","/v1/trails")[1],[])
        value={"id":"ganwol","name":"간월산 테스트 경로","source":"test only","points":[{"latitude":35,"longitude":129},{"latitude":35.1,"longitude":129}]}
        Path(self.temp.name,"trails","ganwol.json").write_text(json.dumps(value))
        self.assertEqual(self.request("GET","/v1/trails")[1][0]["id"],"ganwol")
        self.assertEqual(self.request("GET","/v1/trails/ganwol")[1],value)
    def test_map_manifest_and_tile(self):
        folder=Path(self.temp.name,"maps","test","10","1");folder.mkdir(parents=True)
        (folder/"1.png").write_bytes(b"png")
        Path(self.temp.name,"maps","test","manifest.json").write_text(json.dumps({"id":"test","attribution":"licensed fixture"}))
        self.assertEqual(self.request("GET","/v1/maps")[1][0]["id"],"test")
        self.assertEqual(self.request("GET","/v1/maps/test/manifest")[0],200)
        self.assertEqual(self.request("GET","/v1/maps/test/tiles/19/1/1")[0],400)
    def test_unknown_hr_timestamp_rejected(self):
        value=self.hike();value["samples"][0]["heartRate"]=120
        with self.assertRaises(ValueError):validate_hike(value,"test-hike")

if __name__ == "__main__":unittest.main()
