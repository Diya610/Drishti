import 'dart:math';

import 'package:app/detection/pothole_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs 50 Hz data through a detector. [signal] returns x, y, z at time t.
List<Impact> run(List<double> Function(double t) signal, {double? speed = 8, double seconds = 5}) {
  final d = PotholeDetector();
  final hits = <Impact>[];
  for (var i = 0; i < seconds * 50; i++) {
    final t = i / 50;
    final s = signal(t);
    final hit = d.add(t, s[0], s[1], s[2], speed: speed);
    if (hit != null) hits.add(hit);
  }
  return hits;
}

/// A dip followed by a rebound starting at t = 3 s.
double bump(double t) {
  final i = (t * 50).round() - 150;
  const shape = [-6.0, -9.0, -5.0, 6.0, 11.0, 7.0];
  return i >= 0 && i < shape.length ? shape[i] : 0;
}

const g = 9.81;

void main() {
  test('steady road gives nothing', () {
    expect(run((t) => [0, 0, g + 0.5 * sin(40 * t)]), isEmpty);
  });

  test('pothole is detected once, without gravity in the peak', () {
    final hits = run((t) => [0, 0, g + bump(t)]);
    expect(hits, hasLength(1));
    expect(hits.single.peak, inInclusiveRange(6, 12));
    expect(hits.single.confidence, greaterThan(0.6));
  });

  test('detection does not depend on phone orientation', () {
    final hits = run((t) {
      final a = (g + bump(t)) / sqrt(3);
      return [a, a, a];
    });
    expect(hits, hasLength(1));
  });

  test('stationary bump is ignored', () {
    expect(run((t) => [0, 0, g + bump(t)], speed: 0), isEmpty);
  });

  test('horizontal jolt such as braking is ignored', () {
    expect(run((t) => [bump(t), 0, g]), isEmpty);
  });

  test('hand shaking is ignored', () {
    expect(run((t) => [0, 0, g + (t > 2 ? 12 * sin(2 * pi * 9 * t) : 0)]), isEmpty);
  });

  test('slower shaking is ignored', () {
    for (final hz in [4, 5, 6, 7]) {
      expect(
        run((t) => [0, 0, g + (t > 2 ? 12 * sin(2 * pi * hz * t) : 0)], seconds: 12),
        isEmpty,
        reason: '$hz Hz',
      );
    }
  });

  test('rear wheel hitting the same pothole does not cancel it', () {
    expect(run((t) => [0, 0, g + bump(t) + bump(t - 0.64)]), hasLength(1));
  });

  test('dropped phone is ignored', () {
    expect(
      run((t) {
        if (t >= 3 && t < 3.3) return [0, 0, 0.3];
        if (t >= 3.3 && t < 3.36) return [0, 0, 45];
        return [0, 0, g];
      }),
      isEmpty,
    );
  });

  test('non-finite samples are ignored', () {
    expect(run((t) => [double.nan, 0, g]), isEmpty);
  });
}
