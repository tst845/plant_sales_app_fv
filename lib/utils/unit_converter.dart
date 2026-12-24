// lib/utils/unit_converter.dart

/// Результат конверсии: значение и его единица.
/// Если конверсия невозможна — возвращается null.
class ConvertedValue {
  final double value;
  final String unit;
  const ConvertedValue(this.value, this.unit);
}

class UnitConverter {
  UnitConverter._();

  // ===== Семейства единиц =====
  static const Set<String> _volumeNumerators = {'л', 'мл'};
  static const Set<String> _massNumerators   = {'кг', 'г', 'мг'};
  static const Set<String> _countNumerators  = {'таб.', 'таб', 'шт.', 'шт'};

  static const Set<String> _areaDenominators   = {'га', 'м²', 'сотка', 'сот'};
  static const Set<String> _massDenominators   = {'т', 'кг', 'ц', 'г'};
  static const Set<String> _volumeDenominators = {'м³', 'л', 'мл'};
  static const Set<String> _countDenominators  = {'лунка', 'гнездо'};

  // Коэффициенты приведения к "базовой" единице семейства.
  // Для числителей: базовая — самая крупная (л, кг, таб.). Число = во сколько базовых единиц входит 1 данной.
  static const Map<String, double> _numeratorToBase = {
    'л': 1.0, 'мл': 0.001,
    'кг': 1.0, 'г': 0.001, 'мг': 0.000001,
    'таб.': 1.0, 'таб': 1.0, 'шт.': 1.0, 'шт': 1.0,
  };

  // Для знаменателей: базовая — самая мелкая в семействе или самая удобная.
  // Берём "физические" базовые: м² для площади, кг для массы, л для объёма.
  // Число = сколько базовых единиц в 1 данной.
  static const Map<String, double> _denominatorToBase = {
    'га': 10000.0, 'м²': 1.0, 'сотка': 100.0, 'сот': 100.0,
    'т': 1000.0, 'кг': 1.0, 'ц': 100.0, 'г': 0.001,
    'м³': 1000.0, 'л': 1.0, 'мл': 0.001,
    'лунка': 1.0, 'гнездо': 1.0,
  };

  // ===== Проверки =====

  /// Одна ли это семья числителей (объём / масса / счёт).
  static bool sameNumeratorFamily(String a, String b) {
    final na = _normalize(a);
    final nb = _normalize(b);
    if (_volumeNumerators.contains(na) && _volumeNumerators.contains(nb)) return true;
    if (_massNumerators.contains(na) && _massNumerators.contains(nb)) return true;
    if (_countNumerators.contains(na) && _countNumerators.contains(nb)) return true;
    return false;
  }

  /// Одна ли это семья знаменателей (площадь / масса / объём / счёт).
  static bool sameDenominatorFamily(String a, String b) {
    final na = _normalize(a);
    final nb = _normalize(b);
    if (_areaDenominators.contains(na) && _areaDenominators.contains(nb)) return true;
    if (_massDenominators.contains(na) && _massDenominators.contains(nb)) return true;
    if (_volumeDenominators.contains(na) && _volumeDenominators.contains(nb)) return true;
    if (_countDenominators.contains(na) && _countDenominators.contains(nb)) return true;
    return false;
  }

  // ===== Конверсии одной части =====

  /// Конвертирует значение из одной единицы числителя в другую.
  /// Возвращает null, если семейства разные.
  static ConvertedValue? convertNumerator(double value, String from, String to) {
    if (!sameNumeratorFamily(from, to)) return null;
    final f = _normalize(from);
    final t = _normalize(to);
    final fBase = _numeratorToBase[f];
    final tBase = _numeratorToBase[t];
    if (fBase == null || tBase == null) return null;
    return ConvertedValue(value * fBase / tBase, to);
  }

  /// Конвертирует значение из одной единицы знаменателя в другую.
  static ConvertedValue? convertDenominator(double value, String from, String to) {
    if (!sameDenominatorFamily(from, to)) return null;
    final f = _normalize(from);
    final t = _normalize(to);
    final fBase = _denominatorToBase[f];
    final tBase = _denominatorToBase[t];
    if (fBase == null || tBase == null) return null;
    return ConvertedValue(value * fBase / tBase, to);
  }

