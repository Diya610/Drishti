import 'dart:convert';

import 'package:app/api_service.dart';
import 'package:app/app_controller.dart';
import 'package:app/location_service.dart';
import 'package:app/main.dart';
import 'package:app/report_queue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

void main() {
  testWidgets('shows permission notice and dashboard hazards', (tester) async {
    final api = ApiService(
      baseUrl: 'http://x',
      client: MockClient((_) async => http.Response(
          jsonEncode([
            {'id': 1, 'lat': 6.6, 'lon': 3.3, 'severity': 'high', 'count': 2}
          ]),
          200)),
    );
    final controller = AppController(
      api: api,
      queue: ReportQueue(MemoryStore(), api),
      location: FakeLocation(LocationStatus.denied),
      sensors: FakeSensors(),
    );
    await tester.pumpWidget(DrishtiApp(
      controller: controller,
      mapBuilder: (_, _, _) => const SizedBox.expand(),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Location permission'), findsOneWidget);

    await tester.tap(find.text('Dashboard'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pothole · high'), findsOneWidget);

    await tester.pumpWidget(const SizedBox()); // disposes timers
  });
}
