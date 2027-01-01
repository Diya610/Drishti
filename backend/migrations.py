"""Forward-only SQLite migrations tracked with PRAGMA user_version.

    python migrations.py status|upgrade      (database from DRISHTI_DB)

Never edit a released migration; append a new one.
"""
import os
import sqlite3
import sys

MIGRATIONS = [
    # 1: baseline. IF NOT EXISTS adopts databases created before versioning.
    """
    CREATE TABLE IF NOT EXISTS clusters (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      lat REAL NOT NULL, lon REAL NOT NULL,
      count INTEGER NOT NULL DEFAULT 0, unique_devices INTEGER NOT NULL DEFAULT 0,
      severity TEXT NOT NULL DEFAULT 'low', confidence REAL NOT NULL DEFAULT 0,
      avg_magnitude REAL NOT NULL DEFAULT 0, hazard_type TEXT NOT NULL DEFAULT 'pothole',
      status TEXT NOT NULL DEFAULT 'active',
      first_seen TEXT NOT NULL, last_seen TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_clusters_pos ON clusters(lat, lon);
    CREATE TABLE IF NOT EXISTS reports (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      cluster_id INTEGER NOT NULL REFERENCES clusters(id) ON DELETE CASCADE,
      client_id TEXT, device_hash TEXT NOT NULL,
      lat REAL NOT NULL, lon REAL NOT NULL, peak REAL,
      confidence REAL NOT NULL, severity TEXT NOT NULL, source TEXT NOT NULL,
      hazard_type TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
      speed_mps REAL, accuracy_m REAL, created_at TEXT NOT NULL
    );
    CREATE UNIQUE INDEX IF NOT EXISTS idx_reports_client ON reports(device_hash, client_id) WHERE client_id IS NOT NULL;
    CREATE INDEX IF NOT EXISTS idx_reports_cluster ON reports(cluster_id)
    """,
    # 2: observation time, resolution time, photos.
    """
    ALTER TABLE reports ADD COLUMN observed_at TEXT;
    UPDATE reports SET observed_at = created_at;
    ALTER TABLE clusters ADD COLUMN resolved_at TEXT;
    UPDATE clusters SET resolved_at = last_seen WHERE status = 'resolved';
    CREATE TABLE photos (
      id TEXT PRIMARY KEY,
      report_id INTEGER NOT NULL UNIQUE REFERENCES reports(id) ON DELETE CASCADE,
      approved INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL
    );
    CREATE INDEX idx_clusters_status_pos ON clusters(status, lat, lon);
    CREATE INDEX idx_reports_device ON reports(device_hash)
    """,
]


def version(db) -> int:
    return db.execute("PRAGMA user_version").fetchone()[0]


def migrate(path: str, migrations=None) -> int:
    """Apply pending migrations, each atomically. Returns the resulting version."""
    migrations = MIGRATIONS if migrations is None else migrations
    db = sqlite3.connect(path, timeout=30, isolation_level=None)
    try:
        start = version(db)
        if start > len(migrations):
            raise RuntimeError(f"database version {start} is newer than this code ({len(migrations)})")
        has_data = db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='reports'").fetchone()
        if start < len(migrations) and has_data:  # keep a copy before changing real data
            backup = sqlite3.connect(f"{path}.bak-v{start}")
            try:
                db.backup(backup)
            finally:
                backup.close()
        for number, script in enumerate(migrations, 1):
            db.execute("BEGIN IMMEDIATE")
            try:
                if version(db) < number:  # another process may have applied it
                    for statement in script.split(";"):
                        if statement.strip():
                            db.execute(statement)
                    db.execute(f"PRAGMA user_version = {number}")
                db.execute("COMMIT")
            except BaseException:
                db.execute("ROLLBACK")
                raise
        db.execute("PRAGMA journal_mode=WAL")
        return version(db)
    finally:
        db.close()


if __name__ == "__main__":
    target = os.environ.get("DRISHTI_DB", "drishti.db")
    command = sys.argv[1] if len(sys.argv) > 1 else "status"
    if command == "upgrade":
        print("version", migrate(target))
    elif command == "status":
        current = 0
        if os.path.exists(target):
            connection = sqlite3.connect(target)
            current = version(connection)
            connection.close()
        print(f"version {current} of {len(MIGRATIONS)}")
    else:
        sys.exit("usage: python migrations.py status|upgrade")
