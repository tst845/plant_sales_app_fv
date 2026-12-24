// lib/services/need_import_service.dart
// import 'package:excel/excel.dart' hide Border;
import 'package:excel_plus/excel_plus.dart' hide Border;
import '../models/need_item.dart';
import '../utils/data_normalizer.dart';
import '../constants/units.dart';
import '../utils/formula_guard.dart';
import '../utils/money.dart';

class NeedImportService {
  // Корни слов для поиска шапки
  static const Map<String, List<String>> _headerRoots = {
    'name': ['назван', 'наимен', 'препар', 'продукт', 'удобрен', 'номенкл',
              'потреб', // ← «Потребность»
              'средств', 'сзр', // ← «Средство», «СЗР»
      ],
    'type': ['тип', 'категор', 'группа','характ','действ','вид'],
    'rate': ['норм', 'расход', 'дозир', 'норматив'],
    'area': ['площ', 'га','гектар','поле','сад',],
    'quantity': ['кол', 'объем', 'объём', 'требует', 'потреб', 'нужно'],
    'unit': ['ед', 'изм', 'единиц',],
    'price': ['цен', 'стоим', 'руб', 'прайс', 'стоимост'],
  };

  /// Возвращает список листов с распознанными заголовками и «сырыми» данными.
  static List<Map<String, dynamic>> parseExcel(Excel excel) {
    final result = <Map<String, dynamic>>[];

    for (final sheetName in excel.tables.keys) {
      final sheet = excel.tables[sheetName];
      if (sheet == null) continue;
      if (sheet.rows.isEmpty) continue; // совсем пустые листы пропускаем

      final headerInfo = _findHeaderRow(sheet);

      if (headerInfo != null) {
        // Шапка распознана
        final dataRows = sheet.rows.sublist(headerInfo['rowIndex'] + 1);
        result.add({
          'sheetName': sheetName,
          'hasHeader': true,
          'headerRowIndex': headerInfo['rowIndex'],
          'headers': headerInfo['headers'],
          'dataRows': dataRows,
        });
      } else {
        // Шапка не распознана — отдаём первые строки как «данные» и generic-заголовки
        final maxCols = sheet.rows.map((r) => r.length).fold<int>(0, (m, c) => c > m ? c : m);
      
        final guessedHeaders = List<String>.generate(maxCols, (colIdx) {
          // Ищем первое непустое значение в этой колонке
          for (var row in sheet.rows) {
            if (colIdx < row.length && row[colIdx] != null) {
              final val = row[colIdx]!.value?.toString().trim() ?? '';
              if (val.isNotEmpty) return val;
            }
          }
          return 'Колонка ${colIdx + 1}'; // Fallback
        });

        result.add({
          'sheetName': sheetName,
          'hasHeader': false,
          'headerRowIndex': -1,
          'headers': guessedHeaders, // <-- Используем угаданные заголовки
          'dataRows': sheet.rows,
        });
      }
    }
    return result;
  }

  /// Удаляет дубликаты по имени (без учёта регистра), оставляя ПЕРВОЕ вхождение.
  /// Возвращает (уникальные items, список отброшенных имён для предупреждения).
  static (List<NeedItem>, List<String>) deduplicateAcrossSheets(List<NeedItem> items) {
    final seen = <String>{};
    final unique = <NeedItem>[];
    final duplicates = <String>[];

    for (var item in items) {
      final key = DataNormalizer.normalizeProductNameKey(item.rawName);
      if (key.isEmpty) continue;
      if (seen.contains(key)) {
        duplicates.add(item.rawName);
      } else {
        seen.add(key);
        unique.add(item);
      }
    }
    return (unique, duplicates);
  }

