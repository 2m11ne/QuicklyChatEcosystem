import 'package:flutter_test/flutter_test.dart';
import 'package:client_app/utils/product_pricing.dart';

void main() {
  final now = DateTime.utc(2026, 11, 30, 12);

  Map<String, dynamic> product({
    Object? percent = 20,
    Object? startsAt = '2026-11-30T00:00:00Z',
    Object? endsAt = '2026-12-01T00:00:00Z',
  }) => {
    'price': 6.50,
    'discount_percent': percent,
    'discount_starts_at': startsAt,
    'discount_ends_at': endsAt,
  };

  test('applies an active discount and rounds the unit price to cents', () {
    expect(isProductDiscountActive(product(), at: now), isTrue);
    expect(productCurrentPrice(product(), at: now), 5.20);
  });

  test('does not apply discounts before they start or after they expire', () {
    expect(
      productCurrentPrice(product(startsAt: '2026-12-01T00:00:00Z'), at: now),
      6.50,
    );
    expect(
      productCurrentPrice(product(endsAt: '2026-11-30T12:00:00Z'), at: now),
      6.50,
    );
  });

  test('ignores malformed or invalid discount data', () {
    expect(productCurrentPrice(product(percent: '20'), at: now), 6.50);
    expect(productCurrentPrice(product(percent: 100), at: now), 6.50);
  });
}
