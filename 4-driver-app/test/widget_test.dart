import 'package:driver_app/main.dart';
import 'package:driver_app/driver_settings_screen.dart';
import 'package:driver_app/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('driver sign in screen shows required credentials', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: DriverLoginScreen()));

    expect(find.text('Driver sign in'), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('driver splash opens its destination', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DriverSplashScreen(
          destinationBuilder: (_) => const Scaffold(body: Text('Ready')),
        ),
      ),
    );

    expect(find.byType(Image), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 3900));
    expect(find.byType(Image), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('driver settings show profile and location controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DriverSettingsScreen(
          driverName: 'Test Driver',
          email: 'driver@example.com',
        ),
      ),
    );

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Test Driver'), findsOneWidget);
    expect(find.text('driver@example.com'), findsOneWidget);
    expect(find.text('App location permission'), findsOneWidget);
    expect(find.text('Device location services'), findsOneWidget);
  });
}
