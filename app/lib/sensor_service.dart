import 'package:sensors_plus/sensors_plus.dart';

class AccelSample {
  const AccelSample(this.t, this.x, this.y, this.z);

  /// Seconds on a monotonic clock.
  final double t, x, y, z;
}

class SensorService {
  /// Raw accelerometer (gravity included) at about 50 Hz.
  Stream<AccelSample> samples() {
    final clock = Stopwatch()..start();
    return accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval).map(
      (e) => AccelSample(clock.elapsedMicroseconds / 1e6, e.x, e.y, e.z),
    );
  }
}
