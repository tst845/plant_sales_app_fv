// lib\screens\calculator_manager.dart
import 'package:flutter/material.dart';
import '../models/product.dart';
import '../models/order.dart';
import '../utils/unit_converter.dart';
import '../utils/data_normalizer.dart';
import 'order_manager.dart';
import '../utils/unit_converter.dart';
import '../utils/money.dart';

class CalcItem {
  final int productId;
  final String name;

  final int? catalogPriceCents; // цена в каталоге (null, если препарат не из каталога)
  /// Базовая цена в копейках.
  /// Может быть изменена пользователем, если в каталоге цена 0 или не задана.
  int basePriceCents;
  /// Единица базовой цены (числитель: 'л', 'кг', 'мл', 'г', 'таб.', 'шт.'), null если неизвестна.
  final String? basePriceUnit;

  /// Норма расхода (число, как ввёл пользователь; в единицах rateUnit).
  double rate;
  /// Полная единица нормы ('л/га', 'мл/м²', 'кг/т', 'таб./лунка'), null если не определена.
  String? rateUnit;

  /// Площадь/масса/объём/количество (число в знаменателе rateUnit).
  double area;

  /// Скидка в базисных пунктах (1% = 100 bp). Знаковая: +N — скидка, −N — наценка.
  int? discountBp;
  /// Сумма скидки в копейках.
  int? rubCents;
  /// Цена со скидкой в копейках.
  int? finalPriceCents;

  // ===== Геттеры для обратной совместимости с UI =====

  /// Базовая цена в рублях (десятичная).
  double get basePrice => basePriceCents / 100.0;

  /// Скидка в процентах (знаковая).
  double? get percent => discountBp != null ? discountBp! / 100.0 : null;

  /// Сумма скидки в рублях.
  double? get rub => rubCents != null ? rubCents! / 100.0 : null;

  /// Цена со скидкой в рублях.
  double? get finalPrice => finalPriceCents != null ? finalPriceCents! / 100.0 : null;

  /// Целевая единица для механизма 3 («Пересчитать в:»). null — пересчёт выключен.
  String? targetUnit;

  final double? catalogRate;
  final String? catalogRateUnit;

  CalcItem({
    required this.productId,
    required this.name,
    this.catalogPriceCents,
    int? basePriceCents,
    @Deprecated('Use basePriceCents') double? basePrice,
    this.basePriceUnit,
    required this.rate,
    this.rateUnit,
    this.area = 1.0,
    int? discountBp,
    @Deprecated('Use discountBp') double? percent,
    int? rubCents,
    @Deprecated('Use rubCents') double? rub,
    int? finalPriceCents,
    @Deprecated('Use finalPriceCents') double? finalPrice,
    this.targetUnit,
    this.catalogRate,
    this.catalogRateUnit,
  })  : basePriceCents = basePriceCents ?? (basePrice != null ? Money.roundHalfEven(basePrice * 100) : 0),
        discountBp = discountBp ?? (percent != null ? Money.roundHalfEven(percent * 100) : null),
        rubCents = rubCents ?? (rub != null ? Money.roundHalfEven(rub * 100) : null),
        finalPriceCents = finalPriceCents ?? (finalPrice != null ? Money.roundHalfEven(finalPrice * 100) : null);

  // ===== Части единиц =====

  String? get _rateNum => rateUnit?.split('/').first.trim();
  String? get _rateDen => rateUnit != null && rateUnit!.contains('/')
      ? rateUnit!.split('/').last.trim()
      : null;

  String? get _targetNum => targetUnit?.split('/').first.trim();
  String? get _targetDen => targetUnit != null && targetUnit!.contains('/')
      ? targetUnit!.split('/').last.trim()
      : null;

  /// Публичный числитель нормы (для UI и предупреждений)
  String? get rateNumerator => _rateNum;

  /// Неоднозначная единица нормы («кг(л)/га» и т.п.)
  bool get hasAmbiguousRateUnit =>
      rateUnit != null && DataNormalizer.isAmbiguousUnit(rateUnit!);

  /// Числитель, в котором отображаются «Требуется» и «Цена/ед».
  String? get displayNumerator => _targetNum ?? _rateNum;

  /// Знаменатель, в котором отображаются «Площадь» и «₽/ед.знам.».
  String? get displayDenominator => _targetDen ?? _rateDen;

  // ===== Подписи =====

  /// Подпись поля нормы — без значения и единицы (единица в соседнем dropdown)
  String get rateLabel => 'Норма';

  /// Подпись поля «Требуется» — без единицы (единица в suffixText)
  String get volumeLabel => 'Требуется';

