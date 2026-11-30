import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/product_pricing.dart';

const _green = Color(0xFF20A477);
const _initialMapCenter = LatLng(36.8065, 10.1815);

class CartScreen extends StatefulWidget {
  final Map<String, int> cart;
  final List<Map<String, dynamic>> products;
  final int addressBookRevision;
  final ValueChanged<Map<String, int>> onCartChanged;
  final VoidCallback onOrderPlaced;

  const CartScreen({
    super.key,
    required this.cart,
    required this.products,
    required this.addressBookRevision,
    required this.onCartChanged,
    required this.onOrderPlaced,
  });

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final _supabase = Supabase.instance.client;
  final _addressController = TextEditingController();
  final _addressLabelController = TextEditingController(text: 'Home');
  final _latitudeController = TextEditingController();
  final _longitudeController = TextEditingController();
  bool _isPlacingOrder = false;
  bool _isLocating = false;
  bool _mapTilesUnavailable = false;
  bool _saveAddressToBook = false;
  int _mapRevision = 0;
  String? _errorMessage;
  String? _addressBookError;
  String? _selectedSavedAddressId;
  List<Map<String, dynamic>> _savedAddresses = [];
  double _deliveryFee = 2;
  bool _loadingFee = true;

  @override
  void initState() {
    super.initState();
    _loadDeliveryFee();
    _loadSavedAddresses();
  }

