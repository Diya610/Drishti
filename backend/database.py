"""SQLite persistence, duplicate detection and spatial clustering."""
import math
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

from migrations import migrate
from utils import aggregate, haversine_m

CLUSTER_RADIUS_M = 20.0
DUPLICATE_WINDOW = timedelta(minutes=10)

MAX_QUEUE_AGE = timedelta(days=30)
CLOCK_SKEW = timedelta(minutes=5)


def _iso(value: datetime) -> str:
    # Fixed width UTC, so string comparison matches time order.
    return value.astimezone(timezone.utc).isoformat(timespec="microseconds")


class Store:
    def __init__(self, path: str):
        self.path = path
        migrate(path)

    @contextmanager
    def _connect(self):
        db = sqlite3.connect(self.path, timeout=10, isolation_level=None)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA foreign_keys=ON")
        try:
            yield db
        finally:
            db.close()

    @contextmanager
    def _write(self):
        with self._connect() as db:
            db.execute("BEGIN IMMEDIATE")  # serialise find-then-insert
            try:
                yield db
                db.execute("COMMIT")
            except BaseException:
                db.execute("ROLLBACK")
                raise

    @staticmethod
    def _nearest(db, lat, lon, condition="status='active'", extra=()):
        dlat = CLUSTER_RADIUS_M / 111_000
        dlon = dlat / max(math.cos(math.radians(lat)), 0.01)
        sql = f"SELECT * FROM clusters WHERE {condition} AND lat BETWEEN ? AND ?"
        args = [*extra, lat - dlat, lat + dlat]
        if -180 <= lon - dlon and lon + dlon <= 180:  # skip lon filter at the antimeridian
            sql += " AND lon BETWEEN ? AND ?"
            args += [lon - dlon, lon + dlon]
        near = [(haversine_m(lat, lon, c["lat"], c["lon"]), c) for c in db.execute(sql, args)]
        near = [x for x in near if x[0] <= CLUSTER_RADIUS_M]
        return min(near, key=lambda x: x[0])[1] if near else None

    def add_report(self, report: dict, device_hash: str, now: datetime = None) -> dict:
        now = now or datetime.now(timezone.utc)
        # When the phone saw it, which may be long before an offline upload.
        observed = report.get("observed_at") or now
        if observed > now + CLOCK_SKEW:
            observed = now
        observed = max(observed, now - MAX_QUEUE_AGE)

        def result(db, stored, cluster_id, severity, report_id, duplicate=False, stale=False):
            return {"stored": stored, "duplicate": duplicate, "stale": stale, "cluster_id": cluster_id,
                    "severity": severity, "report_id": report_id, "total": self._total(db)}

        with self._write() as db:
            cid = report.get("client_id")
            if cid:  # retried upload
                dup = db.execute("SELECT id, cluster_id, severity FROM reports WHERE device_hash=? AND client_id=?",
                                 (device_hash, cid)).fetchone()
                if dup:
                    return result(db, False, dup["cluster_id"], dup["severity"], dup["id"], duplicate=True)
            cluster = self._nearest(db, report["lat"], report["lon"])
            if cluster is None:
                # Seen before the repair: do not bring a resolved hazard back.
                fixed = self._nearest(db, report["lat"], report["lon"],
                                      "status='resolved' AND resolved_at>=?", (_iso(observed),))
                if fixed is not None:
                    return result(db, False, fixed["id"], fixed["severity"], None, stale=True)
                cluster_id = db.execute(
                    "INSERT INTO clusters(lat, lon, first_seen, last_seen) VALUES (?,?,?,?)",
                    (report["lat"], report["lon"], _iso(observed), _iso(observed))).lastrowid
            else:  # same device hitting the same spot again
                cluster_id = cluster["id"]
                dup = db.execute(
                    "SELECT id, severity FROM reports WHERE cluster_id=? AND device_hash=? AND source=? "
                    "AND observed_at BETWEEN ? AND ?",
                    (cluster_id, device_hash, report["source"],
                     _iso(observed - DUPLICATE_WINDOW), _iso(observed + DUPLICATE_WINDOW))).fetchone()
                if dup:
                    return result(db, False, cluster_id, dup["severity"], dup["id"], duplicate=True)
            cols = ("client_id", "lat", "lon", "peak", "confidence", "severity", "source",
                    "hazard_type", "note", "speed_mps", "accuracy_m")
            report_id = db.execute(
                f"INSERT INTO reports(cluster_id, device_hash, created_at, observed_at, {','.join(cols)}) "
                f"VALUES ({','.join('?' * (len(cols) + 4))})",
                [cluster_id, device_hash, _iso(now), _iso(observed)] + [report.get(c) for c in cols]).lastrowid
            self._refresh(db, cluster_id)
            return result(db, True, cluster_id, report["severity"], report_id)

    @staticmethod
    def _total(db):
        return db.execute("SELECT COUNT(*) FROM reports").fetchone()[0]

    @staticmethod
    def _refresh(db, cluster_id):
        rows = db.execute("SELECT * FROM reports WHERE cluster_id=?", (cluster_id,)).fetchall()
        s = aggregate(rows)
        ref = rows[0]["lon"]  # average longitude offsets so ±180 does not average to 0
        off = sum((r["lon"] - ref + 540) % 360 - 180 for r in rows) / len(rows)
        s["lat"] = sum(r["lat"] for r in rows) / len(rows)
        s["lon"] = (ref + off + 540) % 360 - 180
        s["first_seen"] = min(r["observed_at"] for r in rows)
        s["last_seen"] = max(r["observed_at"] for r in rows)
        db.execute(f"UPDATE clusters SET {','.join(k + '=?' for k in s)} WHERE id=?",
                   [*s.values(), cluster_id])

    def reports(self, limit=500):
        """Newest first. Dates only: exact times would let a driver's route be rebuilt."""
        with self._connect() as db:
            rows = db.execute(
                "SELECT lat, lon, COALESCE(peak, 0) AS magnitude, severity, "
                "substr(observed_at, 1, 10) AS timestamp FROM reports ORDER BY id DESC LIMIT ?", (limit,))
            return [dict(r) for r in rows]

    def clusters(self, bbox=None, severity=None, min_confidence=0.0, status="active", limit=500):
        sql, args = "SELECT * FROM clusters WHERE confidence>=? AND status=?", [min_confidence, status]
        if severity:
            sql += " AND severity=?"
            args.append(severity)
        if bbox:
            min_lat, min_lon, max_lat, max_lon = bbox
            sql += " AND lat BETWEEN ? AND ?"
            args += [min_lat, max_lat]
            # min_lon > max_lon means the box crosses the antimeridian
            sql += " AND (lon>=? AND lon<=?)" if min_lon <= max_lon else " AND (lon>=? OR lon<=?)"
            args += [min_lon, max_lon]
        sql += " ORDER BY last_seen DESC LIMIT ?"
        args.append(limit)
        with self._connect() as db:
            return [dict(r) for r in db.execute(sql, args)]

    def cluster(self, cluster_id: int, admin=False):
        """Notes and unapproved photos are moderation data, shown to admins only."""
        with self._connect() as db:
            c = db.execute("SELECT * FROM clusters WHERE id=?", (cluster_id,)).fetchone()
            if c is None:
                return None
            rows = db.execute(
                "SELECT source, severity, hazard_type, note, confidence, peak, "
                "substr(observed_at, 1, 10) AS created_at FROM reports "
                "WHERE cluster_id=? ORDER BY id DESC LIMIT 20", (cluster_id,))
            reports = [dict(r) for r in rows]
            if not admin:
                for r in reports:
                    del r["note"]
            photos = db.execute(
                "SELECT p.id FROM photos p JOIN reports r ON r.id=p.report_id "
                "WHERE r.cluster_id=? AND (p.approved=1 OR ?) ORDER BY p.created_at DESC LIMIT 10",
                (cluster_id, admin))
            return {**dict(c), "reports": reports, "photos": [p["id"] for p in photos]}

    def set_status(self, cluster_id: int, status: str, now: datetime = None) -> bool:
        resolved = _iso(now or datetime.now(timezone.utc)) if status == "resolved" else None
        with self._write() as db:
            return db.execute("UPDATE clusters SET status=?, resolved_at=? WHERE id=?",
                              (status, resolved, cluster_id)).rowcount > 0

    def delete_cluster(self, cluster_id: int):
        """Returns the photo ids whose files must be removed, or None if not found."""
        with self._write() as db:
            photos = [r["id"] for r in db.execute(
                "SELECT p.id FROM photos p JOIN reports r ON r.id=p.report_id WHERE r.cluster_id=?",
                (cluster_id,))]
            found = db.execute("DELETE FROM clusters WHERE id=?", (cluster_id,)).rowcount > 0
            return photos if found else None

    def owns_report(self, report_id: int, device_hash: str) -> bool:
        with self._connect() as db:
            return db.execute("SELECT 1 FROM reports WHERE id=? AND device_hash=?",
                              (report_id, device_hash)).fetchone() is not None

    def photos_today(self, device_hash: str) -> int:
        since = _iso(datetime.now(timezone.utc) - timedelta(days=1))
        with self._connect() as db:
            return db.execute(
                "SELECT COUNT(*) FROM photos p JOIN reports r ON r.id=p.report_id "
                "WHERE r.device_hash=? AND p.created_at>=?", (device_hash, since)).fetchone()[0]

    def set_photo(self, report_id, device_hash, photo_id, approved):
        """One photo per report. Returns the replaced photo id, if any."""
        with self._write() as db:
            old = db.execute("SELECT id FROM photos WHERE report_id=?", (report_id,)).fetchone()
            db.execute("DELETE FROM photos WHERE report_id=?", (report_id,))
            db.execute("INSERT INTO photos(id, report_id, approved, created_at) VALUES (?,?,?,?)",
                       (photo_id, report_id, int(approved), _iso(datetime.now(timezone.utc))))
            return old["id"] if old else None

    def photo_approved(self, photo_id: str):
        """True/False, or None if there is no such photo."""
        with self._connect() as db:
            row = db.execute("SELECT approved FROM photos WHERE id=?", (photo_id,)).fetchone()
            return None if row is None else bool(row["approved"])

    def approve_photo(self, photo_id: str, approved: bool) -> bool:
        with self._write() as db:
            return db.execute("UPDATE photos SET approved=? WHERE id=?",
                              (int(approved), photo_id)).rowcount > 0

    def delete_photo(self, photo_id: str) -> bool:
        with self._write() as db:
            return db.execute("DELETE FROM photos WHERE id=?", (photo_id,)).rowcount > 0

    def pending_photos(self, limit=100):
        with self._connect() as db:
            return [dict(r) for r in db.execute(
                "SELECT p.id, r.cluster_id, p.created_at FROM photos p JOIN reports r ON r.id=p.report_id "
                "WHERE p.approved=0 ORDER BY p.created_at LIMIT ?", (limit,))]

    def stats(self) -> dict:
        with self._connect() as db:
            out = {"reports": self._total(db), "active": 0, "resolved": 0,
                   "by_severity": {"low": 0, "medium": 0, "high": 0}}
            for r in db.execute("SELECT status, severity, COUNT(*) n FROM clusters GROUP BY status, severity"):
                out[r["status"]] += r["n"]
                if r["status"] == "active":
                    out["by_severity"][r["severity"]] += r["n"]
            return out
