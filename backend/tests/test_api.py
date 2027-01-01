"""HTTP-level tests. Skipped when FastAPI / httpx are not installed."""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    import httpx  # noqa: F401
    from fastapi.testclient import TestClient
except ImportError:
    TestClient = None


@unittest.skipIf(TestClient is None, "fastapi/httpx not installed")
class ApiTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        os.environ["DRISHTI_DB"] = os.path.join(self.dir.name, "import.db")
        os.environ["DRISHTI_PHOTO_DIR"] = os.path.join(self.dir.name, "import-photos")
        from config import Settings
        from main import create_app
        env = {"DRISHTI_DB": os.path.join(self.dir.name, "t.db"),
               "DRISHTI_PHOTO_DIR": os.path.join(self.dir.name, "p"),
               "DRISHTI_API_KEY": "key", "DRISHTI_ADMIN_KEY": "admin"}
        self.client = TestClient(create_app(Settings(env)))
        self.auth = {"X-API-Key": "key"}

    def tearDown(self):
        self.client.close()
        self.dir.cleanup()

    def test_legacy_contract(self):
        body = {"lat": 6.6, "lon": 3.35, "ax": 0, "ay": 0, "az": 20}
        r = self.client.post("/report", json=body, headers=self.auth)
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["stored"])
        cluster = self.client.get("/clusters").json()[0]
        for key in ("lat", "lon", "count", "severity", "avg_magnitude"):
            self.assertIn(key, cluster)
        self.assertEqual(len(self.client.get("/reports").json()), 1)

    def test_auth_and_validation(self):
        body = {"lat": 6.6, "lon": 3.35, "peak": 7}
        self.assertEqual(self.client.post("/report", json=body).status_code, 401)
        self.assertEqual(self.client.post("/report", json={**body, "lat": 91}, headers=self.auth).status_code, 422)
        nan = '{"lat": NaN, "lon": 1, "peak": 7}'
        headers = {**self.auth, "Content-Type": "application/json"}
        self.assertEqual(self.client.post("/report", content=nan, headers=headers).status_code, 422)
        self.assertEqual(self.client.post("/report", content="x" * 5000, headers=headers).status_code, 413)
        self.assertEqual(self.client.get("/clusters?min_lat=1").status_code, 422)

    def test_admin(self):
        body = {"lat": 6.6, "lon": 3.35, "peak": 7}
        cid = self.client.post("/report", json=body, headers=self.auth).json()["cluster_id"]
        url = f"/clusters/{cid}"
        self.assertEqual(self.client.patch(url, json={"status": "resolved"}).status_code, 403)
        ok = self.client.patch(url, json={"status": "resolved"}, headers={"X-Admin-Key": "admin"})
        self.assertEqual(ok.status_code, 200)
        self.assertEqual(self.client.get("/clusters").json(), [])

    def test_photo_needs_owner_and_approval(self):
        jpeg = bytes.fromhex("ffd8ffc00002ffda0002aaffd9")
        body = {"lat": 6.6, "lon": 3.35, "source": "manual", "device_id": "device-one"}
        rid = self.client.post("/report", json=body, headers=self.auth).json()["report_id"]
        head = {**self.auth, "Content-Type": "image/jpeg", "X-Device-Id": "device-two"}
        url = f"/reports/{rid}/photo"
        self.assertEqual(self.client.put(url, content=jpeg, headers=head).status_code, 404)
        head["X-Device-Id"] = "device-one"
        photo = self.client.put(url, content=jpeg, headers=head).json()["photo_id"]
        self.assertEqual(self.client.get(f"/photos/{photo}").status_code, 404)
        self.client.patch(f"/photos/{photo}", json={"approved": True}, headers={"X-Admin-Key": "admin"})
        self.assertEqual(self.client.get(f"/photos/{photo}").status_code, 200)


if __name__ == "__main__":
    unittest.main()
