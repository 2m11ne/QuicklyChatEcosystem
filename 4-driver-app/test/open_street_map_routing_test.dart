import 'dart:convert';

import 'package:driver_app/open_street_map_routing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test(
    'requests a road route from the live origin to the destination',
    () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'router.project-osrm.org');
        expect(request.url.path, contains('/10.1815,36.8065;10.1825,36.8075'));
        expect(request.url.queryParameters['steps'], 'true');
        return http.Response(jsonEncode(_routeResponse), 200);
      });
      final router = OpenStreetMapRouter(client: client);

      final route = await router.getDrivingRoute(
        origin: const LatLng(36.8065, 10.1815),
        destination: const LatLng(36.8075, 10.1825),
      );

      expect(route.points, [
        const LatLng(36.8065, 10.1815),
        const LatLng(36.8075, 10.1825),
      ]);
      expect(route.distanceMeters, 240);
      expect(route.durationSeconds, 60);
      expect(route.instructions.first.text, 'Head toward Avenue Habib');
      client.close();
    },
  );

  test('reports when the routing service cannot find a route', () {
    expect(
      () => OpenStreetMapRoute.fromJson({
        'code': 'NoRoute',
        'message': 'No route found between points',
      }),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'explains when GPS and destination have no connecting road route',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'code': 'NoRoute',
            'message': 'No route found between points',
          }),
          400,
        ),
      );
      final router = OpenStreetMapRouter(client: client);

      await expectLater(
        router.getDrivingRoute(
          origin: const LatLng(37.422, -122.084),
          destination: const LatLng(36.8065, 10.1815),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Check the emulator location'),
          ),
        ),
      );
      client.close();
    },
  );
}

const _routeResponse = {
  'code': 'Ok',
  'routes': [
    {
      'distance': 240,
      'duration': 60,
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [10.1815, 36.8065],
          [10.1825, 36.8075],
        ],
      },
      'legs': [
        {
          'steps': [
            {
              'distance': 120,
              'name': 'Avenue Habib',
              'maneuver': {
                'type': 'depart',
                'location': [10.1815, 36.8065],
              },
            },
            {
              'distance': 120,
              'name': '',
              'maneuver': {
                'type': 'arrive',
                'location': [10.1825, 36.8075],
              },
            },
          ],
        },
      ],
    },
  ],
};
