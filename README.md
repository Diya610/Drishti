# Drishti

Crowdsourced road hazard detection: a Flutter app spots impacts with the accelerometer,
tags them with GPS, and a FastAPI service clusters and scores them.

## Backend

    cd backend
    python -m venv .venv && . .venv/bin/activate     # Windows: .venv\Scripts\activate
    pip install -r requirements-dev.txt
    python -m pytest tests
    uvicorn main:app --reload                         # add --host 0.0.0.0 for a real phone

| Variable | Default | Purpose |
|---|---|---|
| `DRISHTI_DB` | `drishti.db` | SQLite file |
| `DRISHTI_API_KEY` | unset (open) | Required `X-API-Key` for `POST /report` |
| `DRISHTI_ADMIN_KEY` | unset (disabled) | `X-Admin-Key` for resolving/deleting hazards |
| `DRISHTI_CORS_ORIGINS` | none | Comma-separated production web origins |
| `DRISHTI_CORS_REGEX` | localhost any port | Set empty to disable |
| `DRISHTI_ENV` | unset | `production`: requires strong keys, hides API docs, disables localhost CORS |
| `DRISHTI_ALLOWED_HOSTS` | any | Comma-separated host names to answer to |
| `DRISHTI_PHOTO_DIR` | `photos` | Where uploaded photos are stored (back up with the database) |
| `DRISHTI_AUTO_APPROVE_PHOTOS` | off | `1` publishes photos without review (development only) |
| `DRISHTI_PHOTOS_PER_DAY` | 20 | Per device |
| `DRISHTI_WRITES_PER_MIN` / `DRISHTI_READS_PER_MIN` | 60 / 240 | Per IP, per process |

## App

    cd app
    flutter pub get
    flutter analyze && flutter test
    flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000 --dart-define=API_KEY=...

`API_BASE_URL` defaults to `10.0.2.2:8000` (Android emulator) or `localhost:8000`.
Plain http works only in Android debug/profile builds and on local iOS networks; use https in production.

Google Maps keys (restrict them to your app in Google Cloud):

* Android: `MAPS_API_KEY` environment variable, or a line in `~/.gradle/gradle.properties`.
* iOS: create `app/ios/Flutter/Secrets.xcconfig` containing `MAPS_API_KEY=...`.
* Web: uncomment the script tag in `app/web/index.html`.

## API

| Method | Path | Notes |
|---|---|---|
| GET | `/health` | |
| POST | `/report` | Legacy `{lat,lon,ax,ay,az}` or processed `{lat,lon,peak,confidence,...}`; `source: manual` with `hazard_type`, `severity`, `note` |
| GET | `/reports?limit=` | Newest first, no device ids or notes |
| GET | `/clusters` | Filters: `min_lat,min_lon,max_lat,max_lon`, `severity`, `min_confidence`, `status`, `limit` |
| GET | `/clusters/{id}` | Includes recent reports and notes |
| PATCH / DELETE | `/clusters/{id}` | Admin only |
| GET | `/stats` | |
| PUT | `/reports/{id}/photo` | Raw `image/jpeg` up to 3 MB; `X-Device-Id` must match the report's device |
| GET | `/photos/{id}` | Approved only, unless admin |
| GET | `/admin/photos` | Admin: photos awaiting review |
| PATCH / DELETE | `/photos/{id}` | Admin: `{"approved": true}` or remove |

## Database migrations

Applied automatically at startup, or run `python migrations.py status|upgrade`. A database with data is
first copied to `<db>.bak-vN`. To change the schema, append to `MIGRATIONS`; never edit a released entry.
Migrations are forward only: to roll back, stop the server and restore the copy.

## Reviewing photos

Photos stay hidden until approved:

    curl -H "X-Admin-Key: $KEY" $HOST/admin/photos
    curl -H "X-Admin-Key: $KEY" $HOST/photos/ID -o check.jpg
    curl -X PATCH -H "X-Admin-Key: $KEY" -H "Content-Type: application/json" -d '{"approved":true}' $HOST/photos/ID

The server removes JPEG metadata (including GPS) but does not blur faces or number plates.

## Production authentication requirements

**The built-in keys are not user authentication.** The API key ships inside the app and can be extracted,
and device ids are invented by the client, so one attacker can pose as many drivers.
Before public release:

1. Sign users in with an identity provider (OIDC, Firebase Auth or similar). Verify short-lived tokens
   on the server (signature, issuer, audience, expiry) and derive the reporter from the token.
2. Verify app integrity (Play Integrity on Android, App Attest on iOS) on write requests.
3. Replace the shared admin key with per-person admin accounts, MFA and an audit log.
4. Rate limit per account at a gateway with shared storage; the built-in limiter is per process and IP.
5. Terminate TLS at a reverse proxy that also caps request size and time; keep secrets in a secret manager.
6. Publish a privacy notice and a retention and deletion policy for locations and photos.

Changed from 1.x: `/report` may return `duplicate: true`; `/reports.magnitude` and
`/clusters.avg_magnitude` are now gravity-free peaks; severity cut-offs are 5 and 9 m/s².

## How detection works

Low-pass gravity estimate, projection of the remainder onto gravity (any phone orientation),
light smoothing, and a threshold of `max(4, 3.5 × road noise)` capped at 9 m/s². Candidates are
rejected for low speed, free fall, shaking, mostly horizontal motion, phone tilt or a single spike.
Automatic reports need a GPS fix under 4 s old with accuracy of 30 m or better.

**Calibrate before relying on it.** Thresholds were chosen from synthetic signals, not road data.

Clusters merge reports within 20 m. A device repeating the same spot within 10 minutes is ignored.
Confidence is a noisy-OR over distinct devices.

## Security and privacy

* A key compiled into an app can be extracted; it deters casual abuse only. Device ids are
  self-asserted, so confidence can be gamed. Use real user auth or attestation for public deployment.
* Reports are precise location data. Device ids are stored hashed; coordinates are not logged by the
  app (uvicorn access logs record paths and query strings, including bounding boxes).
* Run behind an https reverse proxy. Behind a proxy all clients share one IP unless uvicorn runs with
  `--proxy-headers --forwarded-allow-ips`.

## Limits

Foreground detection only; no iOS keep-awake; no retention job. The app loads hazards for the visible
map area, newest 500. Photos are not offered on the web.
