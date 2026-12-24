// lib/models/order.dart

class OrderItem {
  final int? id;
  final int? orderId;
  final int? productId;
  final String productName;
  final int basePriceCents;
  final int? catalogPriceCents;
  final int discountBp;
  final double rate; 
  final String? rateUnit;   // NEW: 'л/га', 'кг/га', 'мл/м²' и т.д.
  final double area; 
  final String packageUnit; // Оставляем, чтобы знать 'л' или 'кг'

    /// Базовая цена в рублях (десятичная) — для UI/экспорта.
  double get basePrice => basePriceCents / 100.0;

  /// Скидка в процентах (знаковая: +N — скидка, −N — наценка).
  double get discountPercent => discountBp / 100.0;

  OrderItem({
    this.id,
    this.orderId,
    this.productId,
    required this.productName,
    int? basePriceCents,
    this.catalogPriceCents,
    @Deprecated('Use basePriceCents') double? basePrice,
    int? discountBp,
    @Deprecated('Use discountBp') double? discountPercent,
    this.rate = 1.0,
    this.rateUnit,
    this.area = 1.0,
    this.packageUnit = 'ед.',
  })  : basePriceCents = basePriceCents ?? (basePrice != null ? (basePrice * 100).round() : 0),
        discountBp = discountBp ?? (discountPercent != null ? (discountPercent * 100).round() : 0);

  int get discountedPriceCents =>
      _roundHalfEven(basePriceCents * (10000 - discountBp) / 10000);

  double get discountedPrice => discountedPriceCents / 100.0;

  double get requiredVolume => double.parse((area * rate).toStringAsFixed(3));

  int get totalPriceCents => _roundHalfEven(discountedPriceCents * requiredVolume);

  double get totalPrice => totalPriceCents / 100.0;

  factory OrderItem.fromMap(Map<String, dynamic> map) {
    return OrderItem(
      id: map['id'] as int?,
      productId: map['product_id'] as int?,
      productName: map['product_name'] as String? ?? 'Без названия',
      basePriceCents: (map['base_price_cents'] as num?)?.toInt() ?? 0,
      discountBp: (map['discount_bp'] as num?)?.toInt() ?? 0,
      rate: (map['rate'] as num?)?.toDouble() ?? 1.0,
      rateUnit: map['rate_unit'] as String?,
      area: (map['area'] as num?)?.toDouble() ?? 1.0,
      packageUnit: map['package_unit'] as String? ?? 'ед.',
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'order_id': orderId,
      'product_id': productId,
      'product_name': productName,
      'base_price_cents': basePriceCents,
      'discount_bp': discountBp,
      'rate': rate,
      'rate_unit': rateUnit,
      'area': area,
      'package_unit': packageUnit, // Убрали package_volume
    };
  }

  OrderItem copyWith({
    int? id,
    int? orderId,
    int? productId,
    String? productName,
    int? basePriceCents,
    @Deprecated('Use basePriceCents') double? basePrice,
    int? catalogPriceCents,
    int? discountBp,
    @Deprecated('Use discountBp') double? discountPercent,
    double? rate,
    String? rateUnit,
    double? area,
    String? packageUnit,
  }) {
    return OrderItem(
      id: id ?? this.id,
      orderId: orderId ?? this.orderId,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      basePriceCents: basePriceCents ?? (basePrice != null ? (basePrice * 100).round() : this.basePriceCents),
      catalogPriceCents: catalogPriceCents ?? this.catalogPriceCents,
      discountBp: discountBp ?? (discountPercent != null ? (discountPercent * 100).round() : this.discountBp),
      rate: rate ?? this.rate,
      rateUnit: rateUnit ?? this.rateUnit,
      area: area ?? this.area,
      packageUnit: packageUnit ?? this.packageUnit,
    );
  }
}

class Order {
  final int? id;
  final String clientName;
  final DateTime orderDate;
  final String status; // 'Новый', 'В работе', 'Выполнен'
  
  final String? notes;
  final List<OrderItem> items;

  Order({
    this.id,
    required this.clientName,
    required this.orderDate,
    this.status = 'Новый',
    this.notes, 
    required this.items,
  });

  int get totalAmountCents => items.fold(0, (sum, item) => sum + item.totalPriceCents);

  double get totalAmount => totalAmountCents / 100.0;

  factory Order.fromMap(Map<String, dynamic> map, List<OrderItem> items) {
    return Order(
      id: map['id'] as int?,
      clientName: map['client_name'] as String,
      orderDate: DateTime.parse(map['order_date'] as String),
      status: map['status'] as String,
      notes: map['notes'] as String?,
      items: items,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'client_name': clientName,
      'order_date': orderDate.toIso8601String(),
      'status': status,
      'total_amount_cents': totalAmountCents,
      'notes': notes,
    };
  }

  Order copyWith({
    int? id,
    String? clientName,
    DateTime? orderDate,
    String? status,
    String? notes,
    List<OrderItem>? items,
  }) {
    return Order(
      id: id ?? this.id,
      clientName: clientName ?? this.clientName,
      orderDate: orderDate ?? this.orderDate,
      status: status ?? this.status,
      notes: notes ?? this.notes,
      items: items ?? this.items,
    );
  }

}

int _roundHalfEven(double v) {
  final floor = v.floor();
  final diff = v - floor;
  if (diff < 0.5) return floor;
  if (diff > 0.5) return floor + 1;
  return floor.isEven ? floor : floor + 1;
}