// lib\models\need_item.dart
import 'product.dart';

class NeedItem {
  String rawName;
  String oldRawName;
  double? rate;
  double? area;
  double? quantity;
  double? price;
  String? type;
  String? manufacturer;

  Product? matchedProduct;
  String? warning; // Предупреждение (желтое)
  String? error;   // Ошибка (красная, блокирует сохранение) <-- НОВОЕ
  bool rateFromDb = false;

  bool get isMatched => matchedProduct != null;

  NeedItem({
    String rawName = '',
    String? oldRawName,
    this.rate,
    this.area,
    this.quantity,
    this.price,
    this.type,
    this.manufacturer,
    this.matchedProduct,
    this.warning,
    this.error, // <-- НОВОЕ
  })  : rawName = rawName,
        oldRawName = oldRawName ?? rawName;
}

enum MassInputMode { need, relink, catalogAdd } 