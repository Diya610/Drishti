import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'photo_vault.dart';

abstract class KeyValueStore {
  Future<String?> read(String key);

  /// Throws if the value could not be saved.
  Future<void> write(String key, String value);
}

class PrefsStore implements KeyValueStore {
  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String value) async {
    final saved = await (await SharedPreferences.getInstance()).setString(key, value);
    if (!saved) throw StateError('preferences write failed');
  }
}

String randomId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class Queued {
  const Queued(this.id, {required this.durable});

  final String id;

  /// False if it is held in memory only and would be lost with the app.
  final bool durable;
}

/// Persists reports (and their photos) until the server accepts them.
/// Keys starting with "_" are local bookkeeping and are never uploaded.
class ReportQueue {
  ReportQueue(this._store, this._api, {PhotoVault? photos, this.maxItems = 200})
      : _photos = photos;

  final KeyValueStore _store;
  final ApiService _api;
  final PhotoVault? _photos;
  final int maxItems;

  static const _queueKey = 'report_queue';
  static const _corruptKey = 'report_queue_corrupt';
  static const _deviceKey = 'device_id';
  static const _maxServerErrors = 5;

  final List<Map<String, dynamic>> _items = [];

  /// Ids the server permanently refused, and ids whose photo was dropped.
  final Set<String> rejected = {};
  final Set<String> photoLost = {};

  bool _loaded = false;
  Future<void>? _loading;
  Future<void>? _flushing;
  Future<void> _writes = Future.value();
  String _deviceId = '';

  int get length => _items.length;
  bool isPending(String id) => _items.any((i) => i['client_id'] == id);

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _load().whenComplete(() {
      _loading = null;
    });
  }

  Future<void> _load() async {
    final String? device, saved;
    try {
      device = await _store.read(_deviceKey);
      saved = await _store.read(_queueKey);
    } on Object catch (e) {
      // Do not overwrite what could not be read; try again next time.
      debugPrint('queue storage unreadable: $e');
      if (_deviceId.isEmpty) _deviceId = randomId();
      return;
    }
    _loaded = true;
    final restored = <Map<String, dynamic>>[];
    var damaged = false;
    if (saved != null) {
      try {
        for (final item in jsonDecode(saved) as List) {
          if (item is Map && item['client_id'] is String) {
            restored.add(Map<String, dynamic>.from(item));
          } else {
            damaged = true;
          }
        }
      } on Object {
        damaged = true;
      }
    }
    _items.insertAll(0, restored);
    if (damaged) await _write(_corruptKey, saved!);
    if (device != null && device.isNotEmpty) {
      _deviceId = device;
    } else {
      if (_deviceId.isEmpty) _deviceId = randomId();
      await _write(_deviceKey, _deviceId);
    }
  }

  Future<Queued> add(Map<String, dynamic> report, {Uint8List? photo}) async {
    await load();
    final id = randomId();
    var durable = true;
    String? photoName;
    if (photo != null) {
      try {
        await _photos!.save(id, photo);
        photoName = id;
      } on Object catch (e) {
        debugPrint('photo not saved: $e');
        photoLost.add(id);
      }
    }
    _items.add({
      'observed_at': DateTime.now().toUtc().toIso8601String(),
      ...report,
      'client_id': id,
      'device_id': _deviceId,
      '_photo': ?photoName,
    });
    if (_items.length > maxItems) {
      // Automatic detections are the cheapest to lose.
      final auto = _items.indexWhere((i) => i['source'] != 'manual');
      await _discardPhoto(_items.removeAt(auto < 0 ? 0 : auto));
    }
    durable = await _persist();
    return Queued(id, durable: durable);
  }

  /// Sends queued reports in order. Throws [ApiException] on a retryable failure.
  Future<void> flush() => _flushing ??= _flush().whenComplete(() {
        _flushing = null;
      });

  Future<void> _flush() async {
    await load();
    while (_items.isNotEmpty) {
      final item = _items.first;
      final id = item['client_id'] as String;
      try {
        await _send(item, id);
      } on ApiException catch (e) {
        if (!e.permanent) {
          if ((e.status ?? 0) >= 500) {
            final tries = (item['_errors'] as int? ?? 0) + 1;
            item['_errors'] = tries;
            // One report the server chokes on must not block all the others.
            if (tries % _maxServerErrors == 0 && _items.remove(item)) _items.add(item);
            await _persist();
          }
          rethrow;
        }
        rejected.add(id);
      }
      _items.remove(item);
      await _persist();
      await _discardPhoto(item);
    }
  }

  Future<void> _send(Map<String, dynamic> item, String id) async {
    var reportId = item['_report_id'] as int?;
    if (reportId == null) {
      final reply = await _api.postReport({
        for (final e in item.entries)
          if (!e.key.startsWith('_')) e.key: e.value,
      });
      reportId = reply['report_id'] is int ? reply['report_id'] as int : null;
    }
    final name = item['_photo'] as String?;
    if (name == null) return;
    Uint8List? bytes;
    try {
      bytes = await _photos?.read(name);
    } on Object catch (e) {
      debugPrint('photo unreadable: $e');
    }
    if (reportId == null || bytes == null) {
      photoLost.add(id);
      return;
    }
    // Remember the report was accepted, so a restart only retries the photo.
    item['_report_id'] = reportId;
    await _persist();
    try {
      await _api.uploadPhoto(reportId, item['device_id'] as String, bytes);
    } on ApiException catch (e) {
      if (!e.permanent && e.status != 404) rethrow;
      photoLost.add(id);
    }
  }

  Future<void> _discardPhoto(Map<String, dynamic> item) async {
    final name = item['_photo'] as String?;
    if (name == null) return;
    try {
      await _photos?.delete(name);
    } on Object catch (e) {
      debugPrint('photo not deleted: $e');
    }
  }

  Future<bool> _persist() async {
    if (!_loaded) return false;
    return _write(_queueKey, jsonEncode(_items));
  }

  /// Writes are chained so an older snapshot can never land after a newer one.
  Future<bool> _write(String key, String value) {
    final done = _writes.then((_) async {
      try {
        await _store.write(key, value);
        return true;
      } on Object catch (e) {
        debugPrint('queue not saved: $e');
        return false;
      }
    });
    _writes = done;
    return done;
  }
}
