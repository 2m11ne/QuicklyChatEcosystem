import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:driver_app/driver_navigation_screen.dart';
import 'package:driver_app/driver_settings_screen.dart';
import 'package:driver_app/splash_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _green = Color(0xFF20A477);
const _background = Color(0xFF0A0F0D);
const _supabaseUrl = 'https://prieftreyeexrzikgbrp.supabase.co';
const _supabaseKey = 'sb_publishable_0fvXej3XwSUIBR9vuVX7bQ_d7ej2HoM';

InputDecoration _driverInput(String label, IconData icon) => InputDecoration(
  labelText: label,
  labelStyle: const TextStyle(color: Colors.white60),
  prefixIcon: Icon(icon, color: Colors.white54),
  filled: true,
  fillColor: Colors.black26,
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(15),
    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
  ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: _supabaseUrl, publishableKey: _supabaseKey);
  runApp(const QuicklyChatDriverApp());
}

class QuicklyChatDriverApp extends StatelessWidget {
  const QuicklyChatDriverApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Quickly Chat Driver',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _green,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: DriverSplashScreen(
        destinationBuilder: (_) => const DriverAuthGate(),
      ),
    );
  }
}

class DriverAuthGate extends StatelessWidget {
  const DriverAuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final client = Supabase.instance.client;
    return StreamBuilder<AuthState>(
      stream: client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final user = client.auth.currentUser;
        if (user == null) return const DriverLoginScreen();
        return FutureBuilder(
          future: client
              .from('profiles')
              .select('role')
              .eq('id', user.id)
              .maybeSingle(),
          builder: (context, profileSnapshot) {
            if (profileSnapshot.hasError) {
              return DriverAccessDeniedScreen(
                message:
                    'Could not verify driver access: ${profileSnapshot.error}',
              );
            }
            if (!profileSnapshot.hasData) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator(color: _green)),
              );
            }
            if (profileSnapshot.data?['role'] != 'driver') {
              return const DriverAccessDeniedScreen(
                message: 'This account does not have driver access.',
              );
            }
            return const DriverDashboardScreen();
          },
        );
      },
    );
  }
}

class DriverAccessDeniedScreen extends StatelessWidget {
  const DriverAccessDeniedScreen({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, color: _green, size: 44),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () async {
                  try {
                    await Supabase.instance.client.auth.signOut();
                  } catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not sign out: $error')),
                      );
                    }
                  }
                },
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DriverLoginScreen extends StatefulWidget {
  const DriverLoginScreen({super.key});

  @override
  State<DriverLoginScreen> createState() => _DriverLoginScreenState();
}

