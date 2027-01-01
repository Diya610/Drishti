import logging
import re
from typing import Literal, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse

from models import ID_PATTERN, AccelReport, PhotoUpdate, Severity, StatusUpdate
from photos import PHOTO_ID, PhotoLimit, UnknownReport, attach_photo
from security import hash_id, key_matches
from utils import interpret_report

log = logging.getLogger("drishti")
router = APIRouter()


def _client_ip(request: Request) -> str:
    return request.client.host if request.client else "unknown"


def limit_reads(request: Request):
    if not request.app.state.read_limiter.allow(_client_ip(request)):
        raise HTTPException(429, "Too many requests", headers={"Retry-After": "60"})


def limit_writes(request: Request, x_api_key: Optional[str] = Header(default=None)):
    if not request.app.state.write_limiter.allow(_client_ip(request)):
        raise HTTPException(429, "Too many requests", headers={"Retry-After": "60"})
    expected = request.app.state.settings.api_key
    if expected and not key_matches(expected, x_api_key):
        raise HTTPException(401, "Missing or invalid API key")


def require_admin(request: Request, x_admin_key: Optional[str] = Header(default=None)):
    limit_reads(request)
    if not key_matches(request.app.state.settings.admin_key, x_admin_key):
        raise HTTPException(403, "Admin access denied")


@router.get("/health")
def health():
    return {"status": "ok"}


@router.post("/report", dependencies=[Depends(limit_writes)])
def report(data: AccelReport, request: Request):
    payload = data.model_dump()
    try:
        item, raw = interpret_report(payload)
    except ValueError as e:
        raise HTTPException(422, str(e))
    if item is None:
        return {"stored": False, "magnitude": raw}
    # Without a device id (legacy clients) the IP stands in for the device.
    device = hash_id(payload.get("device_id") or "ip:" + _client_ip(request))
    result = request.app.state.store.add_report(item, device)
    result["magnitude"] = raw if raw is not None else item["peak"]
    # Coordinates are not logged: they are personal location data.
    log.info("report source=%s stored=%s cluster=%s", item["source"], result["stored"], result["cluster_id"])
    return result


@router.get("/reports", dependencies=[Depends(limit_reads)])
def get_reports(request: Request, limit: int = Query(500, ge=1, le=1000)):
    return request.app.state.store.reports(limit)


@router.get("/clusters", dependencies=[Depends(limit_reads)])
def get_clusters(
    request: Request,
    min_lat: Optional[float] = Query(None, ge=-90, le=90),
    min_lon: Optional[float] = Query(None, ge=-180, le=180),
    max_lat: Optional[float] = Query(None, ge=-90, le=90),
    max_lon: Optional[float] = Query(None, ge=-180, le=180),
    severity: Optional[Severity] = None,
    min_confidence: float = Query(0, ge=0, le=1),
    status: Literal["active", "resolved"] = "active",
    limit: int = Query(500, ge=1, le=1000),
):
    box = [min_lat, min_lon, max_lat, max_lon]
    if any(v is not None for v in box) and any(v is None for v in box):
        raise HTTPException(422, "Provide all of min_lat, min_lon, max_lat, max_lon or none")
    return request.app.state.store.clusters(
        box if min_lat is not None else None, severity, min_confidence, status, limit)


@router.get("/clusters/{cluster_id}", dependencies=[Depends(limit_reads)])
def get_cluster(cluster_id: int, request: Request, x_admin_key: Optional[str] = Header(default=None)):
    admin = key_matches(request.app.state.settings.admin_key, x_admin_key)
    found = request.app.state.store.cluster(cluster_id, admin)
    if found is None:
        raise HTTPException(404, "Not found")
    return found


@router.patch("/clusters/{cluster_id}", dependencies=[Depends(require_admin)])
def update_cluster(cluster_id: int, body: StatusUpdate, request: Request):
    if not request.app.state.store.set_status(cluster_id, body.status):
        raise HTTPException(404, "Not found")
    log.info("cluster=%s status=%s", cluster_id, body.status)
    return {"id": cluster_id, "status": body.status}


@router.delete("/clusters/{cluster_id}", dependencies=[Depends(require_admin)])
def delete_cluster(cluster_id: int, request: Request):
    photos = request.app.state.store.delete_cluster(cluster_id)
    if photos is None:
        raise HTTPException(404, "Not found")
    for photo_id in photos:
        request.app.state.photos.delete(photo_id)
    log.info("cluster=%s deleted", cluster_id)
    return {"deleted": cluster_id}


@router.get("/stats", dependencies=[Depends(limit_reads)])
def stats(request: Request):
    return request.app.state.store.stats()


@router.put("/reports/{report_id}/photo", dependencies=[Depends(limit_writes)])
async def upload_photo(
    report_id: int,
    request: Request,
    x_device_id: str = Header(),
    content_type: str = Header(default=""),
):
    """Raw JPEG body. Only the device that filed the report may attach a photo."""
    if content_type != "image/jpeg":
        raise HTTPException(415, "Only image/jpeg is accepted")
    if not re.fullmatch(ID_PATTERN, x_device_id):
        raise HTTPException(422, "Bad device id")
    state = request.app.state
    data = await request.body()
    try:
        photo_id = await run_in_threadpool(
            attach_photo, state.store, state.photos, report_id, hash_id(x_device_id), data,
            state.settings.photos_auto_approve, state.settings.photos_per_day)
    except UnknownReport:
        raise HTTPException(404, "No such report for this device")
    except PhotoLimit:
        raise HTTPException(429, "Daily photo limit reached", headers={"Retry-After": "3600"})
    except ValueError as e:
        raise HTTPException(422, str(e))
    return {"photo_id": photo_id, "approved": state.settings.photos_auto_approve}


@router.get("/photos/{photo_id}", dependencies=[Depends(limit_reads)])
def get_photo(photo_id: str, request: Request, x_admin_key: Optional[str] = Header(default=None)):
    approved = request.app.state.store.photo_approved(photo_id) if PHOTO_ID.match(photo_id) else None
    admin = key_matches(request.app.state.settings.admin_key, x_admin_key)
    if approved is None or not (approved or admin):
        raise HTTPException(404, "Not found")
    return FileResponse(request.app.state.photos.path(photo_id), media_type="image/jpeg",
                        headers={"Cache-Control": "private, max-age=300"})


@router.get("/admin/photos", dependencies=[Depends(require_admin)])
def pending_photos(request: Request):
    return request.app.state.store.pending_photos()


@router.patch("/photos/{photo_id}", dependencies=[Depends(require_admin)])
def moderate_photo(photo_id: str, body: PhotoUpdate, request: Request):
    if not request.app.state.store.approve_photo(photo_id, body.approved):
        raise HTTPException(404, "Not found")
    return {"id": photo_id, "approved": body.approved}


@router.delete("/photos/{photo_id}", dependencies=[Depends(require_admin)])
def remove_photo(photo_id: str, request: Request):
    if not request.app.state.store.delete_photo(photo_id):
        raise HTTPException(404, "Not found")
    request.app.state.photos.delete(photo_id)
    return {"deleted": photo_id}
