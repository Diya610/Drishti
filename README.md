# Drishti

<p align="center">
  <img src="docs/images/drishti-banner.png" alt="Drishti - Smartphone-Based Road Hazard Detection" width="100%">
</p>

<h3 align="center">Smartphone-Based Road Hazard Detection System</h3>

<p align="center">
  A crowdsourced approach to identifying, locating and reporting road hazards using smartphone sensors and GPS.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-0175C2?logo=dart&logoColor=white" alt="Dart">
  <img src="https://img.shields.io/badge/Python-3776AB?logo=python&logoColor=white" alt="Python">
  <img src="https://img.shields.io/badge/FastAPI-009688?logo=fastapi&logoColor=white" alt="FastAPI">
  <img src="https://img.shields.io/badge/SQLite-003B57?logo=sqlite&logoColor=white" alt="SQLite">
  <img src="https://img.shields.io/badge/License-MIT-green.svg" alt="License">
</p>

---

## Overview

Drishti is a smartphone-based road hazard detection system designed to identify potential potholes and road irregularities through motion sensor data.

The application uses a smartphone's accelerometer to detect unusual vehicle movement and GPS to associate detected events with geographical locations. These reports are sent to a FastAPI backend, where they are validated, stored and grouped into nearby hazard clusters.

The goal is to support crowdsourced road condition monitoring and make road hazard information more accessible.

## Key Features

- **Sensor-Based Detection:** Uses smartphone accelerometer data to identify unusual road impacts.
- **GPS-Based Location Tracking:** Associates detected hazards with geographical coordinates.
- **Signal Processing:** Applies gravity compensation, smoothing and motion filtering to reduce false detections.
- **Confidence-Based Scoring:** Evaluates reports and combines confidence from distinct reporting devices.
- **Hazard Clustering:** Groups nearby reports to identify recurring road hazards.
- **Duplicate Detection:** Prevents repeated reports from the same device and location from unnecessarily inflating hazard data.
- **Offline Report Queue:** Stores reports locally and retries submission when connectivity returns.
- **Manual Reporting:** Supports user-submitted hazard reports.
- **Photo Reporting:** Supports photo uploads with metadata removal and administrator moderation.
- **Interactive Map:** Displays reported hazards and supports map filtering and navigation.

## System Architecture

Drishti follows a mobile-client and backend-service architecture.

<p align="center">
  <img src="docs/images/architecture.png" alt="Drishti System Architecture" width="100%">
</p>

### Main Components

| Component | Responsibility |
|---|---|
| Flutter Mobile App | User interface, sensor collection, GPS and hazard visualization |
| Detection Engine | Processes accelerometer signals and identifies potential impacts |
| Offline Queue | Stores pending reports and retries failed submissions |
| FastAPI Backend | Handles report validation, processing and API requests |
| SQLite Database | Stores reports, hazard clusters and application data |
| Photo Management | Handles photo storage, metadata removal and moderation |

## Detection Workflow

The detection pipeline processes sensor readings before creating a road hazard report.

<p align="center">
  <img src="docs/images/detection-workflow.png" alt="Drishti Detection Workflow" width="100%">
</p>

### Detection Process

1. Collect accelerometer readings from the smartphone.
2. Estimate and compensate for gravitational acceleration.
3. Apply signal smoothing and filtering.
4. Evaluate the processed signal against adaptive detection thresholds.
5. Reject candidates associated with conditions such as free fall, shaking or unsuitable motion.
6. Validate GPS availability, freshness and accuracy.
7. Generate a confidence-scored hazard report.
8. Submit the report to the backend or retain it in the offline queue.
9. Validate incoming reports and identify potential duplicates.
10. Group nearby reports into hazard clusters.

The detector uses a threshold based on estimated road noise, with additional checks to reduce false positives.

**Note:** Detection thresholds have not yet been calibrated against a representative real-world road dataset.

## Technology Stack

| Layer | Technologies |
|---|---|
| Mobile Application | Flutter, Dart |
| Sensor Integration | Accelerometer, GPS |
| Backend | Python, FastAPI |
| Database | SQLite |
| API Communication | REST API, HTTP |
| Testing | Flutter Test, Pytest |
| CI/CD | GitHub Actions |
| Version Control | Git, GitHub |

## Project Structure

