// lib/screens/need_mapping_screen.dart
import 'package:flutter/material.dart';
import '../models/need_item.dart';
import '../services/need_import_service.dart';
import '../utils/formula_guard.dart';

class NeedMappingScreen extends StatefulWidget {
  /// Список распознанных листов из NeedImportService.parseExcel()

  const NeedMappingScreen({super.key, required this.parsedSheets});
  final List<Map<String, dynamic>> parsedSheets;

  @override
  State<NeedMappingScreen> createState() => _NeedMappingScreenState();
}

class _NeedMappingScreenState extends State<NeedMappingScreen> {
  // Храним выбранные индексы колонок для каждого листа
  // Формат: { индекс_листа: { 'name': 0, 'rate': 2, ... } }
  final Map<int, Map<String, int?>> _mappings = {};

  static const List<String> _fields = [
    'name', 'type', 'rate', 'unit', 'area', 'quantity', 'price'
  ];

  static const Map<String, String> _labels = {
    'name': 'Наименование (обязательно)',
    'type': 'Тип препарата',
    'rate': 'Норма расхода',
    'unit': 'Единица измерения нормы',
    'area': 'Площадь / объём',
    'quantity': 'Количество',
    'price': 'Цена',
  };

  @override
  void initState() {
    super.initState();
    _initMappings();
  }

  void _initMappings() {
    for (int i = 0; i < widget.parsedSheets.length; i++) {
      final headers = List<String>.from(widget.parsedSheets[i]['headers']);
      final autoMap = <String, int?>{};
      
      // Инициализируем все поля как null
      for (var f in _fields) { autoMap[f] = null; }

      // Простой алгоритм автоопределения
      for (int col = 0; col < headers.length; col++) {
        final h = headers[col].toLowerCase().trim();
        if (h.isEmpty) continue;
        
        if ((h.contains('назван') || h.contains('наимен') || h.contains('препар') || h.contains('продукт')) && autoMap['name'] == null) autoMap['name'] = col;
        if ((h.contains('тип') || h.contains('категор')) && autoMap['type'] == null) autoMap['type'] = col;
        if ((h.contains('норм') || h.contains('расход')) && autoMap['rate'] == null) autoMap['rate'] = col;
        if ((h.contains('площ') || h.contains('гектар') || h == 'га') && autoMap['area'] == null) autoMap['area'] = col;
        if ((h.contains('кол') || h.contains('объем') || h.contains('требует')) && autoMap['quantity'] == null) autoMap['quantity'] = col;
        if ((h.contains('ед') || h.contains('изм')) && autoMap['unit'] == null) autoMap['unit'] = col;
        if ((h.contains('цен') || h.contains('стоим') || h.contains('руб')) && autoMap['price'] == null) autoMap['price'] = col;
      }
      _mappings[i] = autoMap;
    }
  }