class _DriverLoginScreenState extends State<DriverLoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await Supabase.instance.client.auth.signInWithPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
      final user = response.user;
      if (user == null) throw const AuthException('Sign in failed.');
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      if (profile?['role'] != 'driver') {
        await Supabase.instance.client.auth.signOut();
        throw const AuthException(
          'This account is not a driver account. Ask an administrator to enable driver access.',
        );
      }
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not sign in: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 430),
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              boxShadow: [
                BoxShadow(
                  color: _green.withValues(alpha: 0.08),
                  blurRadius: 60,
                  spreadRadius: 12,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.delivery_dining, color: _green, size: 52),
                const SizedBox(height: 12),
                const Text(
                  'Quickly Chat',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 28,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Driver sign in',
                  style: TextStyle(color: Colors.white60),
                ),
                const SizedBox(height: 28),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(color: Colors.white),
                  decoration: _driverInput(
                    'Email address',
                    Icons.email_outlined,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _password,
                  obscureText: true,
                  onSubmitted: (_) => _signIn(),
                  style: const TextStyle(color: Colors.white),
                  decoration: _driverInput('Password', Icons.lock_outline),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _loading ? null : _signIn,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _green,
                      foregroundColor: Colors.white,
                    ),
                    child: _loading
                        ? const CircularProgressIndicator(color: Colors.white)
                        : const Text(
                            'Sign in',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Driver accounts are created by a platform administrator.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key});

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen>
    with WidgetsBindingObserver {
  final _client = Supabase.instance.client;
  bool _online = false;
  bool _loading = true;
  bool _mapTilesUnavailable = false;
  String? _error;
  List<Map<String, dynamic>> _availableOrders = [];
  List<Map<String, dynamic>> _activeOrders = [];
  Timer? _locationTimer;
  Timer? _ordersTimer;
  RealtimeChannel? _ordersChannel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadOrders();
    _loadOnlineStatus();
    _ordersTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(_loadOrders()),
    );
    _ordersChannel = _client
        .channel('driver-orders-${_client.auth.currentUser?.id}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          callback: (_) => unawaited(_loadOrders()),
        )
        .subscribe();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationTimer?.cancel();
    _ordersTimer?.cancel();
    final channel = _ordersChannel;
    if (channel != null) unawaited(_client.removeChannel(channel));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _online) {
      _startLocationUpdates();
      unawaited(_reportLocation());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _locationTimer?.cancel();
      _locationTimer = null;
    }
  }

  Future<void> _loadOnlineStatus() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final profile = await _client
          .from('profiles')
          .select('is_online')
          .eq('id', userId)
          .maybeSingle();
      if (mounted) setState(() => _online = profile?['is_online'] == true);
      if (_online) {
        _startLocationUpdates();
        unawaited(_reportLocation());
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not load driver profile: $error');
      }
    }
  }

  Future<void> _loadOrders() async {
    try {
      final results = await Future.wait([
        _client.rpc('get_driver_available_orders'),
        _client.rpc('get_driver_active_orders'),
      ]);
      if (!mounted) return;
      setState(() {
        _availableOrders = List<Map<String, dynamic>>.from(results[0] as List);
        _activeOrders = List<Map<String, dynamic>>.from(results[1] as List);
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load deliveries: $error';
        });
      }
    }
  }

  Future<void> _setOnline(bool value) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    if (value) {
      try {
        await _currentPosition();
      } catch (error) {
        if (mounted) _showMessage('$error');
        return;
      }
    }

    try {
      await _client.rpc('set_driver_online', params: {'p_is_online': value});
      if (!mounted) return;
      setState(() {
        _online = value;
        _error = null;
      });
      if (value) {
        _startLocationUpdates();
        await _reportLocation();
      } else {
        _locationTimer?.cancel();
        _locationTimer = null;
      }
    } catch (error) {
      if (mounted) _showMessage('Could not update online status: $error');
    }
  }

  void _startLocationUpdates() {
    _locationTimer?.cancel();
    _locationTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_reportLocation()),
    );
  }

  Future<Position> _currentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Turn on device location services to go online.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception('Allow location access to share your delivery position.');
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 20),
      ),
    );
  }

  Future<void> _reportLocation() async {
    if (!_online) return;
    try {
      final position = await _currentPosition();
      await _client.rpc(
        'update_driver_location',
        params: {
          'p_latitude': position.latitude,
          'p_longitude': position.longitude,
        },
      );
    } catch (error) {
      if (mounted) _showMessage('Location update failed: $error');
    }
  }

  Future<void> _claimOrder(String orderId) async {
    try {
      final claimed = await _client.rpc(
        'claim_ready_order',
        params: {'p_order_id': orderId},
      );
      if (claimed != true) {
        _showMessage('This delivery was already claimed by another driver.');
      } else {
        _showMessage('Delivery assigned to you.');
      }
      await _loadOrders();
    } catch (error) {
      if (mounted) _showMessage('Could not accept delivery: $error');
    }
  }

  Future<void> _advanceOrder(String orderId, String status) async {
    try {
      await _client.from('orders').update({'status': status}).eq('id', orderId);
      await _loadOrders();
    } catch (error) {
      if (mounted) _showMessage('Could not update delivery: $error');
    }
  }

  Future<void> _openNavigation(
    double latitude,
    double longitude, {
    required String destinationLabel,
  }) async {
    try {
      final position = await _currentPosition();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => DriverNavigationScreen(
            initialPosition: LatLng(position.latitude, position.longitude),
            destination: LatLng(latitude, longitude),
            destinationLabel: destinationLabel,
          ),
        ),
      );
    } catch (error) {
      if (mounted) _showMessage('Could not start in-app navigation: $error');
    }
  }

  Future<void> _signOut() async {
    try {
      await _client.rpc('set_driver_online', params: {'p_is_online': false});
      await _client.auth.signOut();
    } catch (error) {
      if (mounted) _showMessage('Could not sign out: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final user = _client.auth.currentUser;
    final name =
        user?.userMetadata?['full_name']?.toString() ??
        user?.email?.split('@').first ??
        'Driver';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Driver deliveries'),
        backgroundColor: _background,
        actions: [
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) =>
                    DriverSettingsScreen(driverName: name, email: user?.email),
              ),
            ),
            icon: const Icon(Icons.settings_outlined, color: _green),
          ),
          IconButton(
            tooltip: 'Refresh deliveries',
            onPressed: _loadOrders,
            icon: const Icon(Icons.refresh, color: _green),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: _signOut,
            icon: const Icon(Icons.logout, color: _green),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _green))
          : RefreshIndicator(
              color: _green,
              onRefresh: _loadOrders,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _onlineCard(name),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    _errorCard(_error!),
                  ],
                  const SizedBox(height: 22),
                  const Text(
                    'Your active deliveries',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  if (_activeOrders.isEmpty)
                    _emptyCard(
                      'No active deliveries. Accept a ready order below to get started.',
                    )
                  else
                    ..._activeOrders.map(_activeOrderCard),
                  const SizedBox(height: 22),
                  const Text(
                    'Ready for pickup',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  if (_availableOrders.isEmpty)
                    _emptyCard('There are no unassigned deliveries right now.')
                  else
                    ..._availableOrders.map(_availableOrderCard),
                  const SizedBox(height: 30),
                ],
              ),
            ),
    );
  }

  Widget _onlineCard(String name) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
    ),
    child: Row(
      children: [
        CircleAvatar(
          backgroundColor: _green.withValues(alpha: 0.18),
          child: const Icon(Icons.person, color: _green),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(
                _online ? 'Online · sharing location' : 'Offline',
                style: TextStyle(
                  color: _online ? _green : Colors.white54,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        Switch(value: _online, activeThumbColor: _green, onChanged: _setOnline),
      ],
    ),
  );

  Widget _availableOrderCard(Map<String, dynamic> order) {
    final lat = (order['restaurant_latitude'] as num).toDouble();
    final lng = (order['restaurant_longitude'] as num).toDouble();
    return _orderCard(
      title: '${order['restaurant_name']}',
      subtitle: '${order['restaurant_address']}',
      orderId: '${order['order_id']}',
      total: order['total_amount'],
      trailing: ElevatedButton(
        onPressed: _online ? () => _claimOrder('${order['order_id']}') : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: _green,
          foregroundColor: Colors.white,
        ),
        child: const Text('Accept delivery'),
      ),
      onNavigate: () =>
          _openNavigation(lat, lng, destinationLabel: 'Restaurant pickup'),
      targetLatitude: lat,
      targetLongitude: lng,
    );
  }

  Widget _activeOrderCard(Map<String, dynamic> order) {
    final isPickedUp = order['status'] == 'picked_up';
    final lat = isPickedUp
        ? (order['delivery_latitude'] as num).toDouble()
        : (order['restaurant_latitude'] as num).toDouble();
    final lng = isPickedUp
        ? (order['delivery_longitude'] as num).toDouble()
        : (order['restaurant_longitude'] as num).toDouble();
    final items = List<Map<String, dynamic>>.from(order['items'] as List);
    return _orderCard(
      title: isPickedUp ? 'Deliver to customer' : '${order['restaurant_name']}',
      subtitle: isPickedUp
          ? '${order['delivery_address']}'
          : '${order['restaurant_address']}',
      orderId: '${order['order_id']}',
      total: order['total_amount'],
      items: items,
      trailing: ElevatedButton(
        onPressed: () => _advanceOrder(
          '${order['order_id']}',
          isPickedUp ? 'delivered' : 'picked_up',
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: _green,
          foregroundColor: Colors.white,
        ),
        child: Text(isPickedUp ? 'Mark delivered' : 'Confirm pickup'),
      ),
      onNavigate: () => _openNavigation(
        lat,
        lng,
        destinationLabel: isPickedUp
            ? 'Customer delivery'
            : 'Restaurant pickup',
      ),
      targetLatitude: lat,
      targetLongitude: lng,
    );
  }

  Widget _orderCard({
    required String title,
    required String subtitle,
    required String orderId,
    required dynamic total,
    required Widget trailing,
    required VoidCallback onNavigate,
    required double targetLatitude,
    required double targetLongitude,
    List<Map<String, dynamic>> items = const [],
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
          ),
          const SizedBox(height: 5),
          Text(
            subtitle,
            style: const TextStyle(color: Colors.white60, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Text(
            'Order #${orderId.substring(0, 8)} · TND ${(total as num).toDouble().toStringAsFixed(2)}',
            style: const TextStyle(color: _green, fontWeight: FontWeight.w600),
          ),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                '${item['quantity']} × ${item['name']}',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          const SizedBox(height: 14),
          SizedBox(
            height: 175,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                children: [
                  FlutterMap(
                    options: MapOptions(
                      initialCenter: LatLng(targetLatitude, targetLongitude),
                      initialZoom: 14,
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
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: LatLng(targetLatitude, targetLongitude),
                            width: 42,
                            height: 42,
                            child: const Icon(
                              Icons.location_pin,
                              color: _green,
                              size: 42,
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
                  if (_mapTilesUnavailable)
                    const Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(0xDD111916),
                          borderRadius: BorderRadius.all(Radius.circular(10)),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: Text(
                            'Map tiles could not load. Check internet access and try again.',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onNavigate,
              icon: const Icon(Icons.navigation, color: _green),
              label: const Text(
                'Navigate in app',
                style: TextStyle(color: _green),
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(width: double.infinity, child: trailing),
        ],
      ),
    );
  }

  Widget _emptyCard(String text) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
    ),
    child: Text(text, style: const TextStyle(color: Colors.white54)),
  );

  Widget _errorCard(String text) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.red.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.redAccent.withValues(alpha: 0.3)),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.redAccent, fontSize: 12),
    ),
  );
}
