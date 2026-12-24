// lib/services/file_format_detector.dart
// import 'package:excel/excel.dart';
import 'package:excel_plus/excel_plus.dart' hide Border;
import 'package:flutter/foundation.dart';
import 'dart:io';

enum FileFormat { catalog, orders, need, unknown }

class FileFormatDetector {
  static Future<FileFormat> detectFormat(String filePath) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final excel = Excel.decodeBytes(bytes);

      bool hasOrderSigns = false;
      bool hasCatalogSigns = false;
      bool hasNeedSigns = false;

      for (final table in excel.tables.keys) {
        final sheet = excel.tables[table];
        if (sheet == null) continue;

        for (int i = 0; i < sheet.rows.length && i < 20; i++) {
          final row = sheet.rows[i];
          if (row.isEmpty) continue;

          final rowStr = row.map((c) => c?.value?.toString().toLowerCase() ?? '').join(' ');

          // Явные маркеры заказов
          if (rowStr.contains('id заказа') || (rowStr.contains('клиент') && rowStr.contains('статус'))) {
            hasOrderSigns = true;
          }

          // Маркеры каталога
          if (rowStr.contains('тип') || rowStr.contains('категор') || rowStr.contains('состав') || rowStr.contains('действующ')) {
            hasCatalogSigns = true;
          }

          // Маркеры потребности
          if (rowStr.contains('потребность') || rowStr.contains('требуется') || 
             (rowStr.contains('наименование') && (rowStr.contains('кол-во') || rowStr.contains('количество')))) {
            hasNeedSigns = true;
          }
        }
      }

      // Приоритет: 
      // 1. Явный бэкап заказов (id заказа)
      // 2. Потребность (если нет признаков каталога)
      // 3. Каталог
      // 4. Потребность (если есть смешанные признаки)
      if (hasOrderSigns) return FileFormat.orders;
      if (hasNeedSigns && !hasCatalogSigns) return FileFormat.need;
      if (hasCatalogSigns) return FileFormat.catalog;
      if (hasNeedSigns) return FileFormat.need;

      return FileFormat.unknown;
    } catch (e) {
      debugPrint('FileFormatDetector error: $e');
      return FileFormat.unknown;
    }
  }
}