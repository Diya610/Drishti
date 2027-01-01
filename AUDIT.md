# Audit and handoff

## Pass 1

## Found and fixed
**Build blockers**: `pubspec.yaml` lacked geolocator, sensors_plus, google_maps_flutter and http; the widget test referenced a nonexistent `MyApp`; no Maps API key wiring.

**Platform**: no location permissions (Android, iOS); no INTERNET permission in release; cleartext dev server blocked; no iOS motion/location descriptions; no macOS network entitlement.

**App**: gravity included in threshold (12 vs 9.81 at rest, so ordinary handling triggered); `setState` after dispose; 50 Hz full-screen rebuilds; unhandled POST errors and no timeouts (cooldown could stick); crash on whole-number JSON coordinates; position read after the impact; no lifecycle handling; permission failures silent; hard-coded emulator URL and city; deprecated sensor API; unused duplicate sensor service.

**Backend**: in-memory storage; no range/NaN validation; no auth or rate limit; CORS `*`; duplicates inflated clusters; "low" severity unreachable; first-match clustering with race conditions; unbounded growth of per-cluster lists; no logging, tests or requirements file.

**Repository**: the ZIP held a Flutter Chrome profile under `app/.dart_tool` (removed; it had no saved cookies or logins, one history entry) and `__pycache__`.

## Added
SQLite, deduplication, confidence, admin resolve/delete, stats, filters, offline queue, manual reporting, dashboard, hazard details, filters, keep-screen-on (Android), CI workflow, docs, tests.

## Pass 2: bugs found and fixed
* Map never centred: GPS fixes notified nothing. It now follows, stops on drag, and has a recentre button.
* Offline reports were timestamped at upload, so separate drives merged and old reports revived resolved hazards. Now uses `observed_at`.
* Resolving a hazard changed its "last seen" date.
* Queue: a storage read failure could overwrite saved reports; corrupt data was wiped; write failures were hidden; a captive-portal 200 counted as delivered; one server-500 report blocked all others; rejected manual reports said "Report sent".
* A hazard load already in flight swallowed newer requests (relevant to viewport loading).
* Unknown GPS heading (0) was treated as north. "Fix" did not restart a failed location stream.
* Privacy: public endpoints exposed exact report times and free-text notes. Now dates only; notes admin only. Android backup disabled.

## Added in pass 2
Photo upload (camera/gallery, offline retry, metadata stripping, moderation), schema migrations with backup, viewport loading, production config checks, allowed hosts.

**API behaviour changes**: `/reports.timestamp` is a date; public cluster detail has no notes; `/report` also returns `report_id` and `stale`. Photos are invisible until an admin approves them.

## Verification
* Backend: 33 tests, 29 passed, 4 HTTP tests **skipped** (FastAPI unavailable). Migrations, storage, duplicate logic, JPEG stripping (checked with Pillow) and config are tested. `main.py`, `routes.py`, `models.py` are syntax-checked only and have never run.
* Flutter: **not compiled, analyzed or tested** (no SDK). This includes the camera follow, photo, viewport and queue changes and their new tests.
* Detector: unchanged this pass; earlier check used a temporary Python port on synthetic signals.
* Android, iOS, web, Maps rendering, camera and CI: unverified.

## CI follow-up
First `flutter analyze` run on GitHub reported info-level items only in the part seen (material.dart deprecation, one null-aware lint).
The lint is fixed and infos no longer fail CI; neither change has been re-run. `flutter test` and the APK build have not been seen to run.
Later: migrate to `material_ui` (`dart fix --apply --code=migrate_design_widgets`), which needs Flutter 3.44+.

## Next steps
1. `cd backend && pip install -r requirements-dev.txt && python -m pytest tests -rs` (nothing should be skipped except Pillow tests if Pillow is absent).
2. `cd app && flutter pub get && flutter analyze && flutter test`.
3. On a real phone: follow/pan/recentre, camera and gallery, offline report with photo then reconnect.
4. Calibrate `DetectorConfig` from real drives. Check iOS deployment target against plugin minimums.

## Still open
Real user authentication and app attestation (see README). Release builds sign with debug keys; application id is `com.example.app`; default icons. No background detection or retention job. No face/plate blurring. No total photo disk quota. If Android kills the app while the camera is open, the unfinished report form is lost.
