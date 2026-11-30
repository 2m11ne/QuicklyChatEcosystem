import 'package:client_app/screens/login_screen.dart';
import 'package:client_app/screens/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const preferences = MethodChannel('plugins.flutter.io/shared_preferences');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(preferences, (call) async {
          switch (call.method) {
            case 'getAll':
              return <String, Object>{};
            case 'setString':
            case 'setInt':
            case 'setBool':
            case 'setDouble':
            case 'remove':
              return true;
            default:
              return null;
          }
        });
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-publishable-key',
    );
  });

  testWidgets('customer can switch between sign in and account creation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));

    expect(find.text('Sign in to order your favorite food'), findsOneWidget);
    expect(find.text('Full name'), findsNothing);

    await tester.tap(find.text('New here? Create an account'));
    await tester.pumpAndSettle();

    expect(find.text('Create an account to order food'), findsOneWidget);
    expect(find.text('Full name'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
  });

  testWidgets('switching account modes clears stale validation errors', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));

    await tester.tap(find.text('New here? Create an account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your name.'), findsOneWidget);
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Use at least 8 characters.'), findsOneWidget);

    final signInToggle = find.text('Already have an account? Sign in');
    await tester.ensureVisible(signInToggle);
    await tester.tap(signInToggle);
    await tester.pumpAndSettle();

    expect(find.text('Sign in to order your favorite food'), findsOneWidget);
    expect(find.text('Enter your name.'), findsNothing);
    expect(find.text('Enter a valid email address.'), findsNothing);
    expect(find.text('Use at least 8 characters.'), findsNothing);
  });

  testWidgets('customer splash opens its destination', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerSplashScreen(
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
}
