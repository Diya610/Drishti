import logging
import os

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.trustedhost import TrustedHostMiddleware
from fastapi.responses import JSONResponse

from config import Settings
from database import Store
from photos import PhotoStorage
from routes import router
from security import RateLimiter

logging.basicConfig(level=os.environ.get("LOG_LEVEL", "INFO"),
                    format="%(asctime)s %(levelname)s %(name)s %(message)s")
log = logging.getLogger("drishti")


def create_app(settings: Settings = None) -> FastAPI:
    settings = settings or Settings()
    settings.validate()
    docs = {"docs_url": None, "redoc_url": None, "openapi_url": None} if settings.production else {}
    app = FastAPI(title="Drishti", version="2.1.0", **docs)
    app.state.settings = settings
    app.state.store = Store(settings.db_path)
    app.state.photos = PhotoStorage(settings.photo_dir)
    app.state.read_limiter = RateLimiter(settings.reads_per_min)
    app.state.write_limiter = RateLimiter(settings.writes_per_min)

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if request.method in ("POST", "PUT", "PATCH"):
            length = request.headers.get("content-length")
            if length is None or not length.isdigit():
                return JSONResponse({"detail": "Content-Length required"}, 411)
            photo = request.method == "PUT" and request.url.path.endswith("/photo")
            if int(length) > (settings.max_photo_bytes if photo else settings.max_body_bytes):
                return JSONResponse({"detail": "Body too large"}, 413)
        try:
            response = await call_next(request)
        except Exception:
            log.exception("unhandled error on %s %s", request.method, request.url.path)
            return JSONResponse({"detail": "Internal server error"}, 500)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        return response

    @app.exception_handler(RequestValidationError)
    async def invalid(request: Request, exc: RequestValidationError):
        # Do not echo input back: NaN is not JSON serialisable and would turn a 422 into a 500.
        errors = [{"loc": list(e["loc"]), "msg": e["msg"]} for e in exc.errors()]
        return JSONResponse({"detail": errors}, 422)

    # Added last so it is outermost and error responses also carry CORS headers.
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_origin_regex=settings.cors_regex,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
        allow_headers=["Content-Type", "X-API-Key", "X-Admin-Key", "X-Device-Id"],
    )
    if settings.allowed_hosts:
        app.add_middleware(TrustedHostMiddleware, allowed_hosts=settings.allowed_hosts)
    app.include_router(router)
    if not settings.api_key:
        log.warning("DRISHTI_API_KEY is not set: anyone who can reach this server can submit reports")
    return app


app = create_app()
