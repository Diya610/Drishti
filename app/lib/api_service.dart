import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.status});

  final String message;
  final int? status;

  /// The server will never accept this payload, so retrying is pointless.
  bool get permanent =>
      status == 400 || status == 413 || status == 415 || status == 422;

  @override
  String toString() => message;
}

class ApiService {
  ApiService({
    http.Client? client,
    String? baseUrl,
    String apiKey = AppConfig.apiKey,
    this.timeout = const Duration(seconds: 8),
  })  : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? AppConfig.apiBaseUrl,
        _apiKey = apiKey;

  final http.Client _client;
  final String baseUrl;
  final String _apiKey;
  final Duration timeout;

  static const pageSize = 500;

  Map<String, String> get _auth => {if (_apiKey.isNotEmpty) 'X-API-Key': _apiKey};

  /// Returns the server's reply, which includes `report_id`.
  Future<Map<String, dynamic>> postReport(Map<String, dynamic> report) async {
    final body = await _send(() => _client.post(
          Uri.parse('$baseUrl/report'),
          headers: {'Content-Type': 'application/json', ..._auth},
          body: jsonEncode(report),
        ));
    final reply = _decode(body);
    // A 200 that is not our JSON (captive portal) must not count as delivered.
    if (reply is! Map<String, dynamic>) {
      throw const ApiException('Unexpected response from server');
    }
    return reply;
  }

  Future<void> uploadPhoto(int reportId, String deviceId, Uint8List jpeg) => _send(
        () => _client.put(
          Uri.parse('$baseUrl/reports/$reportId/photo'),
          headers: {'Content-Type': 'image/jpeg', 'X-Device-Id': deviceId, ..._auth},
          body: jpeg,
        ),
        limit: const Duration(seconds: 45),
      );

  Future<List<Hazard>> getClusters([Bounds? area]) async {
    final uri = Uri.parse('$baseUrl/clusters')
        .replace(queryParameters: {'limit': '$pageSize', ...?area?.toQuery()});
    final data = _decode(await _send(() => _client.get(uri)));
    try {
      return (data as List).map(Hazard.fromJson).toList();
    } on Object {
      throw const ApiException('Unexpected response from server');
    }
  }

  /// Approved photo URLs for one hazard.
  Future<List<String>> getPhotoUrls(int clusterId) async {
    final data =
        _decode(await _send(() => _client.get(Uri.parse('$baseUrl/clusters/$clusterId'))));
    final ids = data is Map ? data['photos'] : null;
    return [
      if (ids is List)
        for (final id in ids) '$baseUrl/photos/$id',
    ];
  }

  Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const ApiException('Unexpected response from server');
    }
  }

  Future<String> _send(Future<http.Response> Function() request, {Duration? limit}) async {
    final http.Response res;
    try {
      res = await request().timeout(limit ?? timeout);
    } on TimeoutException {
      throw const ApiException('Server timed out');
    } on Exception {
      throw const ApiException('Cannot reach server');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Server error ${res.statusCode}', status: res.statusCode);
    }
    return res.body;
  }

  void close() => _client.close();
}
