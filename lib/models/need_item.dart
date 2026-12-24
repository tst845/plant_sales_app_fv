// lib\models\need_item.dart
import 'product.dart';
import '../utils/money.dart';

class NeedItem {
  String rawName;
  String oldRawName;
  double? rate;
  String? rateUnit;        // NEW: единица нормы, если пользователь выбрал вручную
  double? area;
  double? quantity;
  int? priceCents;
  String? type;
  String? manufacturer;

  Product? matchedProduct;
  String? warning;
  String? error;
  String? orderBlockReason; // NEW: блокирует только «В заказ»
  bool rateFromDb = false;

  bool get isMatched => matchedProduct != null;
  /// Цена в рублях (десятичная) — для обратной совместимости с UI.
  double? get price => priceCents != null ? priceCents! / 100.0 : null;

  // ===== Единицы =====

  /// Эффективная единица нормы: приоритет — введённая пользователем,
  /// иначе из каталога, иначе 'л/га' (default).
  String get effectiveRateUnit {
    if (rateUnit != null && rateUnit!.isNotEmpty) return rateUnit!;
    final fromCatalog = matchedProduct?.rateUnit;
    if (fromCatalog != null && fromCatalog.isNotEmpty) return fromCatalog;
    return 'л/га';
  }

  /// Единица для UI без fallback — может быть null (в dropdown показывается «—»).
  String? get displayRateUnit {
    if (rateUnit != null && rateUnit!.isNotEmpty) return rateUnit;
    final fromCatalog = matchedProduct?.rateUnit;
    if (fromCatalog != null && fromCatalog.isNotEmpty) return fromCatalog;
    return null;
  }

  /// Числитель нормы ('л', 'мл', 'кг', ...)
  String get rateNumerator => effectiveRateUnit.split('/').first.trim();

  /// Знаменатель нормы ('га', 'т', 'м²', 'лунка', ...)
  String get rateDenominator {
    final parts = effectiveRateUnit.split('/');
    return parts.length > 1 ? parts.last.trim() : 'га';
  }

  /// Динамическая подпись поля «Площадь»/«Масса»/«Объём»/«Количество»
  String get areaLabel {
    switch (rateDenominator) {
      case 'га': return 'Площадь, га';
      case 'т': return 'Масса семян, т';
      case 'кг': return 'Масса, кг';
      case 'ц': return 'Масса, ц';
      case 'м²': return 'Площадь, м²';
      case 'сотка': return 'Площадь, соток';
      case 'м³': return 'Объём, м³';
      case 'л': return 'Объём, л';
      case 'лунка': return 'Количество лунок';
      case 'гнездо': return 'Количество гнёзд';
      default: return 'Площадь, $rateDenominator';
    }
  }

  /// Подпись поля «Кол-во» с единицей (числитель нормы)
  String get quantityLabel => 'Кол-во, $rateNumerator';

  NeedItem({
    String rawName = '',
    String? oldRawName,
    this.rate,
    this.rateUnit,
    this.area,
    this.quantity,
    int? priceCents,
    @Deprecated('Use priceCents') double? price,
    this.type,
    this.manufacturer,
    this.matchedProduct,
    this.warning,
    this.error,
    this.orderBlockReason,
  })  : rawName = rawName,
        oldRawName = oldRawName ?? rawName,
        priceCents = priceCents ?? (price != null ? Money.roundHalfEven(price * 100) : null);
}

enum MassInputMode { need, relink, catalogAdd }