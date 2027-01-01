from typing import Literal, Optional

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field

ID_PATTERN = r"^[A-Za-z0-9_-]{8,64}$"
Severity = Literal["low", "medium", "high"]
Axis = Optional[float]


class AccelReport(BaseModel):
    """Accepts the original {lat, lon, ax, ay, az} body and the richer processed form."""

    model_config = ConfigDict(allow_inf_nan=False)

    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    ax: Axis = Field(default=None, ge=-200, le=200)
    ay: Axis = Field(default=None, ge=-200, le=200)
    az: Axis = Field(default=None, ge=-200, le=200)
    peak: Optional[float] = Field(default=None, gt=0, le=80)
    confidence: Optional[float] = Field(default=None, ge=0, le=1)
    speed_mps: Optional[float] = Field(default=None, ge=0, le=100)
    accuracy_m: Optional[float] = Field(default=None, ge=0, le=10000)
    source: Literal["sensor", "manual"] = "sensor"
    hazard_type: Optional[Literal["pothole", "speed_bump", "broken_road", "waterlogging", "other"]] = None
    severity: Optional[Severity] = None
    note: Optional[str] = Field(default=None, max_length=280)
    observed_at: Optional[AwareDatetime] = None
    client_id: Optional[str] = Field(default=None, pattern=ID_PATTERN)
    device_id: Optional[str] = Field(default=None, pattern=ID_PATTERN)


class StatusUpdate(BaseModel):
    status: Literal["active", "resolved"]


class PhotoUpdate(BaseModel):
    approved: bool