  /// Ищет строку-шапку по весам. Возвращает `{'rowIndex': int, 'headers': List<String>}` или null.
  static Map<String, dynamic>? _findHeaderRow(Sheet sheet) {
    int bestScore = 0;
    int headerRowIndex = -1;
    List<String> bestHeaders = [];

    for (int i = 0; i < sheet.rows.length && i < 30; i++) {
      final row = sheet.rows[i];
      if (row.isEmpty) continue;

      int score = 0;
      final rowHeaders = <String>[];

      for (final cell in row) {
        
        if (cell?.value is FormulaCellValue) {
            rowHeaders.add(''); // не считаем формулу заголовком
            continue;
          }
        // Заменяем переносы строк на пробелы и убираем лишние
        final rawText = (cell?.value?.toString() ?? '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
        rowHeaders.add(rawText);
        final lower = rawText.toLowerCase();

        if (lower.isEmpty) continue;

        // Проверяем каждый корень
        for (var entry in _headerRoots.entries) {
          if (entry.value.any((root) => lower.contains(root))) {
            score++;
            break; // Считаем ячейку один раз
          }
        }
      }

      if (score > bestScore) {
        // Проверяем, что под этой строкой есть хотя бы 2 непустые строки данных
        int dataBelow = 0;
        for (int j = i + 1; j < sheet.rows.length && j < i + 5; j++) {
          final belowRow = sheet.rows[j];
          final nonEmpty = belowRow.where((c) => (c?.value?.toString().trim().isNotEmpty) ?? false).length;
          if (nonEmpty >= 2) dataBelow++;
        }
        
        if (dataBelow >= 2) {
          bestScore = score;
          headerRowIndex = i;
          bestHeaders = rowHeaders;
        }
      }
    }

    // Минимальный порог — 3 совпадения
    if (bestScore < 3 || headerRowIndex == -1) return null;

    return {
      'rowIndex': headerRowIndex,
      'headers': bestHeaders,
    };
  }

  /// Преобразует строки листа в список NeedItem на основе сопоставления колонок.
  /// [columnMapping] — словарь вида {'name': 0, 'type': 2, 'rate': -1, ...}
  static List<NeedItem> buildItems(
    List<dynamic> dataRows,
    Map<String, int?> columnMapping, {
    String sheetName = '',
    bool readFormulas = true,
    Set<String> clearFormulaCells = const {},
  }) {
    final items = <NeedItem>[];
    int rowCount = 0;

    for (int i = 0; i < dataRows.length; i++) {
      if (rowCount >= 100) {
        if (items.isNotEmpty) {
          items.first.warning = 'Импорт ограничен 100 позициями. Остальные строки проигнорированы.';
        }
        break;
      }
      final row = dataRows[i];
      if (row == null || row.isEmpty) continue;

      String getCell(String field) {
        final idx = columnMapping[field] ?? -1;
        if (idx == -1 || idx >= row.length) return '';
        final v = FormulaGuard.readCellText(
          row[idx],
          readFormulas: readFormulas,
          clearCells: clearFormulaCells,
          sheetName: sheetName,
          rowIndex: i,
          colIndex: idx,
        );
        return (v ?? '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
      }

      final rawName = DataNormalizer.normalizeProductNameDisplay(getCell('name'));
      if (rawName.isEmpty) continue;

      final lowerName = rawName.toLowerCase().trim();
      if (lowerName.startsWith('итого') || lowerName.startsWith('всего')) continue;

      const headerWords = [
        'наимен', 'назв', 'преп', 'прод',
        'удобр', 'средст', 'сзр', 'номен',
      ];
      if (headerWords.any((w) => lowerName == w || lowerName.startsWith('$w '))) continue;

      double? parseNumber(String text) {
        final t = text.trim();
        if (t.isEmpty) return null;
        final cleaned = t
            .replaceAll(RegExp(r'[\s\u00A0\u202F]+'), '')
            .replaceAll(',', '.');
        final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(cleaned);
        if (match == null) return null;
        return double.tryParse(match.group(0)!);
      }

      final unitColIdx = columnMapping['unit'] ?? -1;
      final rateCell = getCell('rate');
      String? rateUnit;
      if (unitColIdx != -1) {
        rateUnit = _resolveRateUnit(getCell('unit'));
      } else {
        final extracted = DataNormalizer.extractRateUnit(rateCell);
        rateUnit = extracted != null ? _resolveRateUnit(extracted) : null;
      }

      final typeCell = getCell('type');
      final priceDouble = parseNumber(getCell('price'));
      final item = NeedItem(
        rawName: rawName,
        oldRawName: rawName,
        type: typeCell.isNotEmpty ? DataNormalizer.normalizeProductType(typeCell) : null,
        rate: parseNumber(rateCell),
        rateUnit: rateUnit,
        area: parseNumber(getCell('area')),
        quantity: parseNumber(getCell('quantity')),
        priceCents: priceDouble != null ? Money.roundHalfEven(priceDouble * 100) : null,
      );

      items.add(item);
      rowCount++;
    }
    return items;
  }
    /// Приводит сырую единицу из Excel к полной ('л' → 'л/га', 'мл/м²' → 'мл/м²').
  /// Возвращает null, если единица неоднозначна, не распознана или не входит
  /// в список известных приложению (UnitConstants.rateUnits).
  static String? _resolveRateUnit(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Неоднозначные ('кг(л)/га') — не принимаем, пользователь выберет вручную
    if (DataNormalizer.isAmbiguousUnit(trimmed)) return null;

    final lower = trimmed.toLowerCase().replaceAll(' ', '');
    String candidate;
    if (!lower.contains('/') && !UnitConstants.nonStandardUnits.contains(lower)) {
      // Только числитель ('л', 'кг', 'мл') — добавляем /га
      candidate = '$trimmed/га';
    } else {
      candidate = trimmed;
    }

    final normalized = DataNormalizer.normalizeRateUnit(candidate);
    if (normalized == null) return null;

    // Принимаем известные полные единицы и нестандартные (шт/таб.)
    if (!UnitConstants.rateUnits.contains(normalized) &&
        !UnitConstants.nonStandardUnits.contains(normalized)) {
      return null;
    }
    return normalized;
  }



}