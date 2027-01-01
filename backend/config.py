"""Runtime settings, all from environment variables."""
import os


class Settings:
    def __init__(self, env=None):
        env = os.environ if env is None else env
        self.production = env.get("DRISHTI_ENV", "") == "production"
        self.db_path = env.get("DRISHTI_DB", "drishti.db")
        self.photo_dir = env.get("DRISHTI_PHOTO_DIR", "photos")
        self.photos_auto_approve = env.get("DRISHTI_AUTO_APPROVE_PHOTOS") == "1"
        self.max_photo_bytes = 3 * 1024 * 1024
        self.photos_per_day = int(env.get("DRISHTI_PHOTOS_PER_DAY", "20"))
        # Host names the server answers to, e.g. "api.example.org". Empty allows any.
        self.allowed_hosts = [h.strip() for h in env.get("DRISHTI_ALLOWED_HOSTS", "").split(",") if h.strip()]
        # Optional. When set, POST /report requires a matching X-API-Key header.
        self.api_key = env.get("DRISHTI_API_KEY", "")
        # Admin endpoints stay disabled until this is set.
        self.admin_key = env.get("DRISHTI_ADMIN_KEY", "")
        self.cors_origins = [o.strip() for o in env.get("DRISHTI_CORS_ORIGINS", "").split(",") if o.strip()]
        # Any localhost port, for `flutter run -d chrome`. Set to "" to disable.
        local = "" if self.production else r"http://(localhost|127\.0\.0\.1)(:\d+)?"
        self.cors_regex = env.get("DRISHTI_CORS_REGEX", local) or None
        self.writes_per_min = int(env.get("DRISHTI_WRITES_PER_MIN", "60"))
        self.reads_per_min = int(env.get("DRISHTI_READS_PER_MIN", "240"))
        self.max_body_bytes = 4096

    def validate(self):
        """Refuse to start a production server with weak or missing secrets."""
        if not self.production:
            return
        if len(self.api_key) < 16 or len(self.admin_key) < 24 or self.api_key == self.admin_key:
            raise RuntimeError("production needs DRISHTI_API_KEY (16+ chars) and a different "
                               "DRISHTI_ADMIN_KEY (24+ chars)")
