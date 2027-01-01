import io
import os
import sqlite3
import struct
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from config import Settings  # noqa: E402
from database import Store  # noqa: E402
from migrations import MIGRATIONS, migrate  # noqa: E402
from photos import PhotoLimit, PhotoStorage, UnknownReport, attach_photo, strip_jpeg  # noqa: E402
from utils import interpret_report  # noqa: E402

try:
    from PIL import Image
except ImportError:
    Image = None

NOW = datetime.now(timezone.utc)
# Smallest structurally valid stream: frame header, one scan, end marker.
TINY = bytes.fromhex("ffd8ffc00002ffda0002aaffd9")


def make(**kw):
    return interpret_report({"lat": 6.6, "lon": 3.35, "peak": 7.0, **kw})[0]


class Temp(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.dir.name, "t.db")

    def tearDown(self):
        self.dir.cleanup()


class MigrationTest(Temp):
    def test_upgrades_unversioned_database_and_keeps_data(self):
        db = sqlite3.connect(self.path)
        db.executescript(MIGRATIONS[0])
        db.execute("INSERT INTO clusters(lat,lon,first_seen,last_seen,status) "
                   "VALUES (1,1,'2026-01-01','2026-01-02','resolved')")
        db.execute("INSERT INTO reports(cluster_id,device_hash,lat,lon,confidence,severity,source,"
                   "hazard_type,created_at) VALUES (1,'d',1,1,.5,'low','sensor','pothole','2026-01-01')")
        db.commit()
        db.close()
        self.assertEqual(migrate(self.path), len(MIGRATIONS))
        self.assertEqual(migrate(self.path), len(MIGRATIONS))  # idempotent
        self.assertTrue(os.path.exists(self.path + ".bak-v0"))
        store = Store(self.path)
        self.assertEqual(store.reports()[0]["timestamp"], "2026-01-01")
        self.assertEqual(store.cluster(1)["resolved_at"], "2026-01-02")

    def test_failed_migration_rolls_back(self):
        with self.assertRaises(sqlite3.OperationalError):
            migrate(self.path, ["CREATE TABLE a(x)", "CREATE TABLE b(x); NONSENSE"])
        db = sqlite3.connect(self.path)
        self.assertEqual(db.execute("PRAGMA user_version").fetchone()[0], 1)
        self.assertIsNone(db.execute("SELECT 1 FROM sqlite_master WHERE name='b'").fetchone())
        db.close()

    def test_refuses_newer_database(self):
        migrate(self.path)
        with self.assertRaises(RuntimeError):
            migrate(self.path, MIGRATIONS[:1])


class ObservedTimeTest(Temp):
    def test_offline_drives_uploaded_together_are_not_merged(self):
        store = Store(self.path)
        for hours in (5, 2):
            store.add_report(make(observed_at=NOW - timedelta(hours=hours)), "a", NOW)
        self.assertEqual(store.clusters()[0]["count"], 2)

    def test_old_upload_does_not_revive_resolved_hazard(self):
        store = Store(self.path)
        cid = store.add_report(make(), "a", NOW)["cluster_id"]
        store.set_status(cid, "resolved", NOW)
        old = store.add_report(make(observed_at=NOW - timedelta(hours=1)), "b", NOW)
        self.assertTrue(old["stale"])
        self.assertEqual(store.clusters(), [])
        new = store.add_report(make(), "b", NOW + timedelta(minutes=1))
        self.assertTrue(new["stored"])

    def test_future_clock_is_clamped_and_notes_are_private(self):
        store = Store(self.path)
        item = make(source="manual", note="secret", observed_at=NOW + timedelta(days=9))
        cid = store.add_report(item, "a", NOW)["cluster_id"]
        self.assertLessEqual(store.cluster(cid)["last_seen"][:10], NOW.date().isoformat())
        self.assertNotIn("note", store.cluster(cid)["reports"][0])
        self.assertEqual(store.cluster(cid, admin=True)["reports"][0]["note"], "secret")


class PhotoTest(Temp):
    def setUp(self):
        super().setUp()
        self.store = Store(self.path)
        self.files = PhotoStorage(os.path.join(self.dir.name, "p"))
        r = self.store.add_report(make(source="manual"), "me", NOW)
        self.report, self.cluster = r["report_id"], r["cluster_id"]

    def test_ownership_replacement_approval_and_delete(self):
        with self.assertRaises(UnknownReport):
            attach_photo(self.store, self.files, self.report, "other", TINY)
        first = attach_photo(self.store, self.files, self.report, "me", TINY)
        second = attach_photo(self.store, self.files, self.report, "me", TINY)
        self.assertFalse(os.path.exists(self.files.path(first)))
        self.assertEqual(self.store.cluster(self.cluster)["photos"], [])
        self.store.approve_photo(second, True)
        self.assertEqual(self.store.cluster(self.cluster)["photos"], [second])
        self.assertEqual(self.store.delete_cluster(self.cluster), [second])

    def test_daily_limit(self):
        attach_photo(self.store, self.files, self.report, "me", TINY, daily_limit=1)
        with self.assertRaises(PhotoLimit):
            attach_photo(self.store, self.files, self.report, "me", TINY, daily_limit=1)

    def test_rejects_non_jpeg_and_truncated(self):
        for bad in (b"", b"\x89PNG....", TINY[:-2], b"\xff\xd8\xff\xd9", b"\xff\xd8\xff\xe1\xff\xff"):
            with self.assertRaises(ValueError):
                strip_jpeg(bad)
        with self.assertRaises(ValueError):
            self.files.path("../x")

    @unittest.skipIf(Image is None, "Pillow not installed")
    def test_strips_metadata_and_keeps_picture(self):
        for progressive in (False, True):
            image = Image.effect_noise((64, 48), 60).convert("RGB")
            exif = Image.Exif()
            exif[0x0112] = 6
            exif[0x010F] = "SECRETCAMERA"
            exif[0x8825] = {1: "N", 2: (6.0, 36.0, 0.0)}
            buf = io.BytesIO()
            image.save(buf, "JPEG", exif=exif, comment=b"SECRETNOTE", progressive=progressive)
            original = buf.getvalue()
            clean = strip_jpeg(original + b"TRAILINGVIDEO")
            for secret in (b"SECRET", b"TRAILING"):
                self.assertNotIn(secret, clean)
            out = Image.open(io.BytesIO(clean))
            self.assertEqual(dict(out.getexif()), {0x0112: 6})
            self.assertEqual(out.tobytes(), Image.open(io.BytesIO(original)).tobytes())


class ConfigTest(unittest.TestCase):
    def test_production_requires_strong_secrets(self):
        with self.assertRaises(RuntimeError):
            Settings({"DRISHTI_ENV": "production"}).validate()
        ok = Settings({"DRISHTI_ENV": "production", "DRISHTI_API_KEY": "a" * 16,
                       "DRISHTI_ADMIN_KEY": "b" * 24})
        ok.validate()
        self.assertIsNone(ok.cors_regex)
        Settings({}).validate()


if __name__ == "__main__":
    unittest.main()
