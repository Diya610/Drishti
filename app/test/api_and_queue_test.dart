import 'dart:convert';
import 'dart:typed_data';

import 'package:app/api_service.dart';
import 'package:app/follow_camera.dart';
import 'package:app/location_service.dart';
import 'package:app/models.dart';
import 'package:app/report_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

void main() {
  ApiService api(Future<http.Response> Function(http.Request) handler) =>
      ApiService(client: MockClient(handler), baseUrl: 'http://x', apiKey: 'k');

  test('parses whole-number coordinates', () async {
    final a = api((_) async => http.Response(
        jsonEncode([
          {'id': 1, 'lat': 6, 'lon': 3, 'severity': 'high', 'count': 2}
        ]),
        200));
    expect((await a.getClusters()).single.lat, 6.0);
  });

  test('bad responses become ApiException', () async {
    expect(api((_) async => http.Response('oops', 200)).getClusters(), throwsA(isA<ApiException>()));
    expect(api((_) async => http.Response('', 500)).getClusters(), throwsA(isA<ApiException>()));
  });

  test('queue keeps reports while offline and survives a restart', () async {
    final store = MemoryStore();
    var online = false;
    final sent = <Map<String, dynamic>>[];
    final a = api((r) async {
      if (!online) return http.Response('', 503);
      sent.add(jsonDecode(r.body) as Map<String, dynamic>);
      return http.Response('{}', 200);
    });
    final q = ReportQueue(store, a);
    await q.add({'lat': 1.0});
    await expectLater(q.flush(), throwsA(isA<ApiException>()));

    online = true;
    final restarted = ReportQueue(store, a);
    await restarted.flush();
    expect(restarted.length, 0);
    expect(sent.single['client_id'], isNotEmpty);
    expect(sent.single['device_id'], isNotEmpty);
  });

  test('queue drops reports the server rejects', () async {
    final q = ReportQueue(MemoryStore(), api((_) async => http.Response('', 422)));
    await q.add({'lat': 1.0});
    await q.flush();
    expect(q.length, 0);
  });

  test('fix is moved back along the heading to the impact time', () {
    final time = DateTime(2026);
    final fix = Fix(0, 0, speed: 10, heading: 0, time: time);
    final before = fix.at(time.subtract(const Duration(seconds: 1)));
    expect(before.lat, closeTo(-10 / 111320, 1e-9));
    expect(before.lon, closeTo(0, 1e-9));
  });

  test('photo upload resumes without re-posting after a restart', () async {
    final store = MemoryStore();
    final vault = MemoryVault();
    var posts = 0, uploads = 0;
    var photoUp = false;
    final a = api((r) async {
      if (r.method == 'POST') {
        posts++;
        return http.Response('{"report_id": 7}', 200);
      }
      if (!photoUp) return http.Response('', 503);
      uploads++;
      expect(r.url.path, '/reports/7/photo');
      return http.Response('{}', 200);
    });
    final q = ReportQueue(store, a, photos: vault);
    await q.add({'lat': 1.0}, photo: Uint8List.fromList([1, 2, 3]));
    await expectLater(q.flush(), throwsA(isA<ApiException>()));
    photoUp = true;
    await ReportQueue(store, a, photos: vault).flush();
    expect([posts, uploads, vault.files.length], [1, 1, 0]);
  });

  test('a non-JSON 200 is not treated as delivered', () async {
    final q = ReportQueue(MemoryStore(), api((_) async => http.Response('<html>', 200)));
    await q.add({'lat': 1.0});
    await expectLater(q.flush(), throwsA(isA<ApiException>()));
    expect(q.length, 1);
  });

  test('corrupt storage is backed up, not silently lost', () async {
    final store = MemoryStore()..values['report_queue'] = '{broken';
    await ReportQueue(store, api((_) async => http.Response('{}', 200))).load();
    expect(store.values['report_queue_corrupt'], '{broken');
  });

  test('camera follows new fixes until the user pans away', () {
    final camera = FollowCamera();
    Fix at(double lat) => Fix(lat, 3, time: DateTime(2026));
    expect(camera.onFix(at(6)), isNotNull);
    expect(camera.onFix(at(6.00001)), isNull);
    expect(camera.onFix(at(6.001)), isNotNull);
    camera.stop();
    expect(camera.onFix(at(6.01)), isNull);
    expect(camera.resume(at(6.01)), isNotNull);
  });

  test('bounds containment and padding across the antimeridian', () {
    const view = Bounds(-1, 179, 1, -179);
    expect(view.width, 2);
    expect(view.padded().contains(view), isTrue);
    expect(view.contains(view.padded()), isFalse);
    expect(const Bounds(-90, -180, 90, 180).contains(view), isTrue);
  });
}
