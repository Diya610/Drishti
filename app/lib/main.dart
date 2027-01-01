import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'api_service.dart';
import 'app_controller.dart';
import 'home_screen.dart';
import 'location_service.dart';
import 'photo_vault.dart';
import 'report_queue.dart';
import 'sensor_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final api = ApiService();
  runApp(DrishtiApp(
    controller: AppController(
      api: api,
      queue: ReportQueue(PrefsStore(), api, photos: kIsWeb ? null : FilePhotoVault()),
      location: LocationService(),
      sensors: SensorService(),
    ),
  ));
}

class DrishtiApp extends StatelessWidget {
  const DrishtiApp({super.key, required this.controller, this.mapBuilder});

  final AppController controller;

  /// Replaces the Google map in tests.
  final HazardMapBuilder? mapBuilder;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Drishti',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.deepOrange),
      darkTheme: ThemeData(colorSchemeSeed: Colors.deepOrange, brightness: Brightness.dark),
      home: HomeScreen(controller: controller, mapBuilder: mapBuilder),
    );
  }
}
