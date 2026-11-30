import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

const _settingsGreen = Color(0xFF20A477);

class DriverSettingsScreen extends StatelessWidget {
  const DriverSettingsScreen({
    super.key,
    required this.driverName,
    required this.email,
  });

  final String driverName;
  final String? email;

  Future<void> _openSettings(
    BuildContext context,
    Future<bool> Function() openSettings,
  ) async {
    try {
      final opened = await openSettings();
      if (!context.mounted || opened) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open device settings.')),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open device settings: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: const Color(0xFF0A0F0D),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Colors.white.withValues(alpha: 0.05),
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0x3320A477),
                child: Icon(Icons.person_outline, color: _settingsGreen),
              ),
              title: Text(driverName),
              subtitle: Text(email ?? 'Driver account'),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 24, 8, 8),
            child: Text(
              'LOCATION',
              style: TextStyle(
                color: _settingsGreen,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.4,
              ),
            ),
          ),
          Card(
            color: Colors.white.withValues(alpha: 0.05),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.location_on_outlined,
                    color: _settingsGreen,
                  ),
                  title: const Text('App location permission'),
                  subtitle: const Text(
                    'Needed to share your position while you are online.',
                  ),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => unawaited(
                    _openSettings(context, Geolocator.openAppSettings),
                  ),
                ),
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading: const Icon(Icons.my_location, color: _settingsGreen),
                  title: const Text('Device location services'),
                  subtitle: const Text('Turn device location on or off.'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => unawaited(
                    _openSettings(context, Geolocator.openLocationSettings),
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 24, 8, 8),
            child: Text(
              'ABOUT',
              style: TextStyle(
                color: _settingsGreen,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.4,
              ),
            ),
          ),
          Card(
            color: Colors.white.withValues(alpha: 0.05),
            child: const ListTile(
              leading: Icon(Icons.delivery_dining, color: _settingsGreen),
              title: Text('Quickly Chat Driver'),
              subtitle: Text('Location is shared only while you are online.'),
            ),
          ),
        ],
      ),
    );
  }
}
