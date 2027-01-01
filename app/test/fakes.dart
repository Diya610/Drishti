import 'dart:typed_data';

import 'package:app/location_service.dart';
import 'package:app/photo_vault.dart';
import 'package:app/report_queue.dart';
import 'package:app/sensor_service.dart';

class MemoryStore implements KeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakeLocation extends LocationService {
  FakeLocation(this.status);

  final LocationStatus status;

  @override
  Future<LocationStatus> ensurePermission({bool request = true}) async => status;

  @override
  Stream<Fix> fixes() => const Stream.empty();
}

class FakeSensors extends SensorService {
  @override
  Stream<AccelSample> samples() => const Stream.empty();
}

class MemoryVault implements PhotoVault {
  final Map<String, Uint8List> files = {};

  @override
  Future<void> save(String name, Uint8List bytes) async => files[name] = bytes;

  @override
  Future<Uint8List?> read(String name) async => files[name];

  @override
  Future<void> delete(String name) async => files.remove(name);
}