  Future<void> _proceed() async {
    List<NeedItem> finalItems = [];
    bool hasError = false;
    String errorMsg = '';

    // 1. Сканируем формулы на всех листах (только по выбранным колонкам)
    final allIssues = <FormulaIssue>[];
    for (int i = 0; i < widget.parsedSheets.length; i++) {
      final mapping = _mappings[i]!;
      final sheetData = widget.parsedSheets[i];
      final dataRows = sheetData['dataRows'] as List<dynamic>;
      final headers = List<String>.from(sheetData['headers']);
      final sheetName = sheetData['sheetName'] as String;
      allIssues.addAll(FormulaGuard.scanRows(
        dataRows,
        sheetName: sheetName,
        selectedColumns: mapping,
        headerLabels: headers,
        nameColumnIndex: mapping['name'],
      ));
    }

    bool readFormulas = true;
    Set<String> clearFormulaCells = {};
    if (allIssues.isNotEmpty) {
      final decision = await FormulaGuard.showFormulaDialog(context, allIssues);
      if (decision == null) return; // остаёмся в маппинге
      readFormulas = decision.readValues;
      clearFormulaCells = decision.clearCells;
    }

    // 2. Сборка позиций
    for (int i = 0; i < widget.parsedSheets.length; i++) {
      final mapping = _mappings[i]!;
      final sheetData = widget.parsedSheets[i];
      final dataRows = sheetData['dataRows'] as List<dynamic>;
      if (dataRows.isEmpty) continue;

      if (mapping['name'] == null) {
        hasError = true;
        errorMsg = 'Выберите колонку "Наименование" для листа "${sheetData['sheetName']}"';
        break;
      }

      final sheetItems = NeedImportService.buildItems(
        dataRows,
        mapping,
        sheetName: sheetData['sheetName'] as String,
        readFormulas: readFormulas,
        clearFormulaCells: clearFormulaCells,
      );

      finalItems.addAll(sheetItems);
    }

    if (hasError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMsg), backgroundColor: Colors.red),
      );
      return;
    }

    if (finalItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('На выбранных листах нет данных под шапкой. Проверьте, что в файле есть строки с препаратами.'),
          backgroundColor: Colors.red,
          duration: Duration(seconds: 5),
        ),
      );
      return;
    }

    final (uniqueItems, duplicates) = NeedImportService.deduplicateAcrossSheets(finalItems);
    finalItems = uniqueItems;

    if (duplicates.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          'Найдены дубликаты между листами (${duplicates.length}). '
          'Оставлены первые вхождения: ${duplicates.take(3).join(", ")}'
          '${duplicates.length > 3 ? " и ещё ${duplicates.length - 3}" : ""}',
        ),
        backgroundColor: Colors.orange,
        duration: const Duration(seconds: 5),
      ));
    }

    Navigator.pop(context, finalItems);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: widget.parsedSheets.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Сопоставление колонок'),
          bottom: widget.parsedSheets.length > 1
              ? TabBar(
                  isScrollable: true,
                  tabs: widget.parsedSheets.map((s) => Tab(text: s['sheetName'])).toList(),
                )
              : null,
        ),
        body: widget.parsedSheets.length > 1
            ? TabBarView(
                children: List.generate(widget.parsedSheets.length, (i) => _buildSheetForm(i)),
              )
            : _buildSheetForm(0),
        bottomNavigationBar: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Colors.grey.shade300)),
          ),
          child: ElevatedButton.icon(
            onPressed: _proceed,
            icon: const Icon(Icons.check),
            label: const Text('Импортировать в список'),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(double.infinity, 50),
              backgroundColor: Colors.green,
              foregroundColor: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetForm(int sheetIndex) {
    final sheetData = widget.parsedSheets[sheetIndex];
    final headers = List<String>.from(sheetData['headers']);
    final hasHeader = sheetData['hasHeader'] as bool? ?? true;
    final mapping = _mappings[sheetIndex]!;

    // Собираем занятые колонки для подсветки дублей
    final usedIndices = mapping.values.where((v) => v != null).toList();
    final duplicates = usedIndices.where((v) => usedIndices.where((w) => w == v).length > 1).toSet();

    return ListView(
    padding: const EdgeInsets.all(16),
    children: [
      // Бейдж «шапка не распознана» + поле для строки-шапки
      if (!hasHeader)
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.orange.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.orange.shade300),
          ),
          child: const Row(
            children: [
              Icon(Icons.info_outline, color: Colors.orange, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Шапка не распознана. Укажите, какая колонка содержит какие данные. '
                  'Первая строка с данными тоже будет импортирована — удалите её потом при необходимости.',
                  style: TextStyle(fontSize: 12, color: Colors.black87),
                ),
              ),
            ],
          ),
        ),
        ..._fields.map((field) {
          final selectedIdx = mapping[field];
          final isDuplicate = selectedIdx != null && duplicates.contains(selectedIdx);
          final isRequired = field == 'name';

          return Padding(
            padding: const EdgeInsets.only(bottom: 16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _labels[field]!,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: isDuplicate ? Colors.red : null,
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int?>(
                  initialValue: selectedIdx,
                  isExpanded: true,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    errorText: isDuplicate ? 'Эта колонка уже выбрана для другого поля' : null,
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('-', style: TextStyle(color: Colors.grey))),
                    ...List.generate(headers.length, (i) {
                      return DropdownMenuItem(
                        value: i,
                        child: Text(
                          headers[i].isEmpty ? 'Колонка ${i + 1} (без имени)' : headers[i],
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }),
                  ],
                  onChanged: (val) {
                    setState(() {
                      mapping[field] = val;
                    });
                  },
                ),
                if (isRequired && selectedIdx == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('Обязательное поле', style: TextStyle(color: Colors.red, fontSize: 12)),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }
}