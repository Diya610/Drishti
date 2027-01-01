"""Photo sanitising and file storage (stdlib only)."""
import os
import re
import secrets
import struct

PHOTO_ID = re.compile(r"^[0-9a-f]{32}$")


def _orientation(exif: bytes):
    try:
        tiff = exif[6:]
        e = {b"II": "<", b"MM": ">"}[tiff[:2]]
        ifd = struct.unpack(e + "I", tiff[4:8])[0]
        for k in range(struct.unpack(e + "H", tiff[ifd:ifd + 2])[0]):
            at = ifd + 2 + 12 * k
            if struct.unpack(e + "H", tiff[at:at + 2])[0] == 0x0112:
                value = struct.unpack(e + "H", tiff[at + 8:at + 10])[0]
                return value if 2 <= value <= 8 else None
    except (KeyError, struct.error):
        pass
    return None


def strip_jpeg(data: bytes) -> bytes:
    """Rebuild a JPEG without metadata (GPS, camera, comments, thumbnails, trailing data).

    Only the EXIF orientation is kept, so the picture still displays upright.
    Raises ValueError if the structure is not a complete JPEG.
    """
    if not data.startswith(b"\xff\xd8"):
        raise ValueError("not a JPEG image")
    parts, orientation, frame, scan, i = [], None, False, False, 2
    size = len(data)
    while True:
        while i + 1 < size and data[i] == 0xFF and data[i + 1] == 0xFF:
            i += 1
        if i + 1 >= size or data[i] != 0xFF:
            raise ValueError("corrupt or truncated JPEG")
        marker = data[i + 1]
        if marker == 0xD9:
            break
        if marker in (0x00, 0x01, 0xD8) or 0xD0 <= marker <= 0xD7:
            raise ValueError("unexpected JPEG marker")
        length = int.from_bytes(data[i + 2:i + 4], "big")
        end = i + 2 + length
        if length < 2 or end > size:
            raise ValueError("corrupt or truncated JPEG")
        segment, payload = data[i:end], data[i + 4:end]
        i = end
        if marker == 0xE0:
            if payload.startswith(b"JFIF\0") and len(payload) >= 12:  # drop its thumbnail
                parts.append(b"\xff\xe0\x00\x10" + payload[:12] + b"\x00\x00")
        elif marker == 0xE1 and payload.startswith(b"Exif\0\0"):
            orientation = orientation or _orientation(payload)
        elif 0xE1 <= marker <= 0xEF or marker == 0xFE:
            if (marker == 0xE2 and payload.startswith(b"ICC_PROFILE\0")) or \
                    (marker == 0xEE and payload.startswith(b"Adobe")):
                parts.append(segment)
        else:
            parts.append(segment)
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            frame = True
        if marker == 0xDA:  # copy entropy data up to the next real marker
            j = i
            while True:
                j = data.find(b"\xff", j)
                if j < 0 or j + 1 >= size:
                    raise ValueError("truncated JPEG")
                following = data[j + 1]
                if following == 0x00 or 0xD0 <= following <= 0xD7:
                    j += 2
                elif following == 0xFF:
                    j += 1
                else:
                    break
            parts.append(data[i:j])
            i, scan = j, True
    if not (frame and scan):
        raise ValueError("JPEG has no image data")
    if orientation:
        tiff = b"MM\x00\x2a" + struct.pack(">IHHHIHHI", 8, 1, 0x0112, 3, 1, orientation, 0, 0)
        body = b"Exif\0\0" + tiff
        at = 1 if parts and parts[0].startswith(b"\xff\xe0") else 0
        parts.insert(at, b"\xff\xe1" + struct.pack(">H", len(body) + 2) + body)
    return b"\xff\xd8" + b"".join(parts) + b"\xff\xd9"


class PhotoStorage:
    """Files named by random ids; client-supplied names are never used."""

    def __init__(self, directory: str):
        self.directory = directory
        os.makedirs(directory, exist_ok=True)

    def path(self, photo_id: str) -> str:
        if not PHOTO_ID.match(photo_id):
            raise ValueError("bad photo id")
        return os.path.join(self.directory, photo_id + ".jpg")

    def save(self, data: bytes) -> str:
        photo_id = secrets.token_hex(16)
        final = self.path(photo_id)
        with open(final + ".tmp", "wb") as f:
            f.write(data)
        os.replace(final + ".tmp", final)
        return photo_id

    def delete(self, photo_id: str) -> None:
        try:
            os.remove(self.path(photo_id))
        except FileNotFoundError:
            pass


class UnknownReport(Exception):
    pass


class PhotoLimit(Exception):
    pass


def attach_photo(store, storage, report_id: int, device_hash: str, data: bytes,
                 auto_approve=False, daily_limit=20) -> str:
    clean = strip_jpeg(data)
    if not store.owns_report(report_id, device_hash):
        raise UnknownReport()
    if store.photos_today(device_hash) >= daily_limit:
        raise PhotoLimit()
    photo_id = storage.save(clean)
    try:
        old = store.set_photo(report_id, device_hash, photo_id, auto_approve)
    except BaseException:
        storage.delete(photo_id)
        raise
    if old:
        storage.delete(old)
    return photo_id
