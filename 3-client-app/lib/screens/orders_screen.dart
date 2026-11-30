import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _green = Color(0xFF20A477);

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, required this.onReorder});

  final ValueChanged<Map<String, dynamic>> onReorder;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  final _supabase = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _ordersFuture;
  RealtimeChannel? _ordersChannel;
  RealtimeChannel? _locationChannel;
  Timer? _locationTimer;
  bool _submittingIssue = false;
  bool _driverMapTilesUnavailable = false;

  @override
  void initState() {
    super.initState();
    _ordersFuture = _loadOrders();
    final userId = _supabase.auth.currentUser?.id;
    if (userId != null) {
      _ordersChannel = _supabase
          .channel('customer-orders-$userId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'orders',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'customer_id',
              value: userId,
            ),
            callback: (_) {
              if (mounted) unawaited(_refresh());
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'support_tickets',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'customer_id',
              value: userId,
            ),
            callback: (_) {
              if (mounted) unawaited(_refresh());
            },
          )
          .subscribe();
      _locationChannel = _supabase
          .channel('customer-driver-locations-$userId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'driver_locations',
            callback: (_) {
              if (mounted) unawaited(_refresh());
            },
          )
          .subscribe();
      _locationTimer = Timer.periodic(
        const Duration(seconds: 25),
        (_) => unawaited(_refresh()),
      );
    }
  }

  @override
  void dispose() {
    final channel = _ordersChannel;
    if (channel != null) unawaited(_supabase.removeChannel(channel));
    final locationChannel = _locationChannel;
    if (locationChannel != null) {
      unawaited(_supabase.removeChannel(locationChannel));
    }
    _locationTimer?.cancel();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadOrders() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return [];
    final data = await _supabase
        .from('orders')
        .select(
          'id,status,total_amount,delivery_fee,delivery_address,created_at,estimated_prep_minutes,restaurants(name),order_items(id,product_id,product_name,quantity,unit_price),driver:profiles!orders_driver_id_fkey(full_name),support_tickets(id,subject,status,admin_response,created_at)',
        )
        .eq('customer_id', user.id)
        .order('created_at', ascending: false)
        .limit(50);
    final orders = List<Map<String, dynamic>>.from(data);
    for (final order in orders) {
      if (order['status'] != 'picked_up') continue;
      final location = await _supabase.rpc(
        'get_customer_order_driver_location',
        params: {'p_order_id': order['id']},
      );
      if (location is List && location.isNotEmpty) {
        order['driver_location'] = Map<String, dynamic>.from(location.first);
      }
    }
    return orders;
  }

  Future<void> _refresh() async {
    final future = _loadOrders();
    setState(() {
      _ordersFuture = future;
    });
    await future;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _ordersFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Could not load your orders.',
                    style: TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${snapshot.error}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_refresh()),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: _green));
        }
        final orders = snapshot.data!;
        if (orders.isEmpty) {
          return RefreshIndicator(
            color: _green,
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(
                  height: 320,
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 50,
                            color: Colors.white38,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'No orders yet',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Your order history and delivery progress will appear here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white54),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          color: _green,
          onRefresh: _refresh,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: orders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) => _orderCard(orders[index]),
          ),
        );
      },
    );
  }

  Widget _orderCard(Map<String, dynamic> order) {
    final restaurant = order['restaurants'];
    final restaurantName = restaurant is Map
        ? '${restaurant['name'] ?? 'Restaurant'}'
        : 'Restaurant';
    final driver = order['driver'];
    final driverName = driver is Map ? driver['full_name']?.toString() : null;
    final items = List<Map<String, dynamic>>.from(
      order['order_items'] ?? const [],
    );
    final status = '${order['status'] ?? ''}';
    final tickets = List<Map<String, dynamic>>.from(
      order['support_tickets'] ?? const [],
    );
    final driverLocation = order['driver_location'];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      restaurantName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Order #${'${order['id']}'.substring(0, 8)} · ${_formatDate(order['created_at'])}',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _statusColor(status).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  status.replaceAll('_', ' ').toUpperCase(),
                  style: TextStyle(
                    color: _statusColor(status),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (status == 'cancelled')
            const Text(
              'This order was cancelled.',
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.w600,
              ),
            )
          else
            _orderProgress(status),
          if (order['estimated_prep_minutes'] is num &&
              (order['estimated_prep_minutes'] as num) > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Restaurant prep estimate: about ${order['estimated_prep_minutes']} minutes',
              style: const TextStyle(color: Color(0xFF8DE0BC), fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${item['quantity']} × ${_productName(item)}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Text(
                    'TND ${((item['unit_price'] as num).toDouble() * (item['quantity'] as num).toInt()).toStringAsFixed(2)}',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            ),
          const Divider(height: 24, color: Colors.white24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                'TND ${(order['total_amount'] as num).toDouble().toStringAsFixed(2)}',
                style: const TextStyle(
                  color: _green,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Delivering to: ${order['delivery_address']}',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          if (driverName != null && driverName.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Driver: $driverName',
              style: const TextStyle(color: Color(0xFF8DE0BC), fontSize: 12),
            ),
          ],
          if (driverLocation is Map) ...[
            const SizedBox(height: 12),
            _driverLocationCard(driverLocation),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => widget.onReorder(order),
            icon: const Icon(Icons.replay, color: _green),
            label: const Text(
              'Reorder available items',
              style: TextStyle(color: _green),
            ),
          ),
          if (tickets.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final ticket in tickets)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ticket['subject']} · ${'${ticket['status'] ?? 'open'}'.replaceAll('_', ' ').toUpperCase()}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                    if ('${ticket['admin_response'] ?? ''}'.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Support: ${ticket['admin_response']}',
                        style: const TextStyle(
                          color: Color(0xFF8DE0BC),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
          TextButton.icon(
            onPressed: () => unawaited(_reportIssue('${order['id']}')),
            icon: const Icon(Icons.support_agent, size: 18),
            label: const Text('Report an order issue'),
          ),
        ],
      ),
    );
  }

  Widget _driverLocationCard(Map<dynamic, dynamic> location) {
    final latitude = (location['latitude'] as num).toDouble();
    final longitude = (location['longitude'] as num).toDouble();
    final updatedAt = DateTime.tryParse('${location['updated_at']}')?.toLocal();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          updatedAt == null
              ? 'Driver live location'
              : 'Driver location · updated ${_formatTime(updatedAt)}',
          style: const TextStyle(color: Color(0xFF8DE0BC), fontSize: 12),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 170,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              children: [
                FlutterMap(
                  options: MapOptions(
                    initialCenter: LatLng(latitude, longitude),
                    initialZoom: 14,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.quicklychat.client_app',
                      errorTileCallback: (_, _, _) {
                        if (mounted && !_driverMapTilesUnavailable) {
                          setState(() => _driverMapTilesUnavailable = true);
                        }
                      },
                    ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: LatLng(latitude, longitude),
                          width: 42,
                          height: 42,
                          child: const Icon(
                            Icons.delivery_dining,
                            color: _green,
                            size: 38,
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
                if (_driverMapTilesUnavailable)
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
                          'Map tiles are unavailable. Location updates are still active.',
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
      ],
    );
  }

  Widget _orderProgress(String status) {
    const steps = [
      'pending',
      'accepted',
      'preparing',
      'ready_for_pickup',
      'picked_up',
      'delivered',
    ];
    final currentStep = steps.indexOf(status);
    final progress = currentStep < 0 ? 0.0 : (currentStep + 1) / steps.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: progress,
          minHeight: 5,
          backgroundColor: Colors.white12,
          color: _statusColor(status),
          borderRadius: BorderRadius.circular(8),
        ),
        const SizedBox(height: 6),
        Text(
          currentStep < 0
              ? status.replaceAll('_', ' ').toUpperCase()
              : 'Delivery progress · ${status.replaceAll('_', ' ').toUpperCase()}',
          style: TextStyle(
            color: _statusColor(status),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Future<void> _reportIssue(String orderId) async {
    final subjectController = TextEditingController();
    final messageController = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Report an order issue'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: subjectController,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Subject'),
                ),
                TextField(
                  controller: messageController,
                  maxLength: 2000,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'What went wrong?',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _submittingIssue
                  ? null
                  : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: _submittingIssue
                  ? null
                  : () async {
                      final subject = subjectController.text.trim();
                      final message = messageController.text.trim();
                      if (subject.length < 3 || message.length < 5) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Enter a subject and describe the issue.',
                            ),
                          ),
                        );
                        return;
                      }
                      final customerId = _supabase.auth.currentUser?.id;
                      if (customerId == null) return;
                      setState(() => _submittingIssue = true);
                      try {
                        await _supabase.from('support_tickets').insert({
                          'order_id': orderId,
                          'customer_id': customerId,
                          'subject': subject,
                          'message': message,
                        });
                        if (!mounted || !dialogContext.mounted) return;
                        Navigator.pop(dialogContext);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Your issue was sent to platform support.',
                            ),
                          ),
                        );
                        await _refresh();
                      } catch (error) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Could not send issue report: $error',
                              ),
                            ),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _submittingIssue = false);
                      }
                    },
              child: _submittingIssue
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Send report'),
            ),
          ],
        ),
      );
    } finally {
      subjectController.dispose();
      messageController.dispose();
      if (mounted && _submittingIssue) {
        setState(() => _submittingIssue = false);
      }
    }
  }

  String _productName(Map<String, dynamic> item) {
    final savedName = item['product_name']?.toString();
    if (savedName != null && savedName.isNotEmpty) return savedName;
    final product = item['products'];
    return product is Map ? '${product['name'] ?? 'Menu item'}' : 'Menu item';
  }

  String _formatDate(dynamic value) {
    final date = DateTime.tryParse('$value')?.toLocal();
    if (date == null) return '';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  String _formatTime(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  Color _statusColor(String status) => switch (status) {
    'delivered' => _green,
    'cancelled' => Colors.redAccent,
    'ready_for_pickup' || 'picked_up' => Colors.amber,
    _ => Colors.lightBlueAccent,
  };
}
