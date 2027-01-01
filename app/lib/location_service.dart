import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

enum LocationStatus { ready, serviceDisabled, denied, deniedForever, error }

class Fix {
  const Fix(this.lat, this.lon,
      {this.speed, this.accuracy, this.heading, required this.time});

  final double lat, lon;
  final double? speed, accuracy;

  /// Degrees clockwise from north.
  final double? heading;

  /// When the app received the fix.
  final DateTime time;

  /// Dead-reckoned position at [when], for impacts confirmed after the fact.
  Fix at(DateTime when) {
    final s = speed, h = heading;
    if (s == null || h == null || s < 1) return this;
    final metres = s * (when.difference(time).inMilliseconds / 1000).clamp(-5.0, 5.0);
    final rad = h * pi / 180;
    final cosLat = max(cos(lat * pi / 180), 0.01);
    return Fix(
      lat + metres * cos(rad) / 111320,
      lon + metres * sin(rad) / (111320 * cosLat),
      speed: speed,
      accuracy: accuracy,
      heading: heading,
      time: when,
    );
  }
}

class LocationService {
  /// With [request] false no system dialog is shown.
  Future<LocationStatus> ensurePermission({bool request = true}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return LocationStatus.serviceDisabled;
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied && request) {
        p = await Geolocator.requestPermission();
      }
      return switch (p) {
        LocationPermission.always || LocationPermission.whileInUse => LocationStatus.ready,
        LocationPermission.deniedForever => LocationStatus.deniedForever,
        _ => LocationStatus.denied,
      };
    } on Exception catch (e) {
      debugPrint('location permission: $e');
      return LocationStatus.error;
    }
  }

  Stream<Fix> fixes() {
    final LocationSettings settings =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? AndroidSettings(
                accuracy: LocationAccuracy.high,
                intervalDuration: const Duration(seconds: 1),
              )
            : const LocationSettings(accuracy: LocationAccuracy.high);
    return Geolocator.getPositionStream(locationSettings: settings).map((p) => Fix(
          p.latitude,
          p.longitude,
          speed: p.speed >= 0 ? p.speed : null,
          accuracy: p.accuracy,
          // 0 with no accuracy means "unknown", not north.
          heading: p.heading > 0 || (p.heading == 0 && p.headingAccuracy > 0) ? p.heading : null,
          time: DateTime.now(),
        ));
  }

  Future<void> openSettings(LocationStatus status) async {
    if (kIsWeb) return;
    if (status == LocationStatus.serviceDisabled) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }
}
