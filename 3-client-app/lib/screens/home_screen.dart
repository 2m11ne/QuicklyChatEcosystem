import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'address_book_screen.dart';
import 'cart_screen.dart';
import 'orders_screen.dart';
import '../utils/product_pricing.dart';

const _green = Color(0xFF20A477);
const _background = Color(0xFF0A0F0D);

class ProductRatingSummary {
  const ProductRatingSummary({
    required this.average,
    required this.count,
    required this.myRating,
  });

  final double average;
  final int count;
  final int myRating;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  final _searchController = TextEditingController();
  final Map<String, int> _cart = {};
  final Map<String, ProductRatingSummary> _ratingSummaries = {};
  late Future<List<Map<String, dynamic>>> _productsFuture;
  late final AnimationController _brandAnimation;
  String _search = '';
  String? _selectedCategory;
  int _tab = 0;
  bool _showFavoritesOnly = false;
  String? _favoriteError;
  String? _ratingError;
  int _addressBookRevision = 0;
  final Set<String> _favoriteProductIds = {};
  RealtimeChannel? _catalogChannel;

  @override
  void initState() {
    super.initState();
    _brandAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);
    _productsFuture = _fetchProducts();
    unawaited(_loadFavorites());
    _catalogChannel = _supabase
        .channel('customer-catalog')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'products',
          callback: (_) => unawaited(_refreshProducts()),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'food_categories',
          callback: (_) => unawaited(_refreshProducts()),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'restaurants',
          callback: (_) => unawaited(_refreshProducts()),
        )
        .subscribe();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _brandAnimation.dispose();
    final channel = _catalogChannel;
    if (channel != null) unawaited(_supabase.removeChannel(channel));
    super.dispose();
  }

  Future<void> _refreshProducts() async {
    final future = _fetchProducts();
    if (mounted) {
      setState(() {
        _productsFuture = future;
      });
    }
    await future;
  }

  Future<List<Map<String, dynamic>>> _fetchProducts() async {
    final data = await _supabase
        .from('products')
        .select(
          'id,restaurant_id,category_id,name,description,price,image_url,image_credit,image_source_url,image_license,image_license_url,dietary_tags,allergens,is_available,discount_percent,discount_starts_at,discount_ends_at,restaurants(name),food_categories(name)',
        )
        .eq('is_available', true)
        .order('created_at', ascending: false);
    final products = List<Map<String, dynamic>>.from(data);
    await _refreshRatingSummaries(products);
    return products;
  }

  Future<void> _refreshRatingSummaries(
    List<Map<String, dynamic>> products,
  ) async {
    final productIds = products
        .map((product) => product['id'])
        .whereType<String>()
        .toList();
    if (productIds.isEmpty) {
      if (mounted) {
        setState(() {
          _ratingSummaries.clear();
          _ratingError = null;
        });
      }
      return;
    }

    try {
      final result = await _supabase.rpc(
        'get_product_rating_summaries',
        params: {'p_product_ids': productIds},
      );
      final summaries = <String, ProductRatingSummary>{
        for (final row in List<Map<String, dynamic>>.from(result as List))
          '${row['product_id']}': ProductRatingSummary(
            average: (row['average_rating'] as num).toDouble(),
            count: (row['review_count'] as num).toInt(),
            myRating: (row['my_rating'] as num?)?.toInt() ?? 0,
          ),
      };
      if (!mounted) return;
      setState(() {
        _ratingSummaries
          ..clear()
          ..addAll(summaries);
        _ratingError = null;
      });
    } on PostgrestException catch (error) {
      if (!mounted) return;
      setState(() {
        _ratingSummaries.clear();
        _ratingError =
            'Ratings are unavailable. Apply database/menu_discounts.sql in Supabase. ${error.message}';
      });
    }
  }

  Future<void> _rateProduct(Map<String, dynamic> product) async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to rate menu items.')),
      );
      return;
    }
    final productId = '${product['id']}';
    final summary = _ratingSummaries[productId];
    final selectedRating = await showDialog<int>(
      context: context,
      builder: (context) {
        var draftRating = summary?.myRating ?? 0;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: const Color(0xFF15201B),
            title: Text(
              'Rate ${product['name']}',
              style: const TextStyle(color: Colors.white),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Your rating helps other customers choose.',
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(
                    5,
                    (index) => IconButton(
                      tooltip: '${index + 1} stars',
                      onPressed: () =>
                          setDialogState(() => draftRating = index + 1),
                      icon: Icon(
                        index < draftRating ? Icons.star : Icons.star_border,
                        color: const Color(0xFFFFC857),
                        size: 32,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: draftRating == 0
                    ? null
                    : () => Navigator.pop(context, draftRating),
                child: const Text('Save rating'),
              ),
            ],
          ),
        );
      },
    );
    if (selectedRating == null || !mounted) return;

    try {
      await _supabase.from('product_reviews').upsert({
        'customer_id': user.id,
        'product_id': productId,
        'rating': selectedRating,
      }, onConflict: 'customer_id,product_id');
      await _refreshRatingSummaries(_lastProducts);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Thanks! Your rating was saved.')),
        );
      }
    } on PostgrestException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save your rating: ${error.message}'),
          ),
        );
      }
    }
  }

  Future<void> _loadFavorites() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final rows = await _supabase
          .from('customer_favorites')
          .select('product_id')
          .eq('customer_id', userId);
      if (!mounted) return;
      setState(() {
        _favoriteProductIds
          ..clear()
          ..addAll(rows.map((row) => '${row['product_id']}'));
        _favoriteError = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _favoriteError = 'Could not load favorites: $error');
      }
    }
  }

  Future<void> _toggleFavorite(String productId) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to save favorites.')),
      );
      return;
    }
    final wasFavorite = _favoriteProductIds.contains(productId);
    try {
      if (wasFavorite) {
        await _supabase
            .from('customer_favorites')
            .delete()
            .eq('customer_id', userId)
            .eq('product_id', productId);
      } else {
        await _supabase.from('customer_favorites').insert({
          'customer_id': userId,
          'product_id': productId,
        });
      }
      if (mounted) {
        setState(() {
          if (wasFavorite) {
            _favoriteProductIds.remove(productId);
          } else {
            _favoriteProductIds.add(productId);
          }
          _favoriteError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update favorite: $error')),
        );
      }
    }
  }

  Future<void> _reorderOrder(Map<String, dynamic> order) async {
    final confirmed =
        _cart.isEmpty ||
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Replace your current cart?'),
                content: const Text(
                  'Reordering will replace the items currently in your cart.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Keep cart'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Replace cart'),
                  ),
                ],
              ),
            ) ==
            true;
    if (!confirmed || !mounted) return;

    try {
      final products = await _fetchProducts();
      if (!mounted) return;
      final availableById = {
        for (final product in products) '${product['id']}': product,
      };
      final newCart = <String, int>{};
      var unavailableCount = 0;
      for (final item in List<Map<String, dynamic>>.from(
        order['order_items'] ?? const [],
      )) {
        final productId = item['product_id']?.toString();
        final product = productId == null ? null : availableById[productId];
        final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
        if (product == null || quantity < 1) {
          unavailableCount++;
        } else {
          newCart[productId!] = quantity;
        }
      }
      if (newCart.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'None of the items from that order are currently available.',
            ),
          ),
        );
        return;
      }
      setState(() {
        _lastProducts = products;
        _productsFuture = Future.value(products);
        _cart
          ..clear()
          ..addAll(newCart);
        _tab = 1;
      });
      if (unavailableCount > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$unavailableCount unavailable item${unavailableCount == 1 ? '' : 's'} were left out of the cart.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not reorder: $error')));
      }
    }
  }

  void _addToCart(Map<String, dynamic> product) {
    final restaurantId = product['restaurant_id'] as String;
    if (_cart.isNotEmpty) {
      final existing = _cart.keys.first;
      final existingProduct = _lastProducts.firstWhere(
        (item) => item['id'] == existing,
        orElse: () => <String, dynamic>{},
      );
      if (existingProduct['restaurant_id'] != restaurantId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Place or clear your current order before choosing another restaurant.',
            ),
          ),
        );
        return;
      }
    }

    final id = product['id'] as String;
    setState(() => _cart[id] = (_cart[id] ?? 0) + 1);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${product['name']} added to your cart'),
        duration: const Duration(seconds: 1),
        backgroundColor: _green,
      ),
    );
  }

  List<Map<String, dynamic>> _lastProducts = [];

  void _updateCart(Map<String, int> updatedCart) {
    setState(() {
      _cart
        ..clear()
        ..addAll(updatedCart);
    });
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Discover food', 'Your cart', 'My orders', 'Account'];
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        title: _tab == 0
            ? Row(
                children: [
                  AnimatedBuilder(
                    animation: _brandAnimation,
                    builder: (context, child) => Transform.scale(
                      scale: 1 + _brandAnimation.value * 0.06,
                      child: child,
                    ),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFFFD166), Color(0xFFF08A4B)],
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Stack(
                        children: [
                          const Center(
                            child: Icon(
                              Icons.lunch_dining_rounded,
                              color: _background,
                              size: 26,
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Icon(
                              Icons.auto_awesome,
                              color: Colors.white.withValues(alpha: 0.9),
                              size: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          titles[_tab],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            fontSize: 17,
                          ),
                        ),
                        const Text(
                          'Ahlan! What are you craving?',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Color(0xFF9BCDBA),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : Text(
                titles[_tab],
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
        backgroundColor: _background,
        elevation: 0,
        actions: [
          if (_tab == 0)
            IconButton(
              tooltip: 'Refresh restaurants and menu',
              icon: const Icon(Icons.refresh, color: _green),
              onPressed: () => unawaited(_refreshProducts()),
            ),
          if (_tab == 3)
            IconButton(
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout, color: _green),
              onPressed: _signOut,
            ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          _buildDiscovery(),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _productsFuture,
            builder: (context, snapshot) {
              if (snapshot.hasData) _lastProducts = snapshot.data!;
              return CartScreen(
                cart: Map<String, int>.of(_cart),
                products: snapshot.data ?? _lastProducts,
                addressBookRevision: _addressBookRevision,
                onCartChanged: _updateCart,
                onOrderPlaced: () {
                  setState(() {
                    _cart.clear();
                    _tab = 2;
                  });
                },
              );
            },
          ),
          OrdersScreen(onReorder: _reorderOrder),
          _buildAccount(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF111916),
        indicatorColor: _green.withValues(alpha: 0.2),
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.restaurant_menu),
            label: 'Discover',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _cart.isNotEmpty,
              label: Text('${_cart.values.fold<int>(0, (a, b) => a + b)}'),
              child: const Icon(Icons.shopping_bag_outlined),
            ),
            label: 'Cart',
          ),
          const NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            label: 'Orders',
          ),
          const NavigationDestination(
            icon: Icon(Icons.person_outline),
            label: 'Account',
          ),
        ],
      ),
    );
  }

  Widget _buildDiscovery() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _productsFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.cloud_off_outlined,
                    color: Colors.white54,
                    size: 44,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Could not load the menu.',
                    style: TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${snapshot.error}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => unawaited(_refreshProducts()),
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
        final allProducts = snapshot.data!;
        _lastProducts = allProducts;
        final categories = <String, String>{};
        for (final product in allProducts) {
          final categoryId = product['category_id']?.toString();
          final category = product['food_categories'];
          if (categoryId != null &&
              category is Map &&
              category['name'] != null) {
            categories[categoryId] = category['name'].toString();
          }
        }
        final filtered = allProducts.where((product) {
          final query = _search.trim().toLowerCase();
          final restaurant = product['restaurants'];
          final restaurantName = restaurant is Map
              ? '${restaurant['name'] ?? ''}'
              : '';
          final categoryId = product['category_id']?.toString();
          final favoriteMatches =
              !_showFavoritesOnly ||
              _favoriteProductIds.contains('${product['id']}');
          final categoryMatches =
              _selectedCategory == null || categoryId == _selectedCategory;
          final queryMatches =
              query.isEmpty ||
              '${product['name']}'.toLowerCase().contains(query) ||
              restaurantName.toLowerCase().contains(query) ||
              '${product['description'] ?? ''}'.toLowerCase().contains(query) ||
              '${product['food_categories'] is Map ? product['food_categories']['name'] ?? '' : ''}'
                  .toLowerCase()
                  .contains(query);
          return categoryMatches && queryMatches && favoriteMatches;
        }).toList();
        final showPopular =
            _search.trim().isEmpty &&
            _selectedCategory == null &&
            !_showFavoritesOnly &&
            allProducts.length > 1;
        final popularProducts = [...allProducts]
          ..sort((first, second) {
            final firstRating =
                _ratingSummaries['${first['id']}'] ??
                const ProductRatingSummary(average: 0, count: 0, myRating: 0);
            final secondRating =
                _ratingSummaries['${second['id']}'] ??
                const ProductRatingSummary(average: 0, count: 0, myRating: 0);
            final countOrder = secondRating.count.compareTo(firstRating.count);
            if (countOrder != 0) return countOrder;
            final averageOrder = secondRating.average.compareTo(
              firstRating.average,
            );
            if (averageOrder != 0) return averageOrder;
            return (isProductDiscountActive(second) ? 1 : 0).compareTo(
              isProductDiscountActive(first) ? 1 : 0,
            );
          });

        return Column(
          children: [
            if (_favoriteError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  _favoriteError!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
            if (_ratingError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  _ratingError!,
                  style: const TextStyle(
                    color: Colors.orangeAccent,
                    fontSize: 11,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _search = value),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Search dishes or restaurants',
                  hintStyle: const TextStyle(color: Colors.white54),
                  prefixIcon: const Icon(Icons.search, color: _green),
                  suffixIcon: _search.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _search = '');
                          },
                          icon: const Icon(Icons.close, color: Colors.white54),
                        ),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.06),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide(
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide(
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('All'),
                      selected: _selectedCategory == null,
                      onSelected: (_) =>
                          setState(() => _selectedCategory = null),
                      selectedColor: _green,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('Favorites'),
                      selected: _showFavoritesOnly,
                      onSelected: (selected) =>
                          setState(() => _showFavoritesOnly = selected),
                      selectedColor: _green,
                    ),
                  ),
                  ...categories.entries.map(
                    (entry) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(entry.value),
                        selected: _selectedCategory == entry.key,
                        onSelected: (_) => setState(
                          () => _selectedCategory =
                              _selectedCategory == entry.key ? null : entry.key,
                        ),
                        selectedColor: _green,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? RefreshIndicator(
                      color: _green,
                      onRefresh: _refreshProducts,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 220,
                            child: Center(
                              child: Text(
                                allProducts.isEmpty
                                    ? 'No menu items are available yet.'
                                    : _showFavoritesOnly &&
                                          _favoriteProductIds.isEmpty &&
                                          _search.trim().isEmpty
                                    ? 'You have no favorites yet. Tap the heart on a dish to save it.'
                                    : 'No dishes match your filters.',
                                style: const TextStyle(color: Colors.white54),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      color: _green,
                      onRefresh: _refreshProducts,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        itemCount: filtered.length + (showPopular ? 2 : 0),
                        itemBuilder: (context, index) {
                          if (showPopular && index == 0) {
                            return _popularSection(
                              popularProducts.take(6).toList(),
                            );
                          }
                          if (showPopular && index == 1) {
                            return const Padding(
                              padding: EdgeInsets.fromLTRB(2, 20, 2, 12),
                              child: Text(
                                'Explore the menu',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            );
                          }
                          final productIndex = index - (showPopular ? 2 : 0);
                          return _productCard(filtered[productIndex]);
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _popularSection(List<Map<String, dynamic>> products) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.local_fire_department, color: Color(0xFFFF9E57)),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Popular today',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (products.any(isProductDiscountActive))
              const Text(
                'TODAY’S DEALS',
                style: TextStyle(
                  color: Color(0xFFFFC857),
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Top-rated dishes and offers picked for you',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 254,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: products.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) =>
                _popularProductCard(products[index]),
          ),
        ),
      ],
    );
  }

  Widget _popularProductCard(Map<String, dynamic> product) {
    final id = '${product['id']}';
    final isFavorite = _favoriteProductIds.contains(id);
    final isDiscounted = isProductDiscountActive(product);
    final rating = _ratingSummaries[id];
    final imageUrl = product['image_url'] as String?;
    return Container(
      width: 238,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.11),
            const Color(0xFF13231C).withValues(alpha: 0.88),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: _green.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              SizedBox(
                height: 135,
                width: double.infinity,
                child: _foodImage(imageUrl),
              ),
              if (isDiscounted)
                Positioned(top: 10, left: 10, child: _discountBadge(product)),
              Positioned(
                top: 6,
                right: 6,
                child: _favoriteButton(product, isFavorite),
              ),
            ],
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${product['name'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  _ratingButton(product, rating, compact: true),
                  const Spacer(),
                  Row(
                    children: [
                      Expanded(child: _priceLabel(product, compact: true)),
                      IconButton(
                        tooltip: 'Add to cart',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _addToCart(product),
                        icon: const Icon(
                          Icons.add_circle,
                          color: _green,
                          size: 30,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _productCard(Map<String, dynamic> product) {
    final restaurant = product['restaurants'];
    final restaurantName = restaurant is Map
        ? '${restaurant['name'] ?? 'Restaurant'}'
        : 'Restaurant';
    final imageUrl = product['image_url'] as String?;
    final photoAttribution = _photoAttribution(product);
    final dietaryTags = List<String>.from(product['dietary_tags'] ?? const []);
    final allergens = List<String>.from(product['allergens'] ?? const []);
    final isFavorite = _favoriteProductIds.contains('${product['id']}');
    final isDiscounted = isProductDiscountActive(product);
    final rating = _ratingSummaries['${product['id']}'];
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white.withValues(alpha: 0.13)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.10),
            const Color(0xFF101A15).withValues(alpha: 0.95),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: _green.withValues(alpha: 0.06),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              SizedBox(
                height: 220,
                width: double.infinity,
                child: _foodImage(imageUrl),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.12),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.32),
                      ],
                      stops: const [0, 0.48, 1],
                    ),
                  ),
                ),
              ),
              if (isDiscounted)
                Positioned(top: 14, left: 14, child: _discountBadge(product)),
              Positioned(
                top: 8,
                right: 8,
                child: _favoriteButton(product, isFavorite),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${product['name'] ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  restaurantName,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF8DE0BC),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 7),
                _ratingButton(product, rating),
                if ('${product['description'] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '${product['description']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white70,
                        height: 1.35,
                      ),
                    ),
                  ),
                if (dietaryTags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      dietaryTags.join(' · '),
                      style: const TextStyle(
                        color: Color(0xFF8DE0BC),
                        fontSize: 11,
                      ),
                    ),
                  ),
                if (allergens.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'Contains: ${allergens.join(', ')}',
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ?photoAttribution,
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _priceLabel(product)),
                    IconButton(
                      tooltip: 'Add to cart',
                      onPressed: () => _addToCart(product),
                      icon: const Icon(
                        Icons.add_circle,
                        color: _green,
                        size: 34,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _foodImage(String? imageUrl) {
    final uri = Uri.tryParse(imageUrl ?? '');
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return const ColoredBox(
        color: Color(0xFF17251E),
        child: Center(child: Icon(Icons.restaurant, color: _green, size: 54)),
      );
    }

    return Image.network(
      imageUrl!,
      fit: BoxFit.cover,
      cacheWidth: 1000,
      filterQuality: FilterQuality.high,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const ColoredBox(
          color: Color(0xFF17251E),
          child: Center(
            child: CircularProgressIndicator(color: _green, strokeWidth: 2),
          ),
        );
      },
      errorBuilder: (_, _, _) => const ColoredBox(
        color: Color(0xFF17251E),
        child: Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: Colors.white38,
            size: 42,
          ),
        ),
      ),
    );
  }

  Widget _discountBadge(Map<String, dynamic> product) {
    final discountPercent = (product['discount_percent'] as num).toInt();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFE45D44).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: Colors.white.withValues(alpha: 0.55)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Text(
        '$discountPercent% OFF TODAY',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.45,
        ),
      ),
    );
  }

  Widget _favoriteButton(Map<String, dynamic> product, bool isFavorite) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.38),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: IconButton(
        tooltip: isFavorite ? 'Remove from favorites' : 'Add to favorites',
        onPressed: () => unawaited(_toggleFavorite('${product['id']}')),
        icon: Icon(
          isFavorite ? Icons.favorite : Icons.favorite_border,
          color: isFavorite ? Colors.pinkAccent : Colors.white,
        ),
      ),
    );
  }

  Widget _ratingButton(
    Map<String, dynamic> product,
    ProductRatingSummary? summary, {
    bool compact = false,
  }) {
    final average = summary?.average ?? 0;
    final count = summary?.count ?? 0;
    return InkWell(
      onTap: () => unawaited(_rateProduct(product)),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _starRow(average, size: compact ? 12 : 15),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                count == 0
                    ? 'Rate this dish'
                    : '${average.toStringAsFixed(1)} · $count ${count == 1 ? 'rating' : 'ratings'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: count == 0 ? Colors.white60 : const Color(0xFFFFD166),
                  fontSize: compact ? 10 : 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _starRow(double rating, {required double size}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (index) {
        final icon = index + 1 <= rating
            ? Icons.star
            : index < rating
            ? Icons.star_half
            : Icons.star_border;
        return Icon(icon, color: const Color(0xFFFFC857), size: size);
      }),
    );
  }

  Widget _priceLabel(Map<String, dynamic> product, {bool compact = false}) {
    final isDiscounted = isProductDiscountActive(product);
    final originalPrice = (product['price'] as num?)?.toDouble() ?? 0;
    final currentPrice = productCurrentPrice(product);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDiscounted)
          Text(
            'TND ${_price(originalPrice)}',
            style: TextStyle(
              color: Colors.white54,
              fontSize: compact ? 10 : 12,
              decoration: TextDecoration.lineThrough,
            ),
          ),
        Text(
          'TND ${_price(currentPrice)}',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: isDiscounted ? const Color(0xFFFFD166) : _green,
            fontSize: compact ? 15 : 18,
          ),
        ),
      ],
    );
  }

  Widget? _photoAttribution(Map<String, dynamic> product) {
    final credit = product['image_credit']?.toString();
    if (credit == null || credit.isEmpty) return null;

    final sourceUrl = product['image_source_url']?.toString();
    final license = product['image_license']?.toString();
    final licenseUrl = product['image_license_url']?.toString();
    final sourceUri = Uri.tryParse(sourceUrl ?? '');
    final licenseUri = Uri.tryParse(licenseUrl ?? '');

    Widget link(String label, String? url, Uri? uri) => InkWell(
      onTap:
          url != null &&
              uri != null &&
              uri.scheme == 'https' &&
              uri.host.isNotEmpty
          ? () => unawaited(_openPhotoLink(url))
          : null,
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 10,
          decoration: TextDecoration.underline,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 4,
        children: [
          const Text(
            'Photo:',
            style: TextStyle(color: Colors.white54, fontSize: 10),
          ),
          link(credit, sourceUrl, sourceUri),
          if (license != null && license.isNotEmpty) ...[
            const Text(
              '·',
              style: TextStyle(color: Colors.white54, fontSize: 10),
            ),
            link(license, licenseUrl, licenseUri),
          ],
        ],
      ),
    );
  }

  Future<void> _openPhotoLink(String url) async {
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        throw const FormatException('Photo attribution links must use HTTPS.');
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the photo attribution link.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open the photo attribution link: $error'),
          ),
        );
      }
    }
  }

  Widget _buildAccount() {
    final user = _supabase.auth.currentUser;
    final name =
        user?.userMetadata?['full_name']?.toString() ??
        user?.email?.split('@').first ??
        'Customer';
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const CircleAvatar(
                radius: 28,
                backgroundColor: Color(0x3320A477),
                child: Icon(Icons.person, color: _green),
              ),
              const SizedBox(height: 16),
              Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                user?.email ?? '',
                style: const TextStyle(color: Colors.white60),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ListTile(
          leading: const Icon(Icons.bookmark_border, color: _green),
          title: const Text(
            'Saved addresses',
            style: TextStyle(color: Colors.white),
          ),
          trailing: const Icon(Icons.chevron_right, color: Colors.white54),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AddressBookScreen(),
              ),
            );
            if (mounted) setState(() => _addressBookRevision++);
          },
        ),
        ListTile(
          leading: const Icon(Icons.receipt_long_outlined, color: _green),
          title: const Text(
            'Order history',
            style: TextStyle(color: Colors.white),
          ),
          trailing: const Icon(Icons.chevron_right, color: Colors.white54),
          onTap: () => setState(() => _tab = 2),
        ),
        ListTile(
          leading: const Icon(Icons.logout, color: Colors.redAccent),
          title: const Text('Sign out', style: TextStyle(color: Colors.white)),
          onTap: _signOut,
        ),
      ],
    );
  }

  Future<void> _signOut() async {
    try {
      await _supabase.auth.signOut();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not sign out: $error')));
      }
    }
  }

  String _price(dynamic value) {
    final amount = (value as num?)?.toDouble() ?? 0;
    return amount.toStringAsFixed(2);
  }
}
