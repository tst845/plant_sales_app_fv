// lib/utils/money.dart

/// Утилиты для работы с деньгами: хранение в копейках (int),
/// проценты в базисных пунктах (int, 1% = 100 bp),
/// банковское округление (half-even).
class Money {
  Money._();

  /// Банковское округление double → int.
  static int roundHalfEven(double v) {
    final floor = v.floor();
    final diff = v - floor;
    if (diff < 0.5) return floor;
    if (diff > 0.5) return floor + 1;
    return floor.isEven ? floor : floor + 1;
  }

  /// Банковское округление целочисленного деления numerator / denominator.
  static int roundHalfEvenDiv(int numerator, int denominator) {
    final sign = (numerator < 0) != (denominator < 0) ? -1 : 1;
    final n = numerator.abs();
    final d = denominator.abs();
    final q = n ~/ d;
    final r = n % d;
    if (2 * r < d) return sign * q;
    if (2 * r > d) return sign * (q + 1);
    return sign * (q.isEven ? q : q + 1);
  }

  /// Парсит "1234,56" → 123456 (копейки). null при пустом или невалидном.
  static int? parseCents(String? s) {
    if (s == null) return null;
    final t = s.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    final d = double.tryParse(t);
    if (d == null) return null;
    return roundHalfEven(d * 100);
  }

  /// Парсит "5,5" → 550 (bp). null при пустом или невалидном.
  static int? parseBp(String? s) {
    if (s == null) return null;
    final t = s.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    final d = double.tryParse(t);
    if (d == null) return null;
    return roundHalfEven(d * 100);
  }

  /// Форматирует копейки как "1234,56".
  static String formatCents(int? cents) {
    if (cents == null) return '';
    final neg = cents < 0;
    final a = cents.abs();
    final rub = a ~/ 100;
    final kop = a % 100;
    return '${neg ? '-' : ''}$rub,${kop.toString().padLeft(2, '0')}';
  }

  /// Форматирует bp как "5" / "5,5" / "5,56".
  static String formatBp(int? bp) {
    if (bp == null) return '';
    if (bp == 0) return '0';
    final neg = bp < 0;
    final a = bp.abs();
    final whole = a ~/ 100;
    final frac = a % 100;
    String result;
    if (frac == 0) {
      result = whole.toString();
    } else if (frac % 10 == 0) {
      result = '$whole,${frac ~/ 10}';
    } else {
      result = '$whole,${frac.toString().padLeft(2, '0')}';
    }
    return neg ? '-$result' : result;
  }

  /// Применить скидку (в bp) к базовой цене (в копейках).
  /// Отрицательные bp — наценка.
  static int applyDiscount(int baseCents, int discountBp) {
    return roundHalfEvenDiv(baseCents * (10000 - discountBp), 10000);
  }

  /// Рассчитать bp скидки по сумме скидки (в копейках).
  static int bpFromRub(int baseCents, int rubCents) {
    if (baseCents == 0) return 0;
    return roundHalfEvenDiv(rubCents * 10000, baseCents);
  }

// Отображение пробелов между разрядами: 10000000 -> 10 000 000
  static String formatCentsWithSeparators(int? cents) {
    if (cents == null) return '';
    final formatted = formatCents(cents); // "12578600,00"
    final parts = formatted.split(',');
    final rub = parts[0];
    final kop = parts.length > 1 ? parts[1] : '00';
    final sign = rub.startsWith('-') ? '-' : '';
    final digits = sign.isEmpty ? rub : rub.substring(1);
    final buffer = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
      buffer.write(digits[i]);
    }
    return '$sign$buffer,$kop';
  } 
}