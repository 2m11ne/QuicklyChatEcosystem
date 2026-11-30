import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class OpenStreetMapRoute {
  const OpenStreetMapRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.instructions,
  });

  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;
  final List<RouteInstruction> instructions;

  factory OpenStreetMapRoute.fromJson(Map<String, dynamic> json) {
    if (json['code'] != 'Ok') {
      throw StateError(
        '${json['message'] ?? 'No driving route is available.'}',
      );
    }

    final routes = json['routes'];
    if (routes is! List || routes.isEmpty || routes.first is! Map) {
      throw const FormatException('The routing service returned no route.');
    }
    final route = Map<String, dynamic>.from(routes.first as Map);
    final geometry = route['geometry'];
    if (geometry is! Map || geometry['coordinates'] is! List) {
      throw const FormatException('The route geometry is invalid.');
    }

    final points = <LatLng>[];
    for (final coordinate in geometry['coordinates'] as List) {
      if (coordinate is! List ||
          coordinate.length < 2 ||
          coordinate[0] is! num ||
          coordinate[1] is! num) {
        throw const FormatException('The route contains invalid coordinates.');
      }
      points.add(
        LatLng(
          (coordinate[1] as num).toDouble(),
          (coordinate[0] as num).toDouble(),
        ),
      );
    }
    if (points.length < 2) {
      throw const FormatException('The route has too few coordinates.');
    }

    final legs = route['legs'];
    final instructions = <RouteInstruction>[];
    if (legs is List) {
      for (final legValue in legs) {
        if (legValue is! Map || legValue['steps'] is! List) continue;
        for (final stepValue in legValue['steps'] as List) {
          if (stepValue is! Map) continue;
          final step = Map<String, dynamic>.from(stepValue);
          final maneuver = step['maneuver'];
          if (maneuver is! Map) continue;
          final type = '${maneuver['type'] ?? 'continue'}';
          final modifier = maneuver['modifier']?.toString();
          final road = '${step['name'] ?? ''}'.trim();
          final distance = step['distance'];
          instructions.add(
            RouteInstruction(
              text: _instructionText(type, modifier, road),
              distanceMeters: distance is num ? distance.toDouble() : 0,
            ),
          );
        }
      }
    }

    final distance = route['distance'];
    final duration = route['duration'];
    if (distance is! num || duration is! num) {
      throw const FormatException('The route summary is invalid.');
    }

    return OpenStreetMapRoute(
      points: points,
      distanceMeters: distance.toDouble(),
      durationSeconds: duration.toDouble(),
      instructions: instructions,
    );
  }

  static String _instructionText(String type, String? modifier, String road) {
    final roadSuffix = road.isEmpty ? '' : ' onto $road';
    return switch (type) {
      'depart' =>
        road.isEmpty
            ? 'Start along the highlighted route'
            : 'Head toward $road',
      'arrive' => 'Arrive at your destination',
      'turn' => 'Turn ${modifier ?? 'ahead'}$roadSuffix',
      'continue' => road.isEmpty ? 'Continue straight' : 'Continue on $road',
      'merge' => 'Merge$roadSuffix',
      'fork' => 'Keep ${modifier ?? 'straight'}$roadSuffix',
      'roundabout' || 'rotary' => 'At the roundabout$roadSuffix',
      _ => '${type.replaceAll('_', ' ')}$roadSuffix',
    };
  }
}

class RouteInstruction {
  const RouteInstruction({required this.text, required this.distanceMeters});

  final String text;
  final double distanceMeters;
}

class OpenStreetMapRouter {
  OpenStreetMapRouter({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;

  Future<OpenStreetMapRoute> getDrivingRoute({
    required LatLng origin,
    required LatLng destination,
  }) async {
    final uri = Uri.https(
      'router.project-osrm.org',
      '/route/v1/driving/'
          '${origin.longitude},${origin.latitude};'
          '${destination.longitude},${destination.latitude}',
      {'overview': 'full', 'geometries': 'geojson', 'steps': 'true'},
    );
    final response = await _client
        .get(uri, headers: {'User-Agent': 'QuicklyChatDriver/1.0'})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError(_responseError(response));
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The routing service response is invalid.');
    }
    return OpenStreetMapRoute.fromJson(decoded);
  }

  String _responseError(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        switch (decoded['code']) {
          case 'NoRoute':
            return 'No road route connects the current GPS position to the destination. Check the emulator location and destination coordinates.';
          case 'NoSegment':
            return 'The current GPS position is not close to a mapped road. Check the emulator location.';
        }
        final message = decoded['message'];
        if (message is String && message.isNotEmpty) {
          return '$message (HTTP ${response.statusCode}).';
        }
      }
    } on FormatException {
      return 'The OpenStreetMap routing service returned HTTP ${response.statusCode}.';
    }
    return 'The OpenStreetMap routing service returned HTTP ${response.statusCode}.';
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
