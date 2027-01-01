"""API key checks, per-client rate limiting and identifier hashing."""
import hashlib
import hmac
import threading
import time
from collections import deque


class RateLimiter:
    """In-memory sliding window. Per process: use a shared store when running several workers."""

    def __init__(self, limit: int, window_s: float = 60.0, clock=time.monotonic):
        self.limit, self.window, self.clock = limit, window_s, clock
        self._hits = {}
        self._lock = threading.Lock()

    def allow(self, key: str) -> bool:
        now = self.clock()
        with self._lock:
            if len(self._hits) > 10_000:
                self._hits = {k: q for k, q in self._hits.items() if q and now - q[-1] < self.window}
            q = self._hits.setdefault(key, deque())
            while q and now - q[0] >= self.window:
                q.popleft()
            if len(q) >= self.limit:
                return False
            q.append(now)
            return True


def key_matches(expected: str, given) -> bool:
    return bool(expected) and given is not None and hmac.compare_digest(expected.encode(), given.encode())


def hash_id(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()[:32]
