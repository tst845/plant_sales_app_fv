// lib/constants/units.dart
class UnitConstants {
  // ========== Служебные агрегатные состояния ==========
  static const String stateLiquid = 'LIQUID';
  static const String stateSolid  = 'SOLID';
  static const String stateTablet = 'TABLET';

  // ========== Препаративные формы по агрегатному состоянию ==========
  static const Set<String> liquidFormulations = {
    'СЭ', 'КЭ', 'КС', 'ВР', 'ВЭ', 'МЭ', 'МД', 'ВРП', 'МКЭ', 'СК', 'ВД', 'СМЭ', 'ВРК', 'ВС',
  };
  static const Set<String> solidFormulations = {
    'ВДГ', 'ВРГ', 'СП', 'Г', 'ВГ',
  };
  static const Set<String> tabletFormulations = {
    'ТАБ', 'ТПС', 'ПС',
  };
  static const Set<String> allFormulations = {
    ...liquidFormulations, ...solidFormulations, ...tabletFormulations,
  };

  // ========== Списки единиц для UI ==========
  /// Единицы нормы расхода (числитель/знаменатель)
  static const List<String> rateUnits = [
    'л/га', 'кг/га', 'г/га', 'мг/га', 'мл/га',
    'л/т',  'кг/т',  'г/т',  'мл/т',
    'л/м²', 'мл/м²', 'кг/м²', 'г/м²',
    'г/м³', 'мл/м³', 'кг/м³',
    'таб./га', 'шт./га',
    'таб./лунка', 'шт./лунка', 'таб./гнездо',
  ];

  /// Единицы фасовки
  static const List<String> packageUnits = [
    'л', 'мл', 'кг', 'г', 'мг', 'шт', 'таб.', 'м',
  ];

  /// Единицы концентрации ДВ в составе
  static const List<String> ingredientUnits = [
    'г', 'мг', 'кг', 'л', 'мл',
    'г/л', 'мг/л', 'г/кг', 'мг/кг',
    'г/таб.', 'мг/таб.',
    '%', 'мл/л',
  ];

  // ========== Алиасы единиц (для нормализации) ==========
  /// Числители: полное название → сокращение
  static const Map<String, String> numeratorAliases = {
    'миллиграмм': 'мг',
    'миллилитр':  'мл',
    'килограмм':  'кг',
    'грамм':      'г',
    'гр':         'г',
    'литр':       'л',
  };

  /// Знаменатели: варианты записи → канонический вид
  static const Map<String, String> denominatorAliases = {
    // Объём
    'м3':      'м³',
    'куб.м':   'м³',
    'куб.м.':  'м³',
    'кубм':    'м³',
    'м^3':     'м³',
    // Площадь
    'м2':      'м²',
    'кв.м':    'м²',
    'кв.м.':   'м²',
    'квм':     'м²',
    'м^2':     'м²',
    'кв. м':   'м²',
    // Гектар
    'га':      'га',
    // Тонна
    'т':       'т',
    'тн':      'т',
    // Лунка / гнездо
    'лунка':   'лунка',
    'лунку':   'лунка',
    'гнездо':  'гнездо',
    'гнезда':  'гнездо',
  };

  /// Нестандартные единицы (не получают автоматически /га)
  static const Set<String> nonStandardUnits = {
    'таб.', 'таб', 'шт.', 'шт',
  };
}