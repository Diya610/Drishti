"""Pure helpers (stdlib only): geo maths, severity, confidence, payload interpretation."""
import math
from datetime import datetime, timezone

GRAVITY = 9.80665
LEGACY_THRESHOLD = 12.0  # raw magnitude (gravity included) used by the original API
SEVERITIES = ("low", "medium", "high")
HAZARD_TYPES = ("pothole", "speed_bump", "broken_road", "waterlogging", "other")
# Heuristic cut-offs on gravity-free vertical peak (m/s^2). Not field calibrated.
MEDIUM_PEAK = 5.0
HIGH_PEAK = 9.0


def compute_magnitude(ax, ay, az) -> float:
    return math.sqrt(ax * ax + ay * ay + az * az)


def classify_severity(peak: float) -> str:
    """Severity from the linear (gravity removed) peak acceleration."""
    if peak < MEDIUM_PEAK:
        return "low"
    if peak < HIGH_PEAK:
        return "medium"
    return "high"


def haversine_m(lat1, lon1, lat2, lon2) -> float:
    r = 6371000.0
    p = math.pi / 180
    a = (math.sin((lat2 - lat1) * p / 2) ** 2
         + math.cos(lat1 * p) * math.cos(lat2 * p) * math.sin((lon2 - lon1) * p / 2) ** 2)
    return 2 * r * math.asin(min(1.0, math.sqrt(a)))


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def interpret_report(data: dict):
    """Normalise a validated payload. Returns (report, raw_magnitude).

    report is None when a legacy raw sample is below the storage threshold.
    Raises ValueError for payloads that are incomplete or unusable.
    """
    lat, lon = data["lat"], data["lon"]
    if lat == 0 and lon == 0:
        raise ValueError("location (0, 0) is not a valid fix")
    source = data.get("source") or "sensor"
    peak = data.get("peak")
    severity = data.get("severity")
    accuracy = data.get("accuracy_m")
    raw = None
    axes = [data.get(k) for k in ("ax", "ay", "az")]
    if all(v is not None for v in axes):
        raw = compute_magnitude(*axes)

    if source == "sensor":
        if accuracy is not None and accuracy > 50:
            raise ValueError("GPS accuracy too poor for automatic report (> 50 m)")
        if peak is None:
            if raw is None:
                raise ValueError("sensor report needs 'peak' or ax, ay and az")
            if raw <= LEGACY_THRESHOLD:
                return None, raw
            peak = raw - GRAVITY
        severity = classify_severity(peak)  # never trust a client label for sensor data
        confidence = data.get("confidence")
        confidence = 0.5 if confidence is None else confidence
        hazard_type = "pothole"
    else:
        severity = severity or "medium"
        confidence = 0.6
        peak = None
        hazard_type = data.get("hazard_type") or "pothole"

    note = (data.get("note") or "").strip()
    return {
        "lat": lat, "lon": lon, "peak": peak, "confidence": confidence,
        "severity": severity, "source": source, "hazard_type": hazard_type,
        "note": "".join(ch for ch in note if ch.isprintable())[:280],
        "speed_mps": data.get("speed_mps"), "accuracy_m": accuracy,
        "client_id": data.get("client_id"),
        "observed_at": data.get("observed_at"),
    }, raw


def aggregate(rows) -> dict:
    """Cluster statistics from its report rows (mappings)."""
    best_by_device = {}
    for r in rows:
        d = r["device_hash"]
        best_by_device[d] = max(best_by_device.get(d, 0.0), r["confidence"])
    # Noisy-OR over independent devices: one phone alone can never reach certainty.
    miss = 1.0
    for c in best_by_device.values():
        miss *= 1.0 - 0.8 * c
    weights = [max(r["confidence"], 0.05) for r in rows]
    rank = sum(SEVERITIES.index(r["severity"]) * w for r, w in zip(rows, weights)) / sum(weights)
    peaks = [r["peak"] for r in rows if r["peak"] is not None]
    manual = [r["hazard_type"] for r in rows if r["source"] == "manual"]
    return {
        "count": len(rows),
        "unique_devices": len(best_by_device),
        "confidence": round(1.0 - miss, 3),
        "severity": SEVERITIES[min(2, int(rank + 0.5))],
        "avg_magnitude": round(sum(peaks) / len(peaks), 2) if peaks else 0.0,
        "hazard_type": max(set(manual), key=manual.count) if manual else "pothole",
    }
