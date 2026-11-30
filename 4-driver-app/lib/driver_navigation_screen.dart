import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:driver_app/open_street_map_routing.dart';

const _green = Color(0xFF20A477);

class DriverNavigationScreen extends StatefulWidget {
  const DriverNavigationScreen({
    super.key,
    required this.initialPosition,
    required this.destination,
    required this.destinationLabel,
  });

  final LatLng initialPosition;
  final LatLng destination;
  final String destinationLabel;

  @override
  State<DriverNavigationScreen> createState() => _DriverNavigationScreenState();
}

class _DriverNavigationScreenState extends State<DriverNavigationScreen> {
  final _mapController = MapController();
  final _router = OpenStreetMapRouter();
  StreamSubscription<Position>? _positionSubscription;
  LatLng? _driverPosition;
  LatLng? _lastRouteOrigin;
  OpenStreetMapRoute? _route;
  DateTime? _lastRouteRequest;
  String? _routeError;
  String? _locationError;
  bool _routeLoading = true;
  bool _routeRequestInProgress = false;
  bool _mapReady = false;
  bool _followDriver = false;
  bool _mapTilesUnavailable = false;

  @override
  void initState() {
    super.initState();
    _driverPosition = widget.initialPosition;
    _lastRouteOrigin = widget.initialPosition;
    unawaited(_loadRoute(widget.initialPosition, initial: true));
    _positionSubscription =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 15,
          ),
        ).listen(
          _onPosition,
          onError: (Object error) {
            if (mounted) {
              setState(
                () => _locationError = 'Live GPS updates stopped: $error',
              );
            }
          },
        );
  }

  @override
  void dispose() {
    unawaited(_positionSubscription?.cancel());
    _router.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _onPosition(Position position) {
    final point = LatLng(position.latitude, position.longitude);
    setState(() {
      _driverPosition = point;
      _locationError = null;
    });
    if (_followDriver && _mapReady) _mapController.move(point, 16);
    _maybeRefreshRoute(point);
  }

  void _maybeRefreshRoute(LatLng position) {
    final origin = _lastRouteOrigin;
    final lastRequest = _lastRouteRequest;
    if (origin == null || _routeRequestInProgress) return;
    if (Geolocator.distanceBetween(
          origin.latitude,
          origin.longitude,
          position.latitude,
          position.longitude,
        ) <
        250) {
      return;
    }
    if (lastRequest != null &&
        DateTime.now().difference(lastRequest) < const Duration(seconds: 30)) {
      return;
    }
    unawaited(_loadRoute(position));
  }

  Future<void> _loadRoute(LatLng origin, {bool initial = false}) async {
    if (_routeRequestInProgress) return;
    _routeRequestInProgress = true;
    _lastRouteRequest = DateTime.now();
    if (mounted) {
      setState(() {
        if (initial) _routeLoading = true;
        _routeError = null;
      });
    }
    try {
      final route = await _router.getDrivingRoute(
        origin: origin,
        destination: widget.destination,
      );
      if (!mounted) return;
      setState(() {
        _route = route;
        _lastRouteOrigin = origin;
        _routeError = null;
      });
      if (_mapReady && !_followDriver) _fitRoute();
    } catch (error) {
      if (mounted) {
        setState(
          () => _routeError = 'Could not calculate the road route: $error',
        );
      }
    } finally {
      _routeRequestInProgress = false;
      if (mounted) setState(() => _routeLoading = false);
    }
  }

  Future<void> _refreshRouteFromGps() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (!mounted) return;
      final point = LatLng(position.latitude, position.longitude);
      setState(() {
        _driverPosition = point;
        _locationError = null;
      });
      await _loadRoute(point);
    } catch (error) {
      if (mounted) {
        setState(
          () => _locationError = 'Could not refresh GPS position: $error',
        );
      }
    }
  }

  void _fitRoute() {
    final route = _route;
    if (!_mapReady || route == null || route.points.isEmpty) return;
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: route.points,
        padding: const EdgeInsets.all(48),
        maxZoom: 16,
      ),
    );
  }

  void _toggleFollowDriver() {
    final position = _driverPosition;
    if (_followDriver) {
      setState(() => _followDriver = false);
      _fitRoute();
      return;
    }
    if (position == null) return;
    setState(() => _followDriver = true);
    if (_mapReady) _mapController.move(position, 16);
  }

  String _formatDistance(double meters) => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(1)} km'
      : '${meters.round()} m';

  String _formatDuration(double seconds) {
    final minutes = (seconds / 60).ceil();
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} h ${minutes % 60} min';
  }

  @override
  Widget build(BuildContext context) {
    final position = _driverPosition;
    final route = _route;
    return Scaffold(
      appBar: AppBar(
        title: Text('To ${widget.destinationLabel}'),
        actions: [
          IconButton(
            tooltip: 'Refresh route from current GPS',
            onPressed: _routeRequestInProgress ? null : _refreshRouteFromGps,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: widget.initialPosition,
                    initialZoom: 14,
                    onMapReady: () {
                      _mapReady = true;
                      _fitRoute();
                    },
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.quicklychat.driver_app',
                      errorTileCallback: (_, _, _) {
                        if (mounted && !_mapTilesUnavailable) {
                          setState(() => _mapTilesUnavailable = true);
                        }
                      },
                    ),
                    if (route != null)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: route.points,
                            strokeWidth: 6,
                            color: _green,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        if (position != null)
                          Marker(
                            point: position,
                            width: 44,
                            height: 44,
                            child: const Icon(
                              Icons.navigation,
                              color: Colors.blueAccent,
                              size: 34,
                            ),
                          ),
                        Marker(
                          point: widget.destination,
                          width: 48,
                          height: 48,
                          child: const Icon(
                            Icons.location_pin,
                            color: Color(0xFFFFB74D),
                            size: 44,
                          ),
                        ),
                      ],
                    ),
                    const RichAttributionWidget(
                      attributions: [
                        TextSourceAttribution('OpenStreetMap contributors'),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: Card(
                    color: const Color(0xE6111916),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.my_location,
                            color: _green,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  position == null
                                      ? 'Waiting for live GPS…'
                                      : 'GPS start: ${position.latitude.toStringAsFixed(5)}, ${position.longitude.toStringAsFixed(5)}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Destination: ${widget.destination.latitude.toStringAsFixed(5)}, ${widget.destination.longitude.toStringAsFixed(5)}',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 14,
                  bottom: 14,
                  child: FloatingActionButton.extended(
                    heroTag: 'driver-navigation-follow',
                    onPressed: _toggleFollowDriver,
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                    icon: Icon(
                      _followDriver ? Icons.map_outlined : Icons.my_location,
                    ),
                    label: Text(
                      _followDriver ? 'Route overview' : 'Follow driver',
                    ),
                  ),
                ),
                if (_mapTilesUnavailable)
                  const Positioned(
                    left: 12,
                    right: 12,
                    bottom: 76,
                    child: Card(
                      color: Color(0xE6111916),
                      child: Padding(
                        padding: EdgeInsets.all(10),
                        child: Text(
                          'OpenStreetMap tiles are unavailable. Check your internet connection.',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: 248,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              decoration: const BoxDecoration(
                color: Color(0xFF111916),
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.route, color: _green),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _routeLoading && route == null
                              ? 'Calculating road route…'
                              : route == null
                              ? 'Route unavailable'
                              : '${_formatDistance(route.distanceMeters)} · ${_formatDuration(route.durationSeconds)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      if (_routeLoading)
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _green,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Road route · OpenStreetMap · start point from live GPS',
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                  if (_routeError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _routeError!,
                        style: const TextStyle(
                          color: Colors.orangeAccent,
                          fontSize: 11,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (_locationError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _locationError!,
                        style: const TextStyle(
                          color: Colors.orangeAccent,
                          fontSize: 11,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const Divider(height: 16, color: Colors.white12),
                  Expanded(
                    child: route == null
                        ? Center(
                            child: TextButton.icon(
                              onPressed: _routeRequestInProgress
                                  ? null
                                  : _refreshRouteFromGps,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry route'),
                            ),
                          )
                        : route.instructions.isEmpty
                        ? const Center(
                            child: Text(
                              'Follow the highlighted road to the pin.',
                              style: TextStyle(color: Colors.white70),
                            ),
                          )
                        : ListView.separated(
                            itemCount: route.instructions.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1, color: Colors.white10),
                            itemBuilder: (context, index) {
                              final instruction = route.instructions[index];
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: _green.withValues(
                                    alpha: 0.18,
                                  ),
                                  child: Text(
                                    '${index + 1}',
                                    style: const TextStyle(
                                      color: _green,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  instruction.text,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                trailing: Text(
                                  _formatDistance(instruction.distanceMeters),
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