  // ===== Комплексная единица "числитель/знаменатель" =====

  /// Конвертирует значение из одной полной единицы (например, "мл/м²") в другую ("л/га").
  /// Возвращает null, если хотя бы одна часть несовместима по семейству.
  static ConvertedValue? convertRate(double value, String fromUnit, String toUnit) {
    final fp = _splitUnit(fromUnit);
    final tp = _splitUnit(toUnit);
    if (fp == null || tp == null) return null;
    final num = convertNumerator(value, fp.$1, tp.$1);
    if (num == null) return null;
    final den = convertDenominator(1.0, fp.$2, tp.$2);
    if (den == null) return null;
    // value [fromNum/fromDen] = value * (toNum per fromNum) * (fromDen per toDen) ...
    // Правильно: value * (fromNum -> base) / (toNum -> base) — это num.
    // Знаменатель: 1 л/га = 1 л на га. Если в м², то 1 л/м² = 10000 л/га.
    // value (fromNum/fromDen) → X (toNum/toDen):
    //   X = value * (fromNum / toNum) / (fromDen / toDen)
    //   = value * (numerator_ratio) / (denominator_ratio)
    // numerator_ratio = fromNum_toBase / toNum_toBase = num.value / value (если value != 0)
    // denominator_ratio = fromDen_toBase / toDen_toBase = den.value / 1.0 (при den.convert(1))
    final numRatio = value == 0 ? 1.0 : num.value / value;
    final denRatio = den.value; // сколько fromDen в 1 toDen
    return ConvertedValue(value * numRatio / denRatio, toUnit);
  }

  /// Разбивает "л/га" на ("л", "га"). Возвращает null если нет '/'.
  static (String, String)? _splitUnit(String unit) {
    final idx = unit.indexOf('/');
    if (idx < 0) return null;
    final num = unit.substring(0, idx).trim();
    final den = unit.substring(idx + 1).trim();
    if (num.isEmpty || den.isEmpty) return null;
    return (num, den);
  }

  // ===== Доступные единицы для пересчёта =====

  /// Список единиц, в которые можно пересчитать данную полную единицу.
  /// Сюда попадают все комбинации (числитель × знаменатель), где обе части в своих семействах.
  /// Единица не включается, если это точное совпадение с исходной.
  static List<String> availableConversions(String rateUnit) {
    final parts = _splitUnit(rateUnit);
    if (parts == null) return [];
    final (fromNum, fromDen) = parts;

    final numOptions = _numeratorOptionsFor(fromNum);
    final denOptions = _denominatorOptionsFor(fromDen);

    // Счётные единицы в знаменателе не пересчитываются (лунка/гнездо — только смена)
    if (_countDenominators.contains(_normalize(fromDen))) {
      return [];  // пересчёт заблокирован
    }

    final result = <String>[];
    for (final n in numOptions) {
      for (final d in denOptions) {
        final unit = '$n/$d';
        if (unit == rateUnit) continue;
        result.add(unit);
      }
    }
    return result;
  }

  static List<String> _numeratorOptionsFor(String from) {
    final n = _normalize(from);
    if (_volumeNumerators.contains(n)) return ['л', 'мл'];
    if (_massNumerators.contains(n)) return ['кг', 'г', 'мг'];
    if (_countNumerators.contains(n)) return [];  // счётные не пересчитываем
    return [n];
  }

  static List<String> _denominatorOptionsFor(String from) {
    final n = _normalize(from);
    if (_areaDenominators.contains(n)) return ['га', 'м²', 'сотка'];
    if (_massDenominators.contains(n)) return ['т', 'кг', 'ц'];
    if (_volumeDenominators.contains(n)) return ['м³', 'л'];
    if (_countDenominators.contains(n)) return [];  // заблокировано
    return [n];
  }

  // ===== Нормализация =====

  static String _normalize(String unit) {
    return unit.trim().toLowerCase().replaceAll(' ', '');
  }
}