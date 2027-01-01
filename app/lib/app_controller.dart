import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api_service.dart';
import 'detection/pothole_detector.dart';
import 'location_service.dart';
import 'models.dart';
import 'report_queue.dart';
import 'sensor_service.dart';

/// App state: owns the sensor, location and refresh subscriptions.
class AppController extends ChangeNotifier {
  AppController({
    required this.api,
    required this.queue,
    required this.location,
    required this.sensors,
    PotholeDetector? detector,
  }) : detector = detector ?? PotholeDetector();

  final ApiService api;
  final ReportQueue queue;
  final LocationService location;
  final SensorService sensors;
  final PotholeDetector detector;

  /// Separate from [notifyListeners] so 50 Hz data does not rebuild the map.
  final ValueNotifier<double> magnitude = ValueNotifier(0);
  final StreamController<String> _messages = StreamController.broadcast();
  Stream<String> get messages => _messages.stream;

  List<Hazard> hazards = const [];
  LocationStatus locationStatus = LocationStatus.ready;
  /// Latest GPS fix. Separate from [notifyListeners]: it changes every second.
  final ValueNotifier<Fix?> position = ValueNotifier(null);
  Fix? get fix => position.value;

  /// True when the server had more hazards in view than one page holds.
  bool truncated = false;
  Bounds? _area;
  Bounds? _loadedArea;
  int _loadSequence = 0;
  bool detectionOn = true;
  bool loading = true;
  String? serverError;
  String? sensorError;

  StreamSubscription<AccelSample>? _sensorSub;
  StreamSubscription<Fix>? _fixSub;
  Timer? _timer;
  bool _active = false;
  bool _disposed = false;
  int _session = 0;
  Future<void>? _refreshing;

  int get pending => queue.length;

  Future<void> start({bool requestPermission = true}) async {
    if (_active || _disposed) return;
    _active = true;
    final session = ++_session;
    _listenSensor();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => refresh());
    unawaited(refresh());
    final status = await location.ensurePermission(request: requestPermission);
    // The app may have been paused or disposed while the dialog was open.
    if (_disposed || session != _session) return;
    locationStatus = status;
    if (status == LocationStatus.ready) {
      _fixSub = location.fixes().listen(
        (f) => position.value = f,
        onError: (Object e) {
          debugPrint('location stream: $e');
          position.value = null;
          locationStatus = LocationStatus.error;
          _changed();
        },
      );
    }
    _changed();
  }

  /// Stops all sensing while in the background.
  void pause() {
    _active = false;
    _session++;
    _sensorSub?.cancel();
    _fixSub?.cancel();
    _timer?.cancel();
    _sensorSub = null;
    _fixSub = null;
    position.value = null;
    detector.reset();
  }

  Future<void> resume() => start(requestPermission: false);

  Future<void> retryLocation() async {
    if (locationStatus == LocationStatus.denied || locationStatus == LocationStatus.error) {
      pause();
      await start();
    } else {
      await location.openSettings(locationStatus);
    }
  }

  void setDetection(bool on) {
    detectionOn = on;
    detector.reset();
    if (_active) {
      _sensorSub?.cancel();
      _sensorSub = null;
      _listenSensor();
    }
    if (!on) magnitude.value = 0;
    _changed();
  }

  void _listenSensor() {
    if (!detectionOn) return;
    sensorError = null;
    _sensorSub = sensors.samples().listen(
      _onSample,
      onError: (Object e) {
        debugPrint('accelerometer: $e');
        sensorError = 'Accelerometer unavailable on this device';
        _changed();
      },
      cancelOnError: true,
    );
  }

  Fix? get _freshFix {
    final f = fix;
    if (f == null || DateTime.now().difference(f.time).inSeconds > 4) return null;
    return f;
  }

  void _onSample(AccelSample s) {
    magnitude.value = sqrt(s.x * s.x + s.y * s.y + s.z * s.z);
    final here = _freshFix;
    final hit = detector.add(s.t, s.x, s.y, s.z, speed: here?.speed);
    if (hit == null) return;
    // Without a current, accurate position the report would pin the wrong place.
    if (here == null || (here.accuracy ?? 999) > 30) {
      _say('Bump detected, but GPS is not accurate enough to report it');
      return;
    }
    final spot = here.at(DateTime.now()
        .subtract(Duration(milliseconds: (hit.age * 1000).round())));
    _say('Bump detected and queued');
    unawaited(_submit({
      'lat': spot.lat,
      'lon': spot.lon,
      'peak': double.parse(hit.peak.clamp(0.1, 80).toStringAsFixed(2)),
      'confidence': double.parse(hit.confidence.toStringAsFixed(2)),
      if (here.speed != null) 'speed_mps': here.speed!.clamp(0, 100),
      'accuracy_m': here.accuracy,
      'source': 'sensor',
    }));
  }

  Future<void> reportManual({
    required double lat,
    required double lon,
    required String type,
    required String severity,
    String note = '',
    Uint8List? photo,
  }) async {
    final queued = await queue.add({
      'lat': lat,
      'lon': lon,
      'source': 'manual',
      'hazard_type': type,
      'severity': severity,
      if (note.trim().isNotEmpty) 'note': note.trim(),
    }, photo: photo);
    await refresh();
    final id = queued.id;
    if (queue.rejected.contains(id)) {
      _say('The server rejected this report');
    } else if (queue.photoLost.contains(id)) {
      _say('Report saved, but the photo could not be attached');
    } else if (!queue.isPending(id)) {
      _say(photo == null ? 'Report sent' : 'Report sent. The photo shows once approved');
    } else if (queued.durable) {
      _say('Saved. It will be sent when the server is reachable');
    } else {
      _say('Could not save to storage. Keep the app open until it is sent');
    }
  }

  Future<void> _submit(Map<String, dynamic> report) async {
    await queue.add(report);
    await refresh();
  }

  /// Called when the map stops moving.
  Future<void> setViewport(Bounds view) async {
    _area = view.padded();
    final loaded = _loadedArea;
    // Still inside what is already loaded, and that was complete.
    if (loaded != null && !truncated && loaded.contains(view)) return;
    await _loadHazards();
    _changed();
  }

  /// Returns an error message, or null. Only the newest request is applied.
  Future<String?> _loadHazards() async {
    final sequence = ++_loadSequence;
    final area = _area;
    try {
      final found = await api.getClusters(area);
      if (sequence == _loadSequence) {
        hazards = found;
        truncated = found.length >= ApiService.pageSize;
        _loadedArea = area;
        serverError = null;
      }
      return null;
    } on ApiException catch (e) {
      debugPrint('load failed: $e');
      if (sequence == _loadSequence) serverError = e.message;
      return e.message; // keep showing the last known hazards
    }
  }

  /// Uploads anything pending, then reloads hazards. Concurrent calls share one run.
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() {
        _refreshing = null;
      });

  Future<void> _refresh() async {
    String? uploadError;
    // Independent steps: a rejected upload key must not hide the hazards.
    try {
      await queue.flush();
    } on ApiException catch (e) {
      debugPrint('upload failed: $e');
      uploadError = e.message;
    }
    final loadError = await _loadHazards();
    serverError = loadError ?? uploadError;
    loading = false;
    _changed();
  }

  void _say(String message) {
    if (!_disposed) _messages.add(message);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    pause();
    _disposed = true;
    _messages.close();
    magnitude.dispose();
    position.dispose();
    api.close();
    super.dispose();
  }
}