  String _fmt(double v) {
    if (v == 0) return '0';
    if (v == v.roundToDouble()) return v.toInt().toString();
    if (v.abs() >= 0.001) {
      var s = v.toStringAsFixed(3).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
      return s.replaceAll('.', ',');
    }
    if (v.abs() >= 0.000001) {
      var s = v.toStringAsFixed(6).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
      return s.replaceAll('.', ',');
    }
    return v.toStringAsExponential(2).replaceAll('.', ',');
  }

  String get rateConversionHint {
    if (targetUnit == null || rateUnit == null || targetUnit == rateUnit) return '';
    final converted = UnitConverter.convertRate(rate, rateUnit!, targetUnit!);
    if (converted == null) return '';
    return '→ ${_fmt(converted.value)} ${converted.unit}';
  }

  String get areaLabel {
    if (displayDenominator == null) return 'Площадь';
    switch (displayDenominator) {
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
      default: return 'Площадь, $displayDenominator';
    }
  }

  String get pricePerUnitLabel {
    if (displayDenominator == null) return 'Цена';
    return 'Цена за $displayDenominator';
  }

  // ===== Отображаемые значения =====

  double get displayArea {
    if (targetUnit == null || rateUnit == null) return area;
    if (_targetDen == null || _rateDen == null || _targetDen == _rateDen) return area;
    return UnitConverter.convertDenominator(area, _rateDen!, _targetDen!)?.value ?? area;
  }

  double get displayRequiredVolume {
    final raw = area * rate;
    if (displayNumerator == null || _rateNum == null || displayNumerator == _rateNum) return raw;
    return UnitConverter.convertNumerator(raw, _rateNum!, displayNumerator!)?.value ?? raw;
  }

  // ===== Расчётные значения =====

  /// Цена в единице числителя нормы.
  /// Если конвертация невозможна (разные семейства или нестандартные единицы),
  /// используется значение basePrice как есть (1:1), без блокировки расчёта.
  double get priceInRateNumerator {
    if (_rateNum == null || basePriceUnit == null) return basePrice;
    if (basePriceUnit == _rateNum) return basePrice;
    final conv = UnitConverter.convertNumerator(basePrice, basePriceUnit!, _rateNum!);
    return conv?.value ?? basePrice;
  }

  /// Предупреждение для нестандартных/неопознанных единиц
  bool get hasPriceUnitWarning {
    if (rateUnit == null || _rateNum == null) return false;
    if (hasAmbiguousRateUnit) return false; // для неоднозначных — только оранжевая рамка
    if (basePriceUnit == null) return true;
    if (basePriceUnit == _rateNum) return false;
    if (UnitConverter.convertNumerator(basePrice, basePriceUnit!, _rateNum!) != null) return false;

    const standard = {'л', 'мл', 'кг', 'г', 'мг'};
    final baseStd = standard.contains(basePriceUnit!.toLowerCase());
    final rateStd = standard.contains(_rateNum!.toLowerCase());
    return !baseStd || !rateStd;
  }

  String? get priceWarningUnit => hasPriceUnitWarning ? _rateNum : null;

  double? get priceForCalc => priceInRateNumerator;

  double? get pricePerDisplayDenominator {
    if (rateUnit == null || _rateNum == null) return null;
    final num = displayNumerator;
    final den = displayDenominator;
    if (num == null || den == null) return null;
    final priceInNum = _priceInUnit(num);
    final rateInDisplay = _rateInUnit(num, den);
    if (rateInDisplay == null) return null;
    return priceInNum * rateInDisplay;
  }

  double _priceInUnit(String targetNum) {
    final base = priceInRateNumerator;
    if (_rateNum == null || _rateNum == targetNum) return base;
    final conv = UnitConverter.convertNumerator(base, _rateNum!, targetNum);
    return conv?.value ?? base;
  }

  double? _rateInUnit(String targetNum, String targetDen) {
    if (rateUnit == null) return null;
    if (rateUnit == '$targetNum/$targetDen') return rate;
    return UnitConverter.convertRate(rate, rateUnit!, '$targetNum/$targetDen')?.value;
  }

  double get requiredVolume => area * rate;

  double? get totalCost {
    final baseInRateNum = priceInRateNumerator;
    double finalInRateNum = baseInRateNum;
    if (finalPriceCents != null) {
      if (basePriceUnit == null || _rateNum == null || basePriceUnit == _rateNum) {
        finalInRateNum = finalPriceCents! / 100.0;
      } else {
        final conv = UnitConverter.convertNumerator(finalPriceCents! / 100.0, basePriceUnit!, _rateNum!);
        finalInRateNum = conv?.value ?? (finalPriceCents! / 100.0);
      }
    }
    final totalCents = Money.roundHalfEven(requiredVolume * finalInRateNum * 100);
    return totalCents / 100.0;
  }

