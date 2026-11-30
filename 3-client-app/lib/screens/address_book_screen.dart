import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _green = Color(0xFF20A477);

class AddressBookScreen extends StatefulWidget {
  const AddressBookScreen({super.key});

  @override
  State<AddressBookScreen> createState() => _AddressBookScreenState();
}

class _AddressBookScreenState extends State<AddressBookScreen> {
  final _supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _addresses = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAddresses());
  }

  Future<void> _loadAddresses() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Sign in again to manage saved addresses.';
        });
      }
      return;
    }
    try {
      final rows = await _supabase
          .from('customer_addresses')
          .select('id,label,address,latitude,longitude,created_at')
          .eq('customer_id', userId)
          .order('created_at', ascending: false);
      if (mounted) {
        setState(() {
          _addresses = List<Map<String, dynamic>>.from(rows);
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not load saved addresses: $error');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addAddress() async {
    final labelController = TextEditingController();
    final addressController = TextEditingController();
    final latitudeController = TextEditingController();
    final longitudeController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    Map<String, dynamic>? address;
    try {
      address = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Add saved address'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: labelController,
                    maxLength: 40,
                    decoration: const InputDecoration(
                      labelText: 'Label (Home, Work…)',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter a label.'
                        : null,
                  ),
                  TextFormField(
                    controller: addressController,
                    maxLength: 250,
                    decoration: const InputDecoration(
                      labelText: 'Street address',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter an address.'
                        : null,
                  ),
                  TextFormField(
                    controller: latitudeController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Latitude'),
                    validator: (value) {
                      final latitude = double.tryParse(value?.trim() ?? '');
                      return latitude == null || latitude < -90 || latitude > 90
                          ? 'Enter a latitude from -90 to 90.'
                          : null;
                    },
                  ),
                  TextFormField(
                    controller: longitudeController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Longitude'),
                    validator: (value) {
                      final longitude = double.tryParse(value?.trim() ?? '');
                      return longitude == null ||
                              longitude < -180 ||
                              longitude > 180
                          ? 'Enter a longitude from -180 to 180.'
                          : null;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                Navigator.pop(dialogContext, {
                  'label': labelController.text.trim(),
                  'address': addressController.text.trim(),
                  'latitude': double.parse(latitudeController.text.trim()),
                  'longitude': double.parse(longitudeController.text.trim()),
                });
              },
              child: const Text('Save address'),
            ),
          ],
        ),
      );
      if (address == null || !mounted) return;
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) throw StateError('Sign in again to save an address.');
      setState(() {
        _saving = true;
        _error = null;
      });
      await _supabase.from('customer_addresses').insert({
        'customer_id': userId,
        ...address,
      });
      await _loadAddresses();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not save address: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
      labelController.dispose();
      addressController.dispose();
      latitudeController.dispose();
      longitudeController.dispose();
    }
  }

  Future<void> _deleteAddress(Map<String, dynamic> address) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete saved address?'),
        content: Text('Remove "${address['label']}" from your address book?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;
    try {
      await _supabase
          .from('customer_addresses')
          .delete()
          .eq('id', '${address['id']}');
      await _loadAddresses();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not delete address: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Saved addresses'),
        backgroundColor: const Color(0xFF0A0F0D),
        actions: [
          IconButton(
            tooltip: 'Refresh addresses',
            onPressed: _loading ? null : () => unawaited(_loadAddresses()),
            icon: const Icon(Icons.refresh, color: _green),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: _green,
        onRefresh: _loadAddresses,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator(color: _green)),
              )
            else if (_addresses.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No saved addresses yet. Add one with its map coordinates to check out faster.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white60),
                ),
              )
            else
              ..._addresses.map(
                (address) => Card(
                  color: Colors.white.withValues(alpha: 0.05),
                  child: ListTile(
                    leading: const Icon(
                      Icons.location_on_outlined,
                      color: _green,
                    ),
                    title: Text('${address['label']}'),
                    subtitle: Text(
                      '${address['address']}\n${address['latitude']}, ${address['longitude']}',
                    ),
                    isThreeLine: true,
                    trailing: IconButton(
                      tooltip: 'Delete address',
                      onPressed: _saving
                          ? null
                          : () => unawaited(_deleteAddress(address)),
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _saving ? null : () => unawaited(_addAddress()),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(_saving ? 'Saving…' : 'Add address'),
              style: FilledButton.styleFrom(backgroundColor: _green),
            ),
          ],
        ),
      ),
    );
  }
}
