import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: 'https://prieftreyeexrzikgbrp.supabase.co',
    publishableKey: 'sb_publishable_0fvXej3XwSUIBR9vuVX7bQ_d7ej2HoM',
  );
  runApp(const QuicklyChatApp());
}

class QuicklyChatApp extends StatelessWidget {
  const QuicklyChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Quickly Chat',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A0F0D),
        fontFamily: 'Roboto',
      ),
      home: CustomerSplashScreen(
        destinationBuilder: (_) => const CustomerAuthGate(),
      ),
    );
  }
}

class CustomerAuthGate extends StatefulWidget {
  const CustomerAuthGate({super.key});

  @override
  State<CustomerAuthGate> createState() => _CustomerAuthGateState();
}

class _CustomerAuthGateState extends State<CustomerAuthGate> {
  final _client = Supabase.instance.client;
  late final StreamSubscription<AuthState> _authSubscription;
  String? _userId;
  bool _checkingRole = false;
  bool _isCustomer = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _userId = _client.auth.currentUser?.id;
    if (_userId != null) _verifyRole(_userId!);
    _authSubscription = _client.auth.onAuthStateChange.listen((authState) {
      final userId = authState.session?.user.id;
      if (userId == null) {
        if (mounted) {
          setState(() {
            _userId = null;
            _checkingRole = false;
            _isCustomer = false;
            _error = null;
          });
        }
      } else if (userId != _userId) {
        _verifyRole(userId);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_authSubscription.cancel());
    super.dispose();
  }

  Future<void> _verifyRole(String userId) async {
    setState(() {
      _userId = userId;
      _checkingRole = true;
      _error = null;
    });
    try {
      final profile = await _client
          .from('profiles')
          .select('role')
          .eq('id', userId)
          .maybeSingle();
      if (!mounted || _userId != userId) return;
      setState(() {
        _isCustomer = profile?['role'] == 'customer';
        _checkingRole = false;
        if (!_isCustomer) {
          _error = 'This account does not have customer access.';
        }
      });
    } catch (error) {
      if (!mounted || _userId != userId) return;
      setState(() {
        _isCustomer = false;
        _checkingRole = false;
        _error = 'Could not verify this account: $error';
      });
    }
  }

  Future<void> _signOut() async {
    try {
      await _client.auth.signOut();
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not sign out: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_userId == null) return const LoginScreen();
    if (_checkingRole) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF20A477)),
        ),
      );
    }
    if (_isCustomer) return const HomeScreen();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F0D),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_outline,
                color: Color(0xFF20A477),
                size: 44,
              ),
              const SizedBox(height: 16),
              Text(
                _error ?? 'Customer access is unavailable.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 16),
              TextButton(onPressed: _signOut, child: const Text('Sign out')),
            ],
          ),
        ),
      ),
    );
  }
}
