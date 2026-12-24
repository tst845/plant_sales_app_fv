// lib/utils/formula_guard.dart
import 'package:flutter/material.dart';
import 'package:excel_plus/excel_plus.dart';

/// Одна найденная формула (или ошибка чтения формулы).
class FormulaIssue {
  final String sheetName;
  final String columnLabel;
  final int rowNumber;       // 1-based номер строки в dataRows
  final String formula;
  final String? cachedText;  // вычисленное значение из файла (или null)
  final String? productName; // для примера в диалоге
  final bool isError;        // cachedValue null или строка ошибки Excel
  final int colIndex;


  FormulaIssue({
    required this.sheetName,
    required this.columnLabel,
    required this.rowNumber,
    required this.formula,
    this.cachedText,
    this.productName,
    this.isError = false,
    required this.colIndex,
  });
}

/// Решение пользователя по формулам.
class FormulaDecision {
  final bool readValues;
  final Set<String> clearCells; // ключи: 'sheet|rowIndex|colIndex' (0-based)

  FormulaDecision({required this.readValues, required this.clearCells});
}

class FormulaGuard {
  static const _errorPattern =
      r'^#(DIV/0!|VALUE!|REF!|N/A|NAME\?|NUM!|NULL!|ERROR!)$';

  /// Ключ для clearCells.
  static String cellKey(String sheetName, int rowIndex, int colIndex) =>
      '$sheetName|$rowIndex|$colIndex';

  /// Единая точка чтения ячейки с учётом формул и clearCells.
  static String? readCellText(
    Data? cell, {
    required bool readFormulas,
    Set<String>? clearCells,
    String? sheetName,
    int? rowIndex,
    int? colIndex,
  }) {
    if (cell == null) return null;

    if (clearCells != null &&
        sheetName != null &&
        rowIndex != null &&
        colIndex != null &&
        clearCells.contains(cellKey(sheetName, rowIndex, colIndex))) {
      return null;
    }

    final v = cell.value;
    if (v is FormulaCellValue) {
      if (!readFormulas) return null;
      final cached = v.cachedValue;
      if (cached == null || cached.isEmpty) return null;
      if (RegExp(_errorPattern, caseSensitive: false).hasMatch(cached.trim())) {
        return null;
      }
      return cached;
    }

    if (v is CellErrorValue) {
      return null;
    }

    return v?.toString();
  }

  /// Сканирует выбранные колонки строк на наличие формул.
  static List<FormulaIssue> scanRows(
    List<dynamic> dataRows, {
    required String sheetName,
    required Map<String, int?> selectedColumns,
    required List<String> headerLabels,
    int? nameColumnIndex,
  }) {
    final issues = <FormulaIssue>[];

    for (final entry in selectedColumns.entries) {
      final colIdx = entry.value;
      if (colIdx == null || colIdx < 0) continue;
      final colLabel = (colIdx < headerLabels.length && headerLabels[colIdx].trim().isNotEmpty)
          ? headerLabels[colIdx].trim()
          : 'Колонка ${colIdx + 1}';

      for (int i = 0; i < dataRows.length; i++) {
        final row = dataRows[i];
        if (row == null) continue;
        final rowList = row as List<Data?>?;
        if (rowList == null || colIdx >= rowList.length) continue;
        final cell = rowList[colIdx];
        if (cell == null) continue;
        final v = cell.value;
        if (v is FormulaCellValue) {
          final cached = v.cachedValue;
          final isError = cached == null ||
              cached.isEmpty ||
              RegExp(_errorPattern, caseSensitive: false).hasMatch(cached.trim());
          String? productName;
          if (nameColumnIndex != null &&
              nameColumnIndex >= 0 &&
              nameColumnIndex < rowList.length) {
            final nameVal = rowList[nameColumnIndex]?.value?.toString().trim();
            if (nameVal != null && nameVal.isNotEmpty) productName = nameVal;
          }
          issues.add(FormulaIssue(
            sheetName: sheetName,
            columnLabel: colLabel,
            rowNumber: i + 1,
            formula: v.formula,
            cachedText: cached,
            productName: productName,
            isError: isError,
            colIndex: colIdx
          ));
        }
      }
    }

    return issues;
  }

  /// Диалог: показывает найденные формулы, спрашивает решение.
  /// Возвращает null, если пользователь нажал «Отмена».
  static Future<FormulaDecision?> showFormulaDialog(
    BuildContext context,
    List<FormulaIssue> issues,
  ) async {
    if (issues.isEmpty) return FormulaDecision(readValues: true, clearCells: {});

    // Группируем по листу + колонке
    final groups = <String, List<FormulaIssue>>{};
    for (final it in issues) {
      final key = '${it.sheetName}::${it.columnLabel}';
      groups.putIfAbsent(key, () => []).add(it);
    }

    bool readValues = true;
    bool clearErrors = true;

    return showDialog<FormulaDecision>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final groupWidgets = <Widget>[];
          for (final entry in groups.entries) {
            final list = entry.value;
            final first = list.first;
            final preview = list.take(3).toList();
            groupWidgets.add(Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${first.sheetName}: Колонка «${first.columnLabel}»',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  ...preview.map((it) {
                    final example = it.productName != null
                        ? '${it.productName}: ${it.cachedText ?? "—"}'
                        : (it.cachedText ?? '—');
                    final errMark = it.isError ? ' ⚠' : '';
                    return Padding(
                      padding: const EdgeInsets.only(left: 8, bottom: 2),
                      child: Text(
                        '${it.formula} → $example$errMark',
                        style: TextStyle(
                          fontSize: 12,
                          color: it.isError ? Colors.red.shade700 : Colors.black87,
                        ),
                      ),
                    );
                  }),
                  if (list.length > 3)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 2),
                      child: Text(
                        '... и ещё ${list.length - 3}',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                ],
              ),
            ));
          }

          return AlertDialog(
            title: const Text('Найдены формулы Excel', style: TextStyle(fontSize: 16)),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'В выбранных колонках найдены формулы. Как с ними поступить?',
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    ...groupWidgets,
                    const Divider(),
                    CheckboxListTile(
                      title: const Text('Обнулить ячейки с ошибками формул'),
                      value: clearErrors,
                      onChanged: (v) => setDialogState(() => clearErrors = v ?? true),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                    RadioListTile<bool>(
                      title: const Text('Читать вычисленные значения'),
                      value: true,
                      groupValue: readValues,
                      onChanged: (v) => setDialogState(() => readValues = v ?? true),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                    RadioListTile<bool>(
                      title: const Text('Игнорировать вычисленные значения'),
                      value: false,
                      groupValue: readValues,
                      onChanged: (v) => setDialogState(() => readValues = v ?? false),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, null),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () {
                  final clearCells = <String>{};
                  if (clearErrors) {
                    for (final it in issues) {
                      if (it.isError) {
                        clearCells.add(cellKey(it.sheetName, it.rowNumber - 1, it.colIndex));
                        // Позже мы заменим на реальный colIndex при сканировании,
                        // либо будем использовать ключ без colIndex:
                      }
                    }
                  }
                  // Для простоты: если clearErrors, обнуляем ВСЕ проблемные ячейки,
                  // пересобирая ключи по факту (см. правку scanRows ниже — там есть colIndex).
                  Navigator.pop(
                    ctx,
                    FormulaDecision(readValues: readValues, clearCells: clearCells),
                  );
                },
                child: const Text('Подтвердить'),
              ),
            ],
          );
        },
      ),
    );
  }
}