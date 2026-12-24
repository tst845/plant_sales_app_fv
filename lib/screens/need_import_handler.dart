// lib/screens/need_import_handler.dart
import 'dart:io';
// import 'package:excel/excel.dart' hide Border;
import 'package:excel_plus/excel_plus.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../models/need_item.dart';
import '../services/need_import_service.dart';
import 'need_collector_screen.dart';
import 'need_mapping_screen.dart';

class NeedImportHandler {
  /// Запускает процесс импорта. Если [filePath] передан (внешний импорт), 
  /// FilePicker не вызывается.
  static Future<void> start(BuildContext context, {String? filePath}) async {
    try {
      String? path = filePath;
      if (path == null) {
        final result = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx']);
        if (result == null || result.isEmpty) return;
        path = result.first.path;
      }
      if (path == null) return;

      final bytes = await File(path).readAsBytes();
      Excel excel;
      try {
        excel = Excel.decodeBytes(bytes);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ошибка чтения файла. Возможно, он поврежден.'), backgroundColor: Colors.red),
          );
        }
        return;
      }

      final parsedSheets = NeedImportService.parseExcel(excel);
      if (parsedSheets.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось найти шапку таблицы.'), backgroundColor: Colors.red),
          );
        }
        return;
      }

      if (!context.mounted) return;
      
      // Выбор листов
      final selectedSheets = await _showSheetSelectionDialog(context, parsedSheets);
      if (selectedSheets == null || selectedSheets.isEmpty) return;

      final filteredSheets = parsedSheets.where((s) => selectedSheets.contains(s['sheetName'])).toList();

      if (!context.mounted) return;
      // Выбор колонок
      final importedItems = await Navigator.push<List<NeedItem>>(
        context,
        MaterialPageRoute(builder: (context) => NeedMappingScreen(parsedSheets: filteredSheets)),
      );
      
      if (importedItems == null || importedItems.isEmpty) return;
      if (!context.mounted) return;

      // Экран ввода
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => NeedCollectorScreen(mode: MassInputMode.need, initialItems: importedItems)),
      );
    } catch (e, st) {
      debugPrint('NeedImportHandler error: $e\n$st');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка импорта: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  static Future<List<String>?> _showSheetSelectionDialog(BuildContext context, List<Map<String, dynamic>> parsedSheets) async {
    final selected = <String>{parsedSheets.first['sheetName']};
    return await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Выбор листов'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Выберите листы для импорта:', style: TextStyle(color: Colors.grey)),
                const SizedBox(height: 8),
                ...parsedSheets.map((s) {
                  final name = s['sheetName'] as String;
                  final rowCount = (s['dataRows'] as List).length;
                  return CheckboxListTile(
                    title: Text(name),
                    subtitle: Text('$rowCount строк'),
                    value: selected.contains(name),
                    onChanged: (v) {
                      setModalState(() {
                        if (v == true) { selected.add(name); } else { selected.remove(name); }
                      });
                    },
                  );
                }),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('Отмена')),
            ElevatedButton(
              onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, selected.toList()),
              child: const Text('Далее'),
            ),
          ],
        ),
      ),
    );
  }
}