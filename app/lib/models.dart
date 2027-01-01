const hazardTypes = <String, String>{
  'pothole': 'Pothole',
  'speed_bump': 'Unmarked speed bump',
  'broken_road': 'Broken road',
  'waterlogging': 'Waterlogging',
  'other': 'Other hazard',
};

/// A map area. [west] greater than [east] means it crosses the antimeridian.
class Bounds {
  const Bounds(this.south, this.west, this.north, this.east);

  final double south, west, north, east;

  double get width => east >= west ? east - west : east - west + 360;

  /// Grown by [margin] of each dimension on every side.
  Bounds padded([double margin = 0.25]) {
    final dLat = (north - south) * margin, dLon = width * margin;
    final s = (south - dLat).clamp(-90.0, 90.0), n = (north + dLat).clamp(-90.0, 90.0);
    if (width + 2 * dLon >= 360) return Bounds(s, -180, n, 180);
    double wrap(double lon) => (lon + 540) % 360 - 180;
    return Bounds(s, wrap(west - dLon), n, wrap(east + dLon));
  }

  bool contains(Bounds o) {
    if (o.south < south || o.north > north) return false;
    return width >= 360 || (o.west - west) % 360 + o.width <= width;
  }

  Map<String, String> toQuery() => {
        'min_lat': '$south',
        'min_lon': '$west',
        'max_lat': '$north',
        'max_lon': '$east',
      };
}

class Hazard {
  const Hazard({
    required this.id,
    required this.lat,
    required this.lon,
    required this.count,
    required this.uniqueDevices,
    required this.severity,
    required this.confidence,
    required this.avgMagnitude,
    required this.type,
    this.lastSeen,
  });

  final int id, count, uniqueDevices;
  final double lat, lon, confidence, avgMagnitude;
  final String severity, type;
  final DateTime? lastSeen;

  String get typeLabel => hazardTypes[type] ?? 'Hazard';

  /// Throws [FormatException] on malformed server data.
  factory Hazard.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('hazard is not an object');
    final lat = json['lat'], lon = json['lon'], severity = json['severity'];
    if (lat is! num || lon is! num || severity is! String) {
      throw const FormatException('hazard is missing fields');
    }
    num number(String key) => json[key] is num ? json[key] as num : 0;
    return Hazard(
      id: number('id').toInt(),
      lat: lat.toDouble(), // JSON whole numbers decode as int
      lon: lon.toDouble(),
      count: number('count').toInt(),
      uniqueDevices: number('unique_devices').toInt(),
      severity: severity,
      confidence: number('confidence').toDouble(),
      avgMagnitude: number('avg_magnitude').toDouble(),
      type: json['hazard_type'] is String ? json['hazard_type'] as String : 'pothole',
      lastSeen: DateTime.tryParse('${json['last_seen']}'),
    );
  }
}