  @override
  void didUpdateWidget(covariant CartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.addressBookRevision != widget.addressBookRevision) {
      _loadSavedAddresses();
    }
  }

  @override
  void dispose() {
    _addressController.dispose();
    _addressLabelController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedAddresses() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final rows = await _supabase
          .from('customer_addresses')
          .select('id,label,address,latitude,longitude')
          .eq('customer_id', userId)
          .order('created_at', ascending: false);
      if (mounted) {
        setState(() {
          _savedAddresses = List<Map<String, dynamic>>.from(rows);
          _addressBookError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _addressBookError = 'Saved addresses are unavailable: $error',
        );
      }
    }
  }

  void _selectSavedAddress(String? id) {
    final address = _savedAddresses.firstWhere(
      (row) => row['id'] == id,
      orElse: () => <String, dynamic>{},
    );
    setState(() {
      _selectedSavedAddressId = id;
      if (address.isNotEmpty) {
        _addressController.text = '${address['address']}';
        _latitudeController.text = '${address['latitude']}';
        _longitudeController.text = '${address['longitude']}';
        _addressLabelController.text = '${address['label']}';
        _mapRevision++;
      } else {
        _addressController.clear();
        _latitudeController.clear();
        _longitudeController.clear();
        _addressLabelController.text = 'Home';
      }
    });
  }

  Future<void> _loadDeliveryFee() async {
    try {
      final fee = await _supabase.rpc('get_public_delivery_fee');
      if (mounted) setState(() => _deliveryFee = (fee as num).toDouble());
    } catch (error) {
      if (mounted) {
        setState(() {
          _loadingFee = false;
          _errorMessage = 'Could not load delivery charges: $error';
        });
      }
      return;
    }
    if (mounted) setState(() => _loadingFee = false);
  }

  Map<String, dynamic>? _product(String id) {
    for (final product in widget.products) {
      if (product['id'] == id) return product;
    }
    return null;
  }

  double get _subtotal {
    var total = 0.0;
    for (final entry in widget.cart.entries) {
      final product = _product(entry.key);
      if (product != null) {
        total += productCurrentPrice(product) * entry.value;
      }
    }
    return total;
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _isLocating = true;
      _errorMessage = null;
    });
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw Exception('Turn on device location services and try again.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied) {
        throw Exception('Location permission was denied.');
      }
      if (permission == LocationPermission.deniedForever) {
        throw Exception('Allow location access in your device settings.');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (!mounted) return;
      setState(() {
        _selectedSavedAddressId = null;
        _mapRevision++;
        _latitudeController.text = position.latitude.toStringAsFixed(6);
        _longitudeController.text = position.longitude.toStringAsFixed(6);
      });
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not get your location: $error');
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  Future<void> _placeOrder() async {
    if (widget.cart.isEmpty) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      setState(
        () => _errorMessage = 'Sign in again before placing your order.',
      );
      return;
    }
    final address = _addressController.text.trim();
    final latitude = double.tryParse(_latitudeController.text.trim());
    final longitude = double.tryParse(_longitudeController.text.trim());
    if (address.isEmpty) {
      setState(() => _errorMessage = 'Enter your delivery address.');
      return;
    }
    if (latitude == null ||
        longitude == null ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      setState(
        () => _errorMessage = 'Choose a valid delivery point on the map or use your current location.',
      );
      return;
    }

    final selectedProducts = widget.cart.keys.map(_product).toList();
    if (selectedProducts.any((product) => product == null)) {
      setState(
        () => _errorMessage = 'A menu item is no longer available. Refresh your menu and try again.',
      );
      return;
    }
    final restaurantIds = selectedProducts
        .map((product) => product!['restaurant_id'])
        .toSet();
    if (restaurantIds.length != 1) {
      setState(
        () =>
            _errorMessage = 'Your cart must contain items from one restaurant.',
      );
      return;
    }

    setState(() {
      _isPlacingOrder = true;
      _errorMessage = null;
    });
    try {
      await _supabase.rpc(
        'place_order',
        params: {
          'p_restaurant_id': restaurantIds.single,
          'p_items': widget.cart.entries
              .map(
                (entry) => {'product_id': entry.key, 'quantity': entry.value},
              )
              .toList(),
          'p_delivery_address': address,
          'p_delivery_latitude': latitude,
          'p_delivery_longitude': longitude,
        },
      );
      if (!mounted) return;
      String? addressSaveError;
      if (_saveAddressToBook && _selectedSavedAddressId == null) {
        try {
          await _supabase.from('customer_addresses').insert({
            'customer_id': user.id,
            'label': _addressLabelController.text.trim().isEmpty
                ? 'Saved address'
                : _addressLabelController.text.trim(),
            'address': address,
            'latitude': latitude,
            'longitude': longitude,
          });
          await _loadSavedAddresses();
        } catch (error) {
          addressSaveError = '$error';
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            addressSaveError == null
                ? 'Order placed! You can follow its progress in My Orders.'
                : 'Order placed, but the address could not be saved: $addressSaveError',
          ),
          backgroundColor: addressSaveError == null
              ? _green
              : Colors.orange.shade800,
        ),
      );
      widget.onOrderPlaced();
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not place order: $error');
      }
    } finally {
      if (mounted) setState(() => _isPlacingOrder = false);
    }
  }

  void _updateQuantity(String productId, int quantity) {
    final updated = Map<String, int>.of(widget.cart);
    if (quantity <= 0) {
      updated.remove(productId);
    } else {
      updated[productId] = quantity;
    }
    widget.onCartChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cart.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.shopping_bag_outlined,
                size: 52,
                color: Colors.white38,
              ),
              SizedBox(height: 12),
              Text(
                'Your cart is empty',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 6),
              Text(
                'Add items from a restaurant to get started.',
                style: TextStyle(color: Colors.white54),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final firstProduct = _product(widget.cart.keys.first);
    final restaurantId = firstProduct?['restaurant_id'];
    final restaurant = firstProduct?['restaurants'];
    final restaurantName = restaurant is Map
        ? '${restaurant['name'] ?? 'Restaurant'}'
        : 'Restaurant';
    final selectedLatitude = double.tryParse(_latitudeController.text);
    final selectedLongitude = double.tryParse(_longitudeController.text);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          restaurantName,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'A single order can include items from one restaurant.',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
        const SizedBox(height: 14),
        ...widget.cart.entries.map((entry) {
          final product = _product(entry.key);
          if (product == null) return const SizedBox.shrink();
          final originalPrice = (product['price'] as num).toDouble();
          final price = productCurrentPrice(product);
          final hasDiscount = isProductDiscountActive(product);
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${product['name']}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (hasDiscount) ...[
                            Text(
                              'TND ${(originalPrice * entry.value).toStringAsFixed(2)}',
                              style: const TextStyle(
                                color: Colors.white38,
                                decoration: TextDecoration.lineThrough,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            'TND ${(price * entry.value).toStringAsFixed(2)}',
                            style: const TextStyle(
                              color: _green,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      if (hasDiscount)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${(product['discount_percent'] as num).toInt()}% off today',
                            style: const TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => _updateQuantity(entry.key, entry.value - 1),
                  icon: const Icon(
                    Icons.remove_circle_outline,
                    color: Colors.white70,
                  ),
                ),
                Text(
                  '${entry.value}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  onPressed: () => _updateQuantity(entry.key, entry.value + 1),
                  icon: const Icon(Icons.add_circle_outline, color: _green),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 12),
        if (_savedAddresses.isNotEmpty) ...[
          DropdownButtonFormField<String?>(
            initialValue: _selectedSavedAddressId,
            isExpanded: true,
            dropdownColor: const Color(0xFF111916),
            decoration: InputDecoration(
              labelText: 'Use a saved address',
              labelStyle: const TextStyle(color: Colors.white60),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  'Enter a new address',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ..._savedAddresses.map(
                (address) => DropdownMenuItem<String?>(
                  value: '${address['id']}',
                  child: Text(
                    '${address['label']} · ${address['address']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            onChanged: _selectSavedAddress,
          ),
          const SizedBox(height: 10),
        ],
        if (_addressBookError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _addressBookError!,
              style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
            ),
          ),
        _textField(
          controller: _addressController,
          label: 'Delivery address',
          hint: 'Street, building, apartment, city',
          icon: Icons.location_on_outlined,
          maxLines: 2,
          onChanged: (_) => setState(() => _selectedSavedAddressId = null),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _textField(
                controller: _latitudeController,
                label: 'Latitude',
                hint: '36.8065',
                icon: Icons.map_outlined,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                onChanged: (_) =>
                    setState(() => _selectedSavedAddressId = null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _textField(
                controller: _longitudeController,
                label: 'Longitude',
                hint: '10.1815',
                icon: Icons.map_outlined,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                onChanged: (_) =>
                    setState(() => _selectedSavedAddressId = null),
              ),
            ),
          ],
        ),
        if (_selectedSavedAddressId == null) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _saveAddressToBook,
            activeColor: _green,
            title: const Text(
              'Save this address for next time',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            onChanged: (value) =>
                setState(() => _saveAddressToBook = value ?? false),
          ),
          if (_saveAddressToBook)
            _textField(
              controller: _addressLabelController,
              label: 'Address label',
              hint: 'Home, Work…',
              icon: Icons.bookmark_outline,
            ),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _isLocating ? null : _useCurrentLocation,
          icon: _isLocating
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _green,
                  ),
                )
              : const Icon(Icons.my_location, color: _green),
          label: Text(
            _isLocating ? 'Getting location…' : 'Use current location',
            style: const TextStyle(color: _green),
          ),
        ),
        OutlinedButton.icon(
          onPressed: selectedLatitude == null || selectedLongitude == null
              ? null
              : () => setState(() => _mapRevision++),
          icon: const Icon(Icons.center_focus_strong, color: _green),
          label: const Text(
            'Center map on selected pin',
            style: TextStyle(color: _green),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 210,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              children: [
                FlutterMap(
                  key: ValueKey(_mapRevision),
                  options: MapOptions(
                    initialCenter:
                        selectedLatitude != null && selectedLongitude != null
                        ? LatLng(selectedLatitude, selectedLongitude)
                        : _initialMapCenter,
                    initialZoom:
                        selectedLatitude != null && selectedLongitude != null
                        ? 15
                        : 11,
                    onTap: (_, point) {
                      setState(() {
                        _selectedSavedAddressId = null;
                        _latitudeController.text = point.latitude
                            .toStringAsFixed(6);
                        _longitudeController.text = point.longitude
                            .toStringAsFixed(6);
                      });
                    },
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.quicklychat.client_app',
                      errorTileCallback: (_, _, _) {
                        if (mounted && !_mapTilesUnavailable) {
                          setState(() => _mapTilesUnavailable = true);
                        }
                      },
                    ),
                    if (selectedLatitude != null && selectedLongitude != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: LatLng(selectedLatitude, selectedLongitude),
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
                          'Map tiles are unavailable. You can still enter coordinates or use your current location.',
                          style: TextStyle(color: Colors.white70, fontSize: 11),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text(
            'Tap the map to set your delivery pin.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(
            _errorMessage!,
            style: const TextStyle(color: Colors.redAccent),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 18),
        _totalRow('Subtotal', _subtotal),
        const SizedBox(height: 8),
        _totalRow('Delivery fee', _deliveryFee),
        const Divider(height: 24, color: Colors.white24),
        _totalRow('Total', _subtotal + _deliveryFee, emphasized: true),
        const SizedBox(height: 18),
        SizedBox(
          height: 54,
          child: ElevatedButton(
            onPressed: _isPlacingOrder || _loadingFee || restaurantId == null
                ? null
                : _placeOrder,
            style: ElevatedButton.styleFrom(
              backgroundColor: _green,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: _isPlacingOrder
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                : const Text(
                    'Place order',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _textField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    int maxLines = 1,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: keyboardType,
      maxLines: maxLines,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Colors.white60),
        hintStyle: const TextStyle(color: Colors.white30),
        prefixIcon: Icon(icon, color: _green),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
      ),
    );
  }

  Widget _totalRow(String label, double value, {bool emphasized = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: emphasized ? Colors.white : Colors.white60,
            fontWeight: emphasized ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        Text(
          'TND ${value.toStringAsFixed(2)}',
          style: TextStyle(
            color: emphasized ? _green : Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: emphasized ? 18 : 14,
          ),
        ),
      ],
    );
  }
}