  bool get hasUnitMismatch {
    if (rateUnit == null) return true;
    if (hasAmbiguousRateUnit) return true;
    return hasPriceUnitWarning;
  }
}

class CalculatorManager {
  static final CalculatorManager instance = CalculatorManager._internal();
  CalculatorManager._internal();

  final ValueNotifier<List<CalcItem>> items = ValueNotifier<List<CalcItem>>([]);

  bool addProduct(Product product) {
    if (items.value.length >= 50) return false;
    if (items.value.any((e) => e.productId == product.id)) return true;

    // Норма
    double extractedRate = 1.0;
    if (product.consumptionRate != null && product.consumptionRate!.isNotEmpty) {
      final match = RegExp(r'(\d+[.,]?\d*)').firstMatch(product.consumptionRate!);
      if (match != null) {
        extractedRate = double.tryParse(match.group(1)!.replaceAll(',', '.')) ?? 1.0;
      }
    }

    // Единица нормы: из product.rateUnit, fallback — extractRateUnit из consumptionRate
    String? rateUnit = product.rateUnit;
    if ((rateUnit == null || rateUnit.isEmpty) && product.consumptionRate != null) {
      rateUnit = DataNormalizer.extractRateUnit(product.consumptionRate);
    }

    // Единица базовой цены — числитель (л, кг, мл, г, таб., шт.)
    final basePriceUnit = product.derivePackageUnit();

    items.value = [
      ...items.value,
      CalcItem(
        productId: product.id!,
        name: product.name,
        catalogPriceCents: product.priceCents,
        basePriceCents: product.priceCents ?? 0,
        basePriceUnit: basePriceUnit,
        rate: extractedRate,
        rateUnit: rateUnit,
        catalogRate: extractedRate,
        catalogRateUnit: rateUnit,
        area: 1.0,
      )
    ];
    return true;
  }

  void syncWithOrderItems(List<OrderItem> orderItems) {
    List<CalcItem> newItems = orderItems.map((o) {
      final hasDiscount = o.discountBp != 0;
      final baseCents = o.basePriceCents;
      final finalCents = hasDiscount ? Money.applyDiscount(baseCents, o.discountBp) : null;

      final existing = items.value.where((e) => e.productId == (o.productId ?? 0)).firstOrNull;

      String? targetUnit = existing?.targetUnit;
      if (targetUnit != null) {
        final compatible = o.rateUnit != null &&
            UnitConverter.availableConversions(o.rateUnit!).contains(targetUnit);
        if (!compatible) {
          targetUnit = null;
        }
      }

      return CalcItem(
        productId: o.productId ?? 0,
        name: o.productName,
        catalogPriceCents: o.catalogPriceCents ?? existing?.catalogPriceCents,
        basePriceCents: baseCents,
        basePriceUnit: o.packageUnit,
        rate: double.parse(o.rate.toStringAsFixed(3)),
        rateUnit: o.rateUnit,
        catalogRate: existing?.catalogRate,
        catalogRateUnit: existing?.catalogRateUnit,
        area: double.parse(o.area.toStringAsFixed(3)),
        discountBp: hasDiscount ? o.discountBp : null,
        rubCents: hasDiscount ? (baseCents - finalCents!) : null,
        finalPriceCents: finalCents,
        targetUnit: targetUnit,
      );
    }).toList();

    items.value = newItems;
    OrderManager.instance.isSyncedWithCalculator.value = true;
  }

  void updateRate(int productId, String val) {
    final r = double.tryParse(val.replaceAll(',', '.'));
    if (r == null) return;
    final list = items.value.map((e) {
      if (e.productId == productId) {
        e.rate = r;
      }
      return e;
    }).toList();
    items.value = [...list];
  }
  
  void updateBasePrice(int productId, String val) {
    final cents = Money.parseCents(val);
    if (cents == null) return;
    final list = items.value.map((e) {
      if (e.productId == productId) {
        e.basePriceCents = cents;
        if (e.discountBp != null) {
          e.finalPriceCents = Money.applyDiscount(cents, e.discountBp!);
          e.rubCents = cents - e.finalPriceCents!;
        }
      }
      return e;
    }).toList();
    items.value = [...list];
  }

  void updateRateUnit(int productId, String? newUnit) {
    final list = items.value.map((e) {
      if (e.productId == productId) {
        e.rateUnit = newUnit;
        // При смене единицы нормы target сбрасывается (может стать несовместимым)
        e.targetUnit = null;
      }
      return e;
    }).toList();
    items.value = [...list];
  }

