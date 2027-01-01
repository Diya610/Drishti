import 'dart:math';

/// Tuning values. Heuristics, not field calibrated: validate on real drives.
class DetectorConfig {
  const DetectorConfig({
    this.minPeak = 4.0,
    this.maxThreshold = 9.0,
    this.noiseFactor = 3.5,
    this.window = 0.30,
    this.tailStart = 0.5,
    this.tailEnd = 0.9,
    this.maxTailBusy = 0.4,
    this.warmup = 1.5,
    this.refractory = 1.5,
    this.gravityTau = 0.6,
    this.smoothTau = 0.012,
    this.minSpeed = 2.8,
    this.maxPeak = 60,
    this.minVerticalRatio = 0.55,
    this.maxTiltDegrees = 20,
    this.minConfidence = 0.45,
  });

  final double minPeak, maxThreshold, noiseFactor, window, warmup, refractory;
  final double tailStart, tailEnd, maxTailBusy;
  final double gravityTau, smoothTau, minSpeed, maxPeak;
  final double minVerticalRatio, maxTiltDegrees, minConfidence;
}

class Impact {
  const Impact({required this.peak, required this.confidence, this.age = 0});

  /// Seconds between the impact starting and it being confirmed.
  final double age;

  /// Peak vertical acceleration with gravity removed, m/s^2.
  final double peak;
  final double confidence;
}

/// Orientation-independent pothole detector. Pure Dart: feed raw accelerometer
/// samples (gravity included) with a monotonic time in seconds.
///
/// Gravity is estimated with a low-pass filter; the remainder is projected onto
/// it to get vertical acceleration, lightly smoothed, then peak-picked against a
/// threshold that adapts to road noise. Candidate events are rejected when they
/// look like handling, shaking, a dropped phone or a stationary bump.
class PotholeDetector {
  PotholeDetector([this.config = const DetectorConfig()]);

  final DetectorConfig config;

  /// Why the most recent candidate was discarded (for logs and tests).
  String? lastRejection;

  List<double>? _g;
  double _start = 0, _last = 0, _smooth = 0;
  double _lastEnd = double.negativeInfinity;
  double _lastFreeFall = double.negativeInfinity;
  double? _lowSince;
  double? _eventStart;
  double _threshold = 0;
  final List<List<double>> _event = []; // [smoothed, vertical, horizontal]
  final List<double> _tail = []; // |smoothed| after the event, to confirm it settled
  final List<List<double>> _noise = []; // [time, vertical^2]
  final List<List<double>> _gravityHistory = []; // [time, x, y, z]

  void reset() {
    _g = null;
    _eventStart = null;
    _lowSince = null;
    _smooth = 0;
    _lastEnd = double.negativeInfinity;
    _lastFreeFall = double.negativeInfinity;
    _event.clear();
    _tail.clear();
    _noise.clear();
    _gravityHistory.clear();
  }

  double get threshold {
    var sum = 0.0;
    for (final n in _noise) {
      sum += n[1];
    }
    final rms = _noise.isEmpty ? 0.0 : sqrt(sum / _noise.length);
    return min(config.maxThreshold, max(config.minPeak, config.noiseFactor * rms));
  }

  /// [speed] is ground speed in m/s, or null when unknown.
  Impact? add(double t, double x, double y, double z, {double? speed}) {
    if (!(x.isFinite && y.isFinite && z.isFinite && t.isFinite)) return null;
    if (_g != null && (t - _last > 0.5 || t < _last)) reset(); // gap in data
    if (_g == null) {
      _g = [x, y, z];
      _start = _last = t;
      return null;
    }
    final dt = t - _last;
    if (dt <= 0) return null;
    _last = t;

    final raw = sqrt(x * x + y * y + z * z);
    if (raw < 2.0) {
      _lowSince ??= t;
      if (t - _lowSince! >= 0.08) _lastFreeFall = t;
    } else {
      _lowSince = null;
    }

    final g = _g!;
    if (_eventStart == null) {
      // Frozen during an event so the impact does not leak into gravity.
      final a = dt / (config.gravityTau + dt);
      g[0] += a * (x - g[0]);
      g[1] += a * (y - g[1]);
      g[2] += a * (z - g[2]);
      _gravityHistory.add([t, g[0], g[1], g[2]]);
      while (t - _gravityHistory.first[0] > 1.0) {
        _gravityHistory.removeAt(0);
      }
    }
    final gn = sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
    if (gn < 1e-6) return null;
    final lx = x - g[0], ly = y - g[1], lz = z - g[2];
    final v = (lx * g[0] + ly * g[1] + lz * g[2]) / gn;
    final h = sqrt(max(0.0, lx * lx + ly * ly + lz * lz - v * v));
    _smooth += dt / (config.smoothTau + dt) * (v - _smooth);

    if (_eventStart == null) {
      final limit = threshold;
      if (t - _start >= config.warmup &&
          t - _lastEnd >= config.refractory &&
          _smooth.abs() >= limit) {
        _eventStart = t;
        _threshold = limit;
        _tail.clear();
        _event
          ..clear()
          ..add([_smooth, v, h]);
      } else {
        _noise.add([t, v * v]);
        while (t - _noise.first[0] > 2.0) {
          _noise.removeAt(0);
        }
      }
      return null;
    }

    final age = t - _eventStart!;
    if (age < config.window) {
      _event.add([_smooth, v, h]);
      return null;
    }
    if (age >= config.tailStart) _tail.add(_smooth.abs());
    if (age < config.tailEnd) return null;
    _eventStart = null;
    _lastEnd = t;
    return _evaluate(t, speed, age);
  }

  Impact? _evaluate(double t, double? speed, double age) {
    var hi = 0.0, lo = 0.0, ev = 0.0, eh = 0.0;
    for (final s in _event) {
      hi = max(hi, s[0]);
      lo = min(lo, s[0]);
      ev += s[1] * s[1];
      eh += s[2] * s[2];
    }
    final peak = max(hi, -lo);
    var strong = 0, swings = 0, sign = 0;
    for (final s in _event) {
      if (s[0].abs() >= 0.5 * peak) {
        strong++;
        final now = s[0] > 0 ? 1 : -1;
        if (sign != 0 && now != sign) swings++;
        sign = now;
      }
    }
    final ratio = ev / (ev + eh + 1e-9);

    Impact? reject(String why) {
      lastRejection = why;
      return null;
    }

    if (speed != null && speed < config.minSpeed) return reject('too slow');
    if (t - _lastFreeFall < 1.0) return reject('free fall');
    if (peak > config.maxPeak) return reject('implausibly strong');
    if (strong < 2) return reject('single-sample spike');
    // A road impact dies away; shaking carries on. A brief rear-wheel hit passes.
    final busy = _tail.where((a) => a >= 0.5 * peak).length;
    if (swings > 4 ||
        strong > 0.8 * _event.length ||
        busy > config.maxTailBusy * _tail.length) {
      return reject('sustained shaking');
    }
    if (ratio < config.minVerticalRatio) return reject('mostly horizontal');
    if (_tiltDegrees() > config.maxTiltDegrees) return reject('phone was moved');

    double unit(double value) => value.clamp(0.0, 1.0).toDouble();
    final confidence = 0.25 +
        0.35 * unit((peak - _threshold) / 8) +
        0.15 * unit((ratio - config.minVerticalRatio) / 0.35) +
        0.15 * unit(min(hi, -lo) / peak / 0.5) + // dip and rebound
        0.10 * (speed == null ? 0.0 : unit((speed - config.minSpeed) / 5.5));
    if (confidence < config.minConfidence) return reject('low confidence');
    lastRejection = null;
    return Impact(peak: peak, confidence: unit(confidence), age: age);
  }

  double _tiltDegrees() {
    if (_gravityHistory.length < 2) return 0;
    final a = _gravityHistory.first, b = _gravityHistory.last;
    final na = sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]);
    final nb = sqrt(b[1] * b[1] + b[2] * b[2] + b[3] * b[3]);
    if (na < 1e-6 || nb < 1e-6) return 0;
    final cosine = (a[1] * b[1] + a[2] * b[2] + a[3] * b[3]) / (na * nb);
    return acos(cosine.clamp(-1.0, 1.0)) * 180 / pi;
  }
}
