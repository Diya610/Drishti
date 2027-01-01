import 'package:flutter/foundation.dart';

/// Override with --dart-define=API_BASE_URL=https://... (and API_KEY=...).
class AppConfig {
  static const String _url = String.fromEnvironment('API_BASE_URL');
  static const String apiKey = String.fromEnvironment('API_KEY');

  static String get apiBaseUrl {
    if (_url.isNotEmpty) return _url.replaceAll(RegExp(r'/+$'), '');
    // 10.0.2.2 is the Android emulator's alias for the host machine.
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return android ? 'http://10.0.2.2:8000' : 'http://localhost:8000';
  }
}
