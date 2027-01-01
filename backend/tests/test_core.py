import math
import os
import sys
import tempfile
import threading
import unittest
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from database import Store  # noqa: E402
from security import RateLimiter, key_matches  # noqa: E402
from utils import classify_severity, haversine_m, interpret_report  # noqa: E402

T0 = datetime(2026, 1, 1, tzinfo=timezone.utc)


def make(**kw):
    data = {"lat": 6.6, "lon": 3.35, "peak": 7.0, "confidence": 0.7}
    data.update(kw)
    return interpret_report(data)[0]


class UtilsTest(unittest.TestCase):
    def test_severity_boundaries(self):
        self.assertEqual([classify_severity(x) for x in (4.99, 5, 8.99, 9)],
                         ["low", "medium", "medium", "high"])

    def test_haversine(self):
        self.assertAlmostEqual(haversine_m(0, 0, 0, 1), 111195, delta=5)

    def test_legacy_below_threshold_not_stored(self):
        item, raw = interpret_report({"lat": 1, "lon": 1, "ax": 0, "ay": 0, "az": 9.8})
        self.assertIsNone(item)
        self.assertAlmostEqual(raw, 9.8)

    def test_legacy_above_threshold_removes_gravity(self):
        item, raw = interpret_report({"lat": 1, "lon": 1, "ax": 0, "ay": 0, "az": 20})
        self.assertAlmostEqual(item["peak"], 20 - 9.80665)
        self.assertEqual(item["severity"], "high")

    def test_rejections(self):
        for bad in ({"lat": 0, "lon": 0, "peak": 8}, {"lat": 1, "lon": 1},
                    {"lat": 1, "lon": 1, "peak": 8, "accuracy_m": 80}):
            with self.assertRaises(ValueError):
                interpret_report(bad)

    def test_client_cannot_label_sensor_severity(self):
        self.assertEqual(make(peak=4.2, severity="high")["severity"], "low")

    def test_manual_note_is_sanitised(self):
        item = make(source="manual", note=" a\x00b\n" + "x" * 400, severity="high")
        self.assertTrue(item["note"].startswith("ab"))
        self.assertEqual(len(item["note"]), 280)
        self.assertIsNone(item["peak"])


class StoreTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.dir.name, "t.db")
        self.store = Store(self.path)

    def tearDown(self):
        self.dir.cleanup()

    def test_persists_across_instances(self):
        self.store.add_report(make(), "a", T0)
        self.assertEqual(len(Store(self.path).clusters()), 1)

    def test_retry_with_same_client_id_is_duplicate(self):
        self.store.add_report(make(client_id="abcdefgh"), "a", T0)
        again = self.store.add_report(make(client_id="abcdefgh"), "a", T0 + timedelta(days=1))
        self.assertTrue(again["duplicate"])
        self.assertEqual(again["total"], 1)

    def test_same_device_same_spot_window(self):
        self.store.add_report(make(), "a", T0)
        self.assertTrue(self.store.add_report(make(), "a", T0 + timedelta(minutes=5))["duplicate"])
        self.assertTrue(self.store.add_report(make(), "a", T0 + timedelta(minutes=11))["stored"])

    def test_manual_detail_not_swallowed_by_sensor_report(self):
        self.store.add_report(make(), "a", T0)
        self.assertTrue(self.store.add_report(make(source="manual"), "a", T0)["stored"])

    def test_more_devices_raise_confidence(self):
        self.store.add_report(make(), "a", T0)
        one = self.store.clusters()[0]
        self.store.add_report(make(lat=6.60005), "b", T0)
        two = self.store.clusters()[0]
        self.assertEqual((two["count"], two["unique_devices"]), (2, 2))
        self.assertGreater(two["confidence"], one["confidence"])
        self.assertAlmostEqual(two["lat"], 6.600025)

    def test_far_reports_split(self):
        self.store.add_report(make(), "a", T0)
        self.store.add_report(make(lat=6.601), "a", T0)
        self.assertEqual(len(self.store.clusters()), 2)

    def test_antimeridian_cluster(self):
        self.store.add_report(make(lat=1, lon=179.99999), "a", T0)
        self.store.add_report(make(lat=1, lon=-179.99999), "b", T0)
        [c] = self.store.clusters()
        self.assertGreater(abs(c["lon"]), 179.9)

    def test_filters_status_detail_delete(self):
        cid = self.store.add_report(make(peak=12), "a", T0)["cluster_id"]
        self.assertEqual(len(self.store.clusters(bbox=[6, 3, 7, 4], severity="high")), 1)
        self.assertEqual(self.store.clusters(bbox=[0, 0, 1, 1]), [])
        self.assertEqual(self.store.clusters(min_confidence=0.99), [])
        self.assertNotIn("device_hash", self.store.cluster(cid)["reports"][0])
        self.assertTrue(self.store.set_status(cid, "resolved", T0))
        self.assertEqual(self.store.clusters(), [])
        self.assertEqual(self.store.stats()["resolved"], 1)
        self.assertNotEqual(self.store.add_report(make(), "a", T0 + timedelta(minutes=1))["cluster_id"], cid)
        self.assertEqual(self.store.delete_cluster(cid), [])
        self.assertIsNone(self.store.cluster(cid))

    def test_concurrent_writes_make_one_cluster(self):
        errors = []

        def work(i):
            try:
                self.store.add_report(make(), f"d{i}", T0)
            except Exception as e:  # surfaced below
                errors.append(e)

        threads = [threading.Thread(target=work, args=(i,)) for i in range(12)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertEqual(errors, [])
        [c] = self.store.clusters()
        self.assertEqual(c["count"], 12)


class SecurityTest(unittest.TestCase):
    def test_rate_limit_window(self):
        now = [0.0]
        r = RateLimiter(2, 60, lambda: now[0])
        self.assertEqual([r.allow("x"), r.allow("x"), r.allow("x"), r.allow("y")], [True, True, False, True])
        now[0] = 61
        self.assertTrue(r.allow("x"))

    def test_keys(self):
        self.assertTrue(key_matches("k", "k"))
        self.assertFalse(key_matches("", ""))
        self.assertFalse(key_matches("k", None))
        self.assertFalse(key_matches("k", "é"))


if __name__ == "__main__":
    unittest.main()