```text
Drishti/
│
├── .github/
│   └── workflows/
│       └── ci.yml
│
├── app/
│   ├── lib/
│   │   ├── detection/
│   │   ├── api_service.dart
│   │   ├── app_controller.dart
│   │   ├── dashboard_view.dart
│   │   ├── home_screen.dart
│   │   ├── location_service.dart
│   │   ├── map_view.dart
│   │   ├── report_queue.dart
│   │   └── sensor_service.dart
│   ├── test/
│   └── pubspec.yaml
│
├── backend/
│   ├── tests/
│   ├── main.py
│   ├── routes.py
│   ├── models.py
│   ├── database.py
│   ├── migrations.py
│   └── requirements.txt
│
├── docs/
│   └── images/
│       ├── drishti-banner.png
│       ├── architecture.png
│       └── detection-workflow.png
│
├── AUDIT.md
└── README.md
```

## Getting Started

### Prerequisites

- Python 3.12 or compatible Python version
- Flutter SDK 3.41.9
- Dart SDK compatible with the Flutter installation
- Git

### 1. Clone the Repository

```bash
git clone https://github.com/Diya610/Drishti.git
cd Drishti
```

### 2. Set Up the Backend

Navigate to the backend directory:

```bash
cd backend
```

Create and activate a virtual environment.

**Windows:**

```bash
python -m venv .venv
.venv\Scripts\activate
```

**Linux/macOS:**

```bash
python -m venv .venv
source .venv/bin/activate
```

Install dependencies:

```bash
pip install -r requirements-dev.txt
```

Start the backend:

```bash
uvicorn main:app --reload
```

The API will be available at:

`http://127.0.0.1:8000`

Interactive API documentation is available at `/docs` when enabled.

### 3. Set Up the Flutter Application

Open another terminal and navigate to the app directory:

```bash
cd app
```

Install Flutter dependencies:

```bash
flutter pub get
```

Run static analysis and tests:

```bash
flutter analyze
flutter test
```

Run the application:

```bash
flutter run
```

For a physical Android device, configure the backend URL using the appropriate `API_BASE_URL` value:

```bash
flutter run --dart-define=API_BASE_URL=http://YOUR_LOCAL_IP:8000
```

The Android emulator uses `10.0.2.2:8000` by default to access the host machine.

Google Maps API keys must also be configured for the relevant platform if map functionality is required.

## API Endpoints

The FastAPI backend exposes REST endpoints for reporting and managing road hazards.

| Method | Endpoint | Description |
|---|---|---|
| GET | `/health` | Backend health check |
| POST | `/report` | Submit a hazard report |
| GET | `/reports` | Retrieve recent reports |
| GET | `/clusters` | Retrieve hazard clusters |
| GET | `/clusters/{id}` | Retrieve cluster details |
| PATCH | `/clusters/{id}` | Update a cluster |
| DELETE | `/clusters/{id}` | Delete a cluster |
| GET | `/stats` | Retrieve hazard statistics |
| PUT | `/reports/{id}/photo` | Upload a report photo |
| GET | `/photos/{id}` | Retrieve an approved photo |
| GET | `/admin/photos` | Review pending photos |

Administrative operations require the configured admin key.

## Testing and Continuous Integration

Drishti uses automated tests to validate its backend and mobile application.

**Backend**
- Pytest-based API and core logic tests.
- Database migration and photo handling tests.

**Flutter**
- Unit and widget tests.
- Detection and report queue tests.
- Static analysis using `flutter analyze`.

GitHub Actions automatically runs the backend and Flutter checks on pushes and pull requests. The workflow also attempts a debug Android APK build.

## Security and Privacy Considerations

- Uploaded photographs have metadata removed before storage.
- Photos remain hidden until approved by an administrator.
- Device identifiers are stored as hashes.
- Administrative endpoints require an admin key.
- Production deployment requires proper user authentication, app integrity verification and HTTPS.

The current API-key mechanism is not a replacement for user authentication because keys embedded in mobile applications can be extracted.

## Limitations and Future Improvements

The current implementation has several areas that require further development:

- Calibrate detection thresholds using real-world road sensor data.
- Introduce secure user authentication and device attestation.
- Add background detection support.
- Implement automated retention and deletion policies.
- Introduce face and vehicle number plate blurring for uploaded photographs.
- Improve production monitoring and deployment infrastructure.
- Validate sensor and GPS behaviour across different physical devices.

## License

This project is released under the MIT License.

---

<p align="center">
  <b>Drishti — Making road hazard reporting smarter, one journey at a time.</b>
</p>
