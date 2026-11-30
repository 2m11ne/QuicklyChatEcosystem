bool isProductDiscountActive(Map<String, dynamic> product, {DateTime? at}) {
  final discountPercent = product['discount_percent'];
  final startsAtValue = product['discount_starts_at'];
  final endsAtValue = product['discount_ends_at'];
  if (discountPercent is! num ||
      discountPercent < 1 ||
      discountPercent > 90 ||
      startsAtValue is! String ||
      endsAtValue is! String) {
    return false;
  }

  final startsAt = DateTime.tryParse(startsAtValue);
  final endsAt = DateTime.tryParse(endsAtValue);
  if (startsAt == null || endsAt == null) return false;
  final currentTime = (at ?? DateTime.now()).toUtc();
  return !currentTime.isBefore(startsAt.toUtc()) &&
      currentTime.isBefore(endsAt.toUtc());
}

double productCurrentPrice(Map<String, dynamic> product, {DateTime? at}) {
  final price = (product['price'] as num?)?.toDouble() ?? 0;
  if (!isProductDiscountActive(product, at: at)) return price;

  final discountPercent = (product['discount_percent'] as num).toDouble();
  return (price * (100 - discountPercent) / 100 * 100).round() / 100;
}