  void updateTargetUnit(int productId, String? newUnit) {
    final list = items.value.map((e) {
      if (e.productId == productId) {
        e.targetUnit = newUnit;
        e.targetUnit = newUnit;
      }
      return e;
    }).toList();
    items.value = [...list];
  }


  void updateArea(int productId, String val) {
    final a = double.tryParse(val.replaceAll(',', '.'));
    if (a == null) return;
    final list = items.value.map((e) {
      if (e.productId == productId) {
        // Значение вводится в displayDenominator (targetDen ?? rateDen);
        // конвертируем в rateDenominator
        double newArea = a;
        if (e.targetUnit != null && e.rateUnit != null) {
          final targetDen = e.targetUnit!.split('/').last.trim();
          final rateDen = e.rateUnit!.split('/').last.trim();
          if (targetDen != rateDen) {
            final conv = UnitConverter.convertDenominator(a, targetDen, rateDen);
            if (conv != null) newArea = conv.value;
          }
        }
        e.area = newArea;
      }
      return e;
    }).toList();
    items.value = [...list];
  }

  void updatePercent(int productId, String val) {
    final bp = Money.parseBp(val);
    if (bp == null) return;
    _updateCalculations(productId, discountBp: bp);
  }

  void updateRub(int productId, String val) {
    final cents = Money.parseCents(val);
    if (cents == null) return;
    _updateCalculations(productId, rubCents: cents);
  }

  void updateFinal(int productId, String val) {
    final cents = Money.parseCents(val);
    if (cents == null) return;
    _updateCalculations(productId, finalPriceCents: cents);
  }

  void updateVolume(int productId, String val) {
    final v = double.tryParse(val.replaceAll(',', '.'));
    if (v == null) return;

    final list = items.value.map((e) {
      if (e.productId == productId && e.rate > 0) {
        // Значение вводится в displayNumerator; конвертируем в rateNumerator
        double volumeInRateNum = v;
        final displayNum = e.displayNumerator;
        final rateNum = e.rateUnit?.split('/').first.trim();
        if (displayNum != null && rateNum != null && displayNum != rateNum) {
          final conv = UnitConverter.convertNumerator(v, displayNum, rateNum);
          if (conv != null) volumeInRateNum = conv.value;
        }
        // area (в rateDen) = volume (в rateNum) / rate (в rateNum/rateDen)
        e.area = double.parse((volumeInRateNum / e.rate).toStringAsFixed(3));
      }
      return e;
    }).toList();
    items.value = [...list];
  }

  void _updateCalculations(int productId, {int? discountBp, int? rubCents, int? finalPriceCents}) {
    final list = items.value.map((e) {
      if (e.productId == productId) {
        final baseCents = e.basePriceCents;
        if (baseCents == 0) {
          e.discountBp = 0;
          e.rubCents = 0;
          e.finalPriceCents = 0;
          return e;
        }

        if (discountBp != null) {
          e.discountBp = discountBp;
          e.finalPriceCents = Money.applyDiscount(baseCents, discountBp);
          e.rubCents = baseCents - e.finalPriceCents!;
        } else if (rubCents != null) {
          e.rubCents = rubCents;
          e.finalPriceCents = baseCents - rubCents;
          e.discountBp = Money.bpFromRub(baseCents, rubCents);
        } else if (finalPriceCents != null) {
          e.finalPriceCents = finalPriceCents;
          e.rubCents = baseCents - finalPriceCents;
          e.discountBp = Money.bpFromRub(baseCents, baseCents - finalPriceCents);
        }
      }
      return e;
    }).toList();
    items.value = [...list];
  }

  void removeItem(int productId) {
    items.value = items.value.where((e) => e.productId != productId).toList();
  }

  void resetItem(int productId) {
    final list = items.value.map((e) {
      if (e.productId == productId) {
        e.discountBp = null;
        e.rubCents = null;
        e.finalPriceCents = null;
        e.area = 1.0;
        e.targetUnit = null;
        if (e.catalogRateUnit != null) e.rateUnit = e.catalogRateUnit;
        if (e.catalogRate != null) e.rate = e.catalogRate!;
      }
      return e;
    }).toList();
    items.value = [...list];
  }

  void resetAll() {
    final list = items.value.map((e) {
      e.discountBp = null;
      e.rubCents = null;
      e.finalPriceCents = null;
      e.area = 1.0;
      e.targetUnit = null;
      if (e.catalogRateUnit != null) e.rateUnit = e.catalogRateUnit;
      if (e.catalogRate != null) e.rate = e.catalogRate!;
      return e;
    }).toList();
    items.value = [...list];
  }

  void clearAll() => items.value = [];

  void reorderItems(int oldIndex, int newIndex) {
    final list = List<CalcItem>.from(items.value);
    if (newIndex > oldIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    items.value = list;
  }
}