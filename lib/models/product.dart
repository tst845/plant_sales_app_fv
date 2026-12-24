// lib/models/product.dart
import 'units.dart';
import '../utils/data_normalizer.dart';
import '../constants/units.dart';
// НОВЫЙ КЛАСС: Модель действующего вещества
class ProductActiveIngredient {
  final String name;
  final double? concentration;
  final String unit;
  // Заполняются в сервисе нормализации (шаг 2):
  final UnitBasis basis;
  final double? normalizedConcentration;
  final bool concentrationIsComparable;

  ProductActiveIngredient({
    required this.name,
    this.concentration,
    this.unit = '',
    this.basis = UnitBasis.unknown,
    this.normalizedConcentration,
    this.concentrationIsComparable = false,
  });
}


class Product {
  final int? id;
  final String name;
  final String category;
  final String? composition;
  final String? manufacturer;
  final String? package;
  final String? consumptionRate;
  final String? rateUnit;  // НОВОЕ: "л/га", "мг", "кг/т"
  final String? formulationType;              // NEW: 'СЭ', 'КС', 'ВДГ'...
  final AggregateState aggregateState;        // NEW: выводится из formulationType
  final double? rateInBaseUnit;               // NEW: норма, приведённая к л/га или кг/га (шаг 2)
  final bool rateUnitIsComparable;            // NEW: можно ли сравнивать норму в аналогах (шаг 2)
  final List<String> unitConflicts;           // NEW: противоречия между источниками единиц (шаг 2)
  final int? priceCents;
  final String? description;
  final List<String> cultures;    
  final List<String> diseases;    
  final List<ProductActiveIngredient> activeIngredients; 

    /// Цена в рублях (десятичная) — для UI/экспорта.
  double? get price => priceCents != null ? priceCents! / 100.0 : null;

  Product({
    this.id,
    required this.name,
    required this.category,
    this.composition,
    this.manufacturer,
    this.package,
    this.consumptionRate,
    this.rateUnit,
    this.formulationType,
    this.aggregateState = AggregateState.unknown,
    this.rateInBaseUnit,
    this.rateUnitIsComparable = false,
    this.unitConflicts = const [],
    int? priceCents,
    @Deprecated('Use priceCents') double? price,
    this.description,
    this.cultures = const [],
    this.diseases = const [],
    this.activeIngredients = const [],
  }) : priceCents = priceCents ?? (price != null ? (price * 100).round() : null);


  factory Product.fromMap(Map<String, dynamic> map, {
    List<String> cultures = const [],
    List<String> diseases = const [],
    List<ProductActiveIngredient> activeIngredients = const [],
  }) {
    return Product(
      id: map['id'] as int?,
      name: map['name'] as String,
      category: map['category'] as String,
      composition: map['composition'] as String?,
      manufacturer: map['manufacturer'] as String?,
      package: DataNormalizer.dedupePackageUnit(map['package'] as String?),
      consumptionRate: DataNormalizer.sanitizeRate(map['consumption_rate'] as String?),
      rateUnit: DataNormalizer.normalizeRateUnit(map['rate_unit'] as String?),
      formulationType: map['formulation_type'] as String?,
      aggregateState: _inferAggregateState(map['formulation_type'] as String?),
      priceCents: (map['price_cents'] as num?)?.toInt(),
      description: map['description'] as String?,
      cultures: cultures,
      diseases: diseases,
      activeIngredients: activeIngredients, 
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'category': category,
      'composition': composition,
      'manufacturer': manufacturer,
      'package': package,
      'consumption_rate': consumptionRate,
      // 'consumption_rate': DataNormalizer.stripUnitsFromRate(consumptionRate),
      'rate_unit': rateUnit,
      'formulation_type': formulationType,
      'price_cents': priceCents,
      'description': description,
    };
  }

  Product copyWith({
    int? id,
    String? name,
    String? category,
    String? composition,
    String? manufacturer,
    String? package,
    String? consumptionRate,
    String? rateUnit,
    String? formulationType,
    AggregateState? aggregateState,
    double? rateInBaseUnit,
    bool? rateUnitIsComparable,
    List<String>? unitConflicts,
    int? priceCents,
    @Deprecated('Use priceCents') double? price,
    String? description,
    List<String>? cultures,
    List<String>? diseases,
    List<ProductActiveIngredient>? activeIngredients, 
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      composition: composition ?? this.composition,
      manufacturer: manufacturer ?? this.manufacturer,
      package: package ?? this.package,
      consumptionRate: consumptionRate ?? this.consumptionRate,
      rateUnit: rateUnit ?? this.rateUnit,
      formulationType: formulationType ?? this.formulationType,
      aggregateState: aggregateState ?? this.aggregateState,
      rateInBaseUnit: rateInBaseUnit ?? this.rateInBaseUnit,
      rateUnitIsComparable: rateUnitIsComparable ?? this.rateUnitIsComparable,
      unitConflicts: unitConflicts ?? this.unitConflicts,
      priceCents: priceCents ?? (price != null ? (price * 100).round() : this.priceCents),
      description: description ?? this.description,
      cultures: cultures ?? this.cultures,
      diseases: diseases ?? this.diseases,
      activeIngredients: activeIngredients ?? this.activeIngredients, 
    );
  }
  /// Норма действующего вещества на гектар (в г/га).
  /// Возвращает null, если пересчёт невозможен (нет нормы или концентрации).
  double? activeIngredientRatePerHa(ProductActiveIngredient ing) {
    if (rateInBaseUnit == null) return null;
    if (!ing.concentrationIsComparable) return null;
    if (ing.normalizedConcentration == null) return null;
    return rateInBaseUnit! * ing.normalizedConcentration!;
  }

  /// Единица фасовки/цены по агрегатному состоянию (fallback — по строке package).
  String derivePackageUnit() {
    switch (aggregateState) {
      case AggregateState.liquid: return 'л';
      case AggregateState.solid:  return 'кг';
      case AggregateState.tablet: return 'таб.';
      case AggregateState.unknown: break;
    }
    if (package != null) {
      final lower = package!.toLowerCase();
      if (lower.contains('кг')) return 'кг';
      if (lower.contains('мл')) return 'мл';
      if (lower.contains('л')) return 'л';
      if (lower.contains('г')) return 'г';
      if (lower.contains('таб')) return 'таб.';
      if (lower.contains('шт')) return 'шт.';
    }
    return 'л';
  }

}

AggregateState _inferAggregateState(String? formulationType) {
  if (formulationType == null) return AggregateState.unknown;
  final f = formulationType.toUpperCase();
  if (f == UnitConstants.stateLiquid) return AggregateState.liquid;
  if (f == UnitConstants.stateSolid)  return AggregateState.solid;
  if (f == UnitConstants.stateTablet) return AggregateState.tablet;
  if (UnitConstants.liquidFormulations.contains(f)) return AggregateState.liquid;
  if (UnitConstants.solidFormulations.contains(f))  return AggregateState.solid;
  if (UnitConstants.tabletFormulations.contains(f)) return AggregateState.tablet;
  return AggregateState.unknown;
}

