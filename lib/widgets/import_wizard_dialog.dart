// lib\widgets\import_wizard_dialog.dart
import 'package:flutter/material.dart';
// import 'package:excel/excel.dart' hide Border;
import 'package:excel_plus/excel_plus.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'dart:io';

import '../models/product.dart';
import '../models/import_state.dart';
import '../services/import_service.dart';
import '../database/database_helper.dart';
import '../utils/data_normalizer.dart';
import '../utils/formula_guard.dart';

class ImportWizardDialog extends StatefulWidget {
  final String? initialFilePath;

  const ImportWizardDialog({super.key, this.initialFilePath});

  @override
  State<ImportWizardDialog> createState() => _ImportWizardDialogState();
}

class _ImportWizardDialogState extends State<ImportWizardDialog> {
  ImportStep _currentStep = ImportStep.sheets;
  ImportState? _state;
  Excel? _excel;
  String? _sheetsError; // сообщение об ошибке анализа выбранного листа
  
  bool _isBusy = false;
  String _busyMessage = '';

  // Данные для парсинга
  List<String> _knownCultures = [];
  List<String> _knownDiseases = [];
  List<String> _knownActiveIngredients = [];

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Загрузка файла...';
    });

    try {
      String? filePath = widget.initialFilePath;
      if (filePath == null) {
        final result = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
        if (result == null || result.isEmpty) {
          if (mounted) Navigator.pop(context);
          return;
        }
        filePath = result.first.path; 
      }

      final bytes = await File(filePath!).readAsBytes();
      try {
        _excel = Excel.decodeBytes(bytes);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Не удалось прочитать файл Excel. Возможно, он повреждён или сохранён '
                'в неподдерживаемом приложении. Сохраните его заново в Microsoft Excel '
                'и повторите импорт.',
              ),
              backgroundColor: Colors.red,
              duration: Duration(seconds: 6),
            ),
          );
          Navigator.pop(context);
        }
        return;
      }

      final dbData = await DatabaseHelper.instance.getUniqueCulturesAndDiseases();
      _knownCultures = dbData['cultures'] ?? [];
      _knownDiseases = dbData['diseases'] ?? [];
      // НОВОЕ:
      _knownActiveIngredients = await DatabaseHelper.instance.getUniqueActiveIngredients();

      _state = ImportState(
        filePath: filePath,
        availableSheets: _excel!.tables.keys.where((n) => !n.startsWith('_')).toList(),
      );

      setState(() => _isBusy = false);
    } catch (e) {
      setState(() => _isBusy = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ошибка: $e')));
        Navigator.pop(context);
      }
    }
  }

  // === НАВИГАЦИЯ ===
  Future<void> _nextStep() async {
    if (_currentStep == ImportStep.columns) {
      final ok = await _checkFormulas();
      if (!ok) return; // отмена — остаёмся на колонках
      await _processSheets();
      return;
    }
    if (_currentStep == ImportStep.problems) {
      await _handleProblemsAction();
      return;
    }

    setState(() {
      switch (_currentStep) {
        case ImportStep.sheets:
          _currentStep = ImportStep.columns;
          break;
        case ImportStep.emptyCells:
          _currentStep = _state!.problematicTypes.isNotEmpty
              ? ImportStep.types
              : (_state!.duplicates.isNotEmpty && !_state!.duplicatesIgnored
                  ? ImportStep.duplicates
                  : ImportStep.mode);
          break;
        case ImportStep.types:
          _currentStep = _state!.duplicates.isNotEmpty && !_state!.duplicatesIgnored
              ? ImportStep.duplicates
              : ImportStep.mode;
          break;
        case ImportStep.duplicates:
          _currentStep = ImportStep.mode;
          break;
        case ImportStep.mode:
          _processImport();
          break;
        default:
          break;
      }
    });
  }

  void _prevStep() {
    setState(() {
      switch (_currentStep) {
        case ImportStep.columns:
          _currentStep = ImportStep.sheets;
          break;
        case ImportStep.problems:
          _currentStep = ImportStep.columns;
          break;
        case ImportStep.emptyCells:
          _currentStep = (_state!.hasReadProblems && _state!.readProblemAction == null)
              ? ImportStep.problems
              : ImportStep.columns;
          break;
        case ImportStep.types:
          _currentStep = ImportStep.emptyCells;
          break;
        case ImportStep.duplicates:
          _currentStep = _state!.problematicTypes.isNotEmpty
              ? ImportStep.types
              : ImportStep.emptyCells;
          break;
        case ImportStep.mode:
          _currentStep = _state!.duplicates.isNotEmpty && !_state!.duplicatesIgnored
              ? ImportStep.duplicates
              : (_state!.problematicTypes.isNotEmpty
                  ? ImportStep.types
                  : ImportStep.emptyCells);
          break;
        default:
          break;
      }
    });
  }

  bool _canGoNext() {
    if (_state == null) return false;
    if (_currentStep == ImportStep.sheets) {
      return _state!.selectedSheets.isNotEmpty;
    }
    if (_currentStep == ImportStep.columns) {
      for (var sheet in _state!.selectedSheets) {
        final config = _state!.configs[sheet];
        if (config == null || !config.hasName) return false;  
      }
      return true;
    }
    if (_currentStep == ImportStep.problems) {
      return _state!.readProblemAction != null;
    }
    if (_currentStep == ImportStep.types) {
      for (var raw in _state!.problematicTypes) {
        if (raw.isEmpty) {
          final mapped = _state!.typeMappings[""] ?? "";
          if (mapped.trim().isEmpty) return false;
        }
      }
    }
    return true;
  }

  // === ЛОГИКА ПАРСИНГА И ДУБЛЕЙ ===
  Future<void> _processSheets() async {
    int totalRows = 0;
    for (var sheetName in _state!.selectedSheets) {
      totalRows += _state!.configs[sheetName]?.dataRows.length ?? 0;
    }
    final showBusy = totalRows > 50;

    if (showBusy) {
      setState(() {
        _isBusy = true;
        _busyMessage = 'Анализ данных и поиск дублей...';
      });
      await WidgetsBinding.instance.endOfFrame;
    }

    try {
      _state!.parsedRows.clear();
      _state!.parsedProducts.clear();
      _state!.sheetStats.clear();
      _state!.duplicateVariantIndexes.clear();
      _state!.duplicatePriorities.clear();
      _state!.typeMappings.clear();
      _state!.problematicTypes.clear();
      _state!.readProblemAction = null;
      _state!.ignoredProblemsCount = 0;
      _state!.savedWithEmptyCount = 0;

      for (var sheetName in _state!.selectedSheets) {
        final config = _state!.configs[sheetName];
        if (config == null) {
          _state!.sheetStats[sheetName] = SheetStats();
          continue;
        }
        final stats = SheetStats();
        final rows = await ImportService.parseSheet(
          config,
          stats,
          knownCultures: _knownCultures,
          knownDiseases: _knownDiseases,
          knownActiveIngredients: _knownActiveIngredients,
          ignoreEmptyCells: _state!.ignoreEmptyCells,
          readFormulas: _state!.readFormulas,
          clearFormulaCells: _state!.clearFormulaCells,
        );
        _state!.parsedRows.addAll(rows);
        _state!.sheetStats[sheetName] = stats;
        await Future.delayed(Duration.zero);
      }

      if (_state!.hasReadProblems) {
        setState(() {
          _isBusy = false;
          _currentStep = ImportStep.problems;
        });
      } else {
        // Нет проблем — сразу дубли/типы. Спиннер остаётся (если был).
        await _finalizeParse(action: null);
      }
    } catch (e) {
      setState(() => _isBusy = false);
      if (mounted) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Ошибка анализа'),
            content: SingleChildScrollView(child: Text('$e')),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  Future<void> _finalizeParse({ReadProblemAction? action}) async {
    final rows = _state!.parsedRows;
    final showBusy = rows.length > 50;

    if (showBusy) {
      setState(() {
        _isBusy = true;
        _busyMessage = 'Обработка данных и поиск дублей...';
      });
      await WidgetsBinding.instance.endOfFrame;
    }

    try {
      final products = <Product>[];
      final productSourceSheet = <Product, String>{};
      int ignored = 0;
      int saved = 0;

      for (final row in rows) {
        if (!row.hasProblems) {
          products.add(row.product);
          productSourceSheet[row.product] = row.sheetName;
        } else if (action == ReadProblemAction.saveEmpty) {
          final cleaned = _clearProblemFields(row);
          products.add(cleaned);
          productSourceSheet[cleaned] = row.sheetName;
          saved++;
        } else {
          ignored++;
        }
      }

      _state!.ignoredProblemsCount = ignored;
      _state!.savedWithEmptyCount = saved;

      // Дубли
      final duplicates = ImportService.findDuplicates(products, productSourceSheet);
      _state!.duplicates = duplicates;

      final finalProducts = <Product>[];
      final dupMap = {for (var d in duplicates) d.normalizedName: d};
      final processedDups = <String>{};

      int mergeIdx = 0;
      for (var p in products) {
        if (mergeIdx % 100 == 0) await Future.delayed(Duration.zero);
        mergeIdx++;

        final normName = DataNormalizer.normalizeProductNameKey(p.name);
        if (dupMap.containsKey(normName)) {
          if (!processedDups.contains(normName)) {
            final prioritySheet = productSourceSheet[p]!;
            _state!.duplicatePriorities[normName] = prioritySheet;
            final merged = ImportService.mergeDuplicates(dupMap[normName]!, prioritySheet);
            finalProducts.add(merged);
            processedDups.add(normName);
          }
        } else {
          finalProducts.add(p);
        }
      }
      _state!.parsedProducts = finalProducts;

      // Проблемные типы
      final probTypes = <String>{};
      for (var p in _state!.parsedProducts) {
        final norm = DataNormalizer.normalizeProductType(p.category);
        if (norm == 'Другое') probTypes.add(p.category);
      }
      _state!.problematicTypes = probTypes.toList()..sort();

      setState(() {
        _isBusy = false;
        _currentStep = ImportStep.emptyCells;
      });
    } catch (e) {
      setState(() => _isBusy = false);
      if (mounted) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Ошибка обработки'),
            content: SingleChildScrollView(child: Text('$e')),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  Product _clearProblemFields(ParsedRow row) {
    final p = row.product;
    final fields = row.problems.map((pr) => pr.field).toSet();
    return Product(
      id: p.id,
      name: p.name,
      category: p.category,
      composition: fields.contains('composition') ? null : p.composition,
      manufacturer: p.manufacturer,
      package: p.package,
      consumptionRate: fields.contains('rate') ? null : p.consumptionRate,
      rateUnit: (fields.contains('rate') || fields.contains('rate_unit')) ? null : p.rateUnit,
      formulationType: p.formulationType,
      aggregateState: p.aggregateState,
      rateInBaseUnit: p.rateInBaseUnit,
      rateUnitIsComparable: p.rateUnitIsComparable,
      unitConflicts: p.unitConflicts,
      price: fields.contains('price') ? null : p.price,
      description: p.description,
      cultures: p.cultures,
      diseases: p.diseases,
      activeIngredients: fields.contains('composition') ? const [] : p.activeIngredients,
    );
  }

  Future<void> _processImport() async {
    setState(() {
      _isBusy = true;
      _busyMessage = 'Сохранение в базу данных...';
    });

    try {
      final result = await ImportService.applyImport(_state!);
      _state!.result = result;
      DatabaseHelper.dbUpdateTrigger.value++; // Обновляем UI каталога

      setState(() {
        _isBusy = false;
        _currentStep = ImportStep.report;
      });
    } catch (e) {
      setState(() => _isBusy = false);
      if (mounted) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Ошибка сохранения'),
            content: SingleChildScrollView(child: Text('$e')),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
      }
    }
  }
  Future<bool> _checkFormulas() async {
    final issues = <FormulaIssue>[];
    for (final sheetName in _state!.selectedSheets) {
      final config = _state!.configs[sheetName];
      if (config == null) continue;
      final sheetIssues = FormulaGuard.scanRows(
        config.dataRows,
        sheetName: sheetName,
        selectedColumns: config.selectedColumns,
        headerLabels: config.headerLabels,
        nameColumnIndex: config.selectedColumns['name'],
      );
      issues.addAll(sheetIssues);
    }
    if (issues.isEmpty) return true;

    final decision = await FormulaGuard.showFormulaDialog(context, issues);
    if (decision == null) return false;

    _state!.readFormulas = decision.readValues;
    _state!.clearFormulaCells = decision.clearCells;
    return true;
  }
  // === UI ===
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isBusy && _currentStep == ImportStep.sheets,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _isBusy) return;
        if (_currentStep == ImportStep.report) {
          Navigator.pop(context);
        } else {
          _prevStep();
        }
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(8),
        child: Container(
          width: double.maxFinite,
          height: MediaQuery.of(context).size.height * 0.9,
          padding: const EdgeInsets.all(16),
          child: _isBusy
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 20),
                    Text(_busyMessage, style: const TextStyle(fontSize: 16)),
                  ],
                )
              : Column(
                  children: [
                    Text(
                      _getStepTitle(),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    if (_state?.filePath != null && _state!.filePath.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 16), // Увеличен отступ сверху и снизу
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.insert_drive_file, size: 18, color: Colors.blue.shade700), // Иконка тоже синяя
                            const SizedBox(width: 8),
                            Flexible(
                              child: Tooltip(
                                message: _state!.filePath,
                                child: Text(
                                  'Файл: ${_basename(_state!.filePath)}',
                                  style: TextStyle(
                                    fontSize: 14, // Увеличен шрифт (было 12)
                                    fontWeight: FontWeight.w500,
                                    color: Colors.blue.shade700, // Изменен цвет на синий
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      const SizedBox(height: 16),
                    Expanded(child: _buildStepContent()),
                    if (_currentStep != ImportStep.report) _buildBottomNav(),
                  ],
                ),
        ),
      ),
    );
  }

  String _getStepTitle() {
    switch (_currentStep) {
      case ImportStep.sheets: return 'Шаг 1: Выбор листов';
      case ImportStep.columns: return 'Шаг 2: Настройка колонок';
      case ImportStep.emptyCells: return 'Шаг 3: Пустые ячейки';
      case ImportStep.duplicates: return 'Шаг 4: Дубликаты';
      case ImportStep.mode: return 'Шаг 5: Режим импорта';
      case ImportStep.report: return 'Импорт завершен';
      case ImportStep.types: return 'Выберите характер действия';
      case ImportStep.problems: return 'Проблемы с чтением';
    }
  }

  Widget _buildStepContent() {
    switch (_currentStep) {
      case ImportStep.sheets: return _buildSheetsStep();
      case ImportStep.columns: return _buildColumnsStep();
      case ImportStep.emptyCells: return _buildEmptyCellsStep();
      case ImportStep.duplicates: return _buildDuplicatesStep();
      case ImportStep.mode: return _buildModeStep();
      case ImportStep.report: return _buildReportStep();
      case ImportStep.types: return _buildTypesStep();
      case ImportStep.problems: return _buildProblemsStep();
    }
  }

  Widget _buildBottomNav() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        TextButton(
          onPressed: () {
            if (_currentStep == ImportStep.sheets) Navigator.pop(context);
            else _prevStep();
          },
          child: const Text('Назад / Отмена'),
        ),
        ElevatedButton(
          onPressed: _canGoNext() ? _nextStep : null,
          child: Text(_currentStep == ImportStep.mode ? 'Импортировать' : 'Далее'),
        ),
      ],
    );
  }


    // --- ШАГ 1: ЛИСТЫ ---
  Widget _buildSheetsStep() {
    if (_state == null) {
      return const Center(child: Text('Файл не загружен'));
    }

    return Column(
      children: [
        if (_sheetsError != null)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              border: Border.all(color: Colors.red.shade300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber, color: Colors.red, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _sheetsError!,
                    style: const TextStyle(color: Colors.red, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView(
            children: _state!.availableSheets.map((sheet) {
              final isSelected = _state!.selectedSheets.contains(sheet);
              final hasConfig = _state!.configs.containsKey(sheet);
              final broken = isSelected && !hasConfig;

              return CheckboxListTile(
                key: ValueKey('sheet_$sheet'),
                title: Text(sheet),
                subtitle: broken
                    ? const Text(
                        'Лист не распознан как каталог или прайс-лист',
                        style: TextStyle(color: Colors.red, fontSize: 12),
                      )
                    : null,
                value: isSelected,
                onChanged: (val) => _onSheetToggled(sheet, val == true),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  void _onSheetToggled(String sheet, bool selected) {
    // Снятие галочки — просто убираем из списка
    if (!selected) {
      setState(() {
        _state!.selectedSheets.remove(sheet);
        _sheetsError = null;
      });
      return;
    }

    final sheetObj = _excel?.tables[sheet];
    if (sheetObj == null) {
      setState(() => _sheetsError = 'Не удалось прочитать лист "$sheet"');
      return;
    }

    SheetConfig? config;
    try {
      config = ImportService.analyzeSheet(sheetObj, sheet);
    } catch (e, st) {
      debugPrint('analyzeSheet("$sheet") error: $e\n$st');
      setState(() => _sheetsError = 'Ошибка анализа листа "$sheet": $e');
      return;
    }

    if (config == null) {
      setState(() => _sheetsError =
          'Лист "$sheet" не похож на каталог или прайс-лист '
          '(не найдены колонки «Название» и «Тип» / «Препарат»).');
      return;
    }

    setState(() {
      _state!.selectedSheets.add(sheet);
      _state!.configs[sheet] = config!;
      _sheetsError = null;
    });
  }

  // --- ШАГ 2: КОЛОНКИ ---
  Widget _buildColumnsStep() {
    final missingCategorySheets = _state!.selectedSheets
    .where((s) => _state!.configs[s]?.hasCategory == false)
    .toList();
    
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (missingCategorySheets.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.shade100,
              border: Border.all(color: Colors.orange),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'На листах ${missingCategorySheets.join(", ")} не выбрана колонка «Категория». '
                    'Все препараты с этих листов получат пустой тип — на шаге «Типы» нужно будет указать один общий тип для них.',
                    style: TextStyle(color: Colors.orange.shade900, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: DefaultTabController(
            length: _state!.selectedSheets.length,
            child: Column(
              children: [
                TabBar(
                  isScrollable: true,
                  tabs: _state!.selectedSheets.map((s) => Tab(text: s)).toList(),
                ),
                Expanded(
                  child: TabBarView(
                    children: _state!.selectedSheets.map((sheetName) {
                      final config = _state!.configs[sheetName];
                      if (config == null) {
                        return const Center(
                          child: Text(
                            'Лист не распознан',
                            style: TextStyle(color: Colors.red),
                          ),
                        );
                      }
                      return _buildSheetConfig(config);
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSheetConfig(SheetConfig config) {
    final labels = {
      'name': 'Название',
      'category': 'Категория',
      'composition': 'Состав',
      'manufacturer': 'Производитель',
      'package': 'Упаковка',
      'rate': 'Норма расхода',
      'price': 'Цена',
      'description': 'Описание',
      'cultures': 'Культуры',
      'diseases': 'Болезни',
      'unit': 'Единица измерения',
    };

    // Все колонки листа — для любого поля (не только распознанные)
    final allColumnItems = List.generate(
      config.headerLabels.length,
      (i) => DropdownMenuItem<int?>(
        value: i,
        child: Text(
          config.headerLabels[i].isEmpty ? 'Колонка ${i + 1}' : config.headerLabels[i],
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: config.availableColumns.keys.map((field) {
        // ОСОБЫЙ БЛОК ДЛЯ КАТЕГОРИИ
        if (field == 'category') {
          return Padding(
            padding: const EdgeInsets.only(bottom: 20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Категория', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 8),
                DropdownButtonFormField<int?>(
                  value: config.selectedColumns['category'],
                  isExpanded: true,
                  decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('—')),
                    ...allColumnItems,
                  ],
                  onChanged: (val) => setState(() {
                    config.selectedColumns['category'] = val;
                    if (val != null) {
                      config.categorySource = CategorySource.column;
                    } else {
                      config.categorySource = config.detectedCategories.isNotEmpty
                          ? CategorySource.separatorRows
                          : CategorySource.fallbackOnly;
                    }
                  }),
                ),
                if (config.categorySource != CategorySource.column) ...[
                  const SizedBox(height: 12),
                  if (config.detectedCategories.isNotEmpty) ...[
                    const Text(
                      'Найдены категории в строках-разделителях (используются автоматически):',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: config.detectedCategories.map((c) => Chip(
                        avatar: const Icon(Icons.check, size: 14, color: Colors.green),
                        label: Text(c, style: const TextStyle(fontSize: 12)),
                        backgroundColor: Colors.green.shade50,
                        side: BorderSide(color: Colors.green.shade200),
                      )).toList(),
                    ),
                  ] else
                    const Text(
                      'Разделители не найдены. Будет использована категория по умолчанию.',
                      style: TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: ValueKey('fallback_${config.sheetName}'),
                    initialValue: config.fallbackCategory,
                    decoration: const InputDecoration(
                      labelText: 'Категория по умолчанию',
                      hintText: 'Другое',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (val) => config.fallbackCategory = val.isEmpty ? 'Другое' : val,
                  ),
                ],
              ],
            ),
          );
        }

        // ОСТАЛЬНЫЕ ПОЛЯ — все колонки доступны всегда
        return Padding(
          padding: const EdgeInsets.only(bottom: 20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(labels[field] ?? field, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 8),
              DropdownButtonFormField<int?>(
                value: config.selectedColumns[field],
                isExpanded: true,
                decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('—')),
                  ...allColumnItems,
                ],
                onChanged: (val) => setState(() => config.selectedColumns[field] = val),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // --- ШАГ 3: ПУСТЫЕ ЯЧЕЙКИ ---
  Widget _buildEmptyCellsStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: const Text('Игнорировать пустые ячейки', style: TextStyle(fontWeight: FontWeight.bold)),
          subtitle: const Text('Если ячейка в Excel пуста, старое значение в базе данных сохранится. Если выключить — пустые ячейки будут СТИРАТЬ данные.'),
          value: _state!.ignoreEmptyCells,
          onChanged: (val) {
            setState(() => _state!.ignoreEmptyCells = val);
          },
        ),
        const SizedBox(height: 16),
        const Text('Рекомендуется оставить эту опцию включенной, чтобы случайно не удалить существующие данные.', style: TextStyle(color: Colors.grey)),
        if (_headerUnitCount() > 0) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              border: Border.all(color: Colors.blue.shade200),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: Colors.blue.shade700, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Для ${_headerUnitCount()} препаратов единица нормы будет взята из заголовка колонки «Норма». '
                    'Если единица в ячейке нормы или в колонке «Ед. изм.» указана явно, она имеет приоритет.',
                    style: TextStyle(color: Colors.blue.shade800, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
  
  int _headerUnitCount() {
    if (_state == null) return 0;
    return _state!.sheetStats.values.fold<int>(
      0, (sum, s) => sum + s.usedHeaderDefaultUnit,
    );
  }

  // --- ШАГ 4: ДУБЛИ ---
  Widget _buildDuplicatesStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Найдено дублей: ${_state!.duplicates.length}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        Text(
          _state!.duplicates.every((g) => g.variants.map((v) => v.sheetName).toSet().length == 1)
              ? 'Все дубликаты находятся на одном листе. Выберите, какую запись сохранить (остальные дополнят пустые поля).'
              : 'Выберите, из какого листа брать приоритетные данные (остальные дополнят пустые поля).',
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.builder(
            itemCount: _state!.duplicates.take(10).length,
            itemBuilder: (context, index) {
              final group = _state!.duplicates[index];
              final uniqueSheets = group.variants.map((v) => v.sheetName).toSet();
              return ExpansionTile(
                title: Text(group.variants.first.product.name),
                subtitle: Text(
                  uniqueSheets.length == 1
                      ? 'Дубликат на листе «${group.variants.first.sheetName}» — выберите запись'
                      : 'Встречается на ${group.variants.length} листах',
                ),
                children: _buildDuplicateChoices(group),
              );
            },
          ),
        ),
        if (_state!.duplicates.length > 10)
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text('... и ещё ${_state!.duplicates.length - 10} дублей'),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Сохранить в Excel'),
              onPressed: () => ImportService.exportDuplicatesToExcel(_state!.duplicates),
            ),
            TextButton.icon(
              icon: const Icon(Icons.clear_all),
              label: const Text('Игнорировать дубли'),
              onPressed: () {
                setState(() {
                  _state!.duplicatesIgnored = true;
                  _nextStep();
                });
              },
            ),
          ],
        )
      ],
    );
  }

  // --- ШАГ 5: РЕЖИМ ---
  Widget _buildModeStep() {
    final total = _state!.parsedProducts.length;
    
    return ListView(
      children: [
        Text('К импорту подготовлено: $total препаратов.', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        RadioListTile<ImportMode>(
          title: const Text('Добавить новые'),
          subtitle: const Text('Существующие препараты будут пропущены'),
          value: ImportMode.addOnly,
          groupValue: _state!.mode,
          onChanged: (val) => setState(() => _state!.mode = val!),
        ),
        RadioListTile<ImportMode>(
          title: const Text('Обновить существующие'),
          subtitle: const Text('Новые препараты будут пропущены'),
          value: ImportMode.updateOnly,
          groupValue: _state!.mode,
          onChanged: (val) => setState(() => _state!.mode = val!),
        ),
        RadioListTile<ImportMode>(
          title: const Text('Обновить и добавить'),
          subtitle: const Text('Самый безопасный вариант: обновит старые и добавит новые'),
          value: ImportMode.updateAndAdd,
          groupValue: _state!.mode,
          onChanged: (val) => setState(() => _state!.mode = val!),
        ),
      ],
    );
  }

  Widget _buildTypesStep() {
    if (_state!.problematicTypes.isEmpty) {
      return const Center(child: Text('Нет проблем с типами'));
    }

    const standardTypes = [
      'Гербицид', 'Инсектицид', 'Фунгицид', 'Протравитель', 
      'Десикант', 'Спецпрепарат', 'Родентицид', 'Фумигант', 
      'Микроудобрение', 'Феромон', 'Регулятор роста растений', 'Другое'
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Обнаружены пропущенные или неопознанные типы препаратов. Пожалуйста, укажите правильный тип для каждого.',
          style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        ..._state!.problematicTypes.map((rawType) {
          final currentMapping = _state!.typeMappings[rawType] ?? rawType;
          final isMissing = rawType.isEmpty;

          return Card(
            margin: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isMissing ? 'Пропущено значение (пустая ячейка)' : 'Неопознанный тип: "$rawType"',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: ValueKey('type_${rawType}_$currentMapping'),
                    initialValue: currentMapping,
                    decoration: const InputDecoration(
                      hintText: 'Введите или выберите тип...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (val) => _state!.typeMappings[rawType] = val.trim(),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: standardTypes.map((t) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(
                            label: Text(t, style: const TextStyle(fontSize: 12)),
                            onPressed: () {
                              setState(() {
                                _state!.typeMappings[rawType] = t;
                              });
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  // --- ШАГ 6: ОТЧЕТ ---
  Widget _buildReportStep() {
    final res = _state!.result!;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_circle, color: Colors.green, size: 60),
          const SizedBox(height: 16),
          if (_state!.filePath.isNotEmpty)
            Text(
              'Файл: ${_basename(_state!.filePath)}',
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey.shade700,
              ),
            ),
          const SizedBox(height: 16),
          Text('Добавлено: ${res.added}', style: const TextStyle(fontSize: 16)),
          Text('Обновлено: ${res.updated}', style: const TextStyle(fontSize: 16)),
          Text('Пропущено: ${res.skipped}', style: const TextStyle(fontSize: 16)),
          if (res.ignoredProblems > 0)
            Text('Игнорированы проблемные препараты: ${res.ignoredProblems}',
                style: const TextStyle(fontSize: 16, color: Colors.orange)),
          if (res.savedWithEmpty > 0)
            Text('Сохранены с пустыми полями: ${res.savedWithEmpty}',
                style: const TextStyle(fontSize: 16, color: Colors.orange)),
          if (res.nameConflicts > 0)
            Text('Пропущены из-за конфликта имени в БД: ${res.nameConflicts}',
                style: const TextStyle(fontSize: 16, color: Colors.red)),
          const SizedBox(height: 16),
          if (res.newCultures > 0 || res.newDiseases > 0)
            Text('В справочники добавлено: ${res.newCultures} культур, ${res.newDiseases} болезней.', style: const TextStyle(color: Colors.blue)),
          if (res.errors.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Ошибки:', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            ...res.errors.take(10).map((e) => Text('• $e', style: const TextStyle(color: Colors.red))),
            if (res.errors.length > 10) Text('... и ещё ${res.errors.length - 10} ошибок', style: const TextStyle(color: Colors.red)),
          ],
          const SizedBox(height: 30),
          Center(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Закрыть'),
            ),
          )
        ],
      ),
    );
  }

  String _basename(String path) {
    // Универсально для Android (/), iOS (/), Windows (\).
    final idx = path.lastIndexOf(RegExp(r'[/\\]'));
    return idx >= 0 ? path.substring(idx + 1) : path;
  }


  void _applyDuplicateChoice(DuplicateGroup group) {
    final variantIdx = _state!.duplicateVariantIndexes[group.normalizedName];
    final prioritySheet = _state!.duplicatePriorities[group.normalizedName];

    final merged = ImportService.mergeDuplicates(
      group,
      prioritySheet,
      variantIndex: variantIdx,
    );

    final idx = _state!.parsedProducts.indexWhere(
      (p) => DataNormalizer.normalizeProductNameKey(p.name) == group.normalizedName,
    );
    if (idx != -1) _state!.parsedProducts[idx] = merged;
  }

  List<Widget> _buildDuplicateChoices(DuplicateGroup group) {
    final uniqueSheets = group.variants.map((v) => v.sheetName).toSet();

    // ОДИН лист → «первая / последняя»
    if (uniqueSheets.length == 1) {
      final currentIdx = _state!.duplicateVariantIndexes[group.normalizedName] ?? 0;

      return [
        RadioListTile<int>(
          title: const Text('Сохранить первую запись'),
          subtitle: Text('Цена: ${group.variants.first.product.price ?? "нет"}'),
          value: 0,
          groupValue: currentIdx,
          onChanged: (_) {
            setState(() {
              _state!.duplicateVariantIndexes[group.normalizedName] = 0;
              _applyDuplicateChoice(group);
            });
          },
        ),
        RadioListTile<int>(
          title: const Text('Сохранить последнюю запись'),
          subtitle: Text('Цена: ${group.variants.last.product.price ?? "нет"}'),
          value: group.variants.length - 1,
          groupValue: currentIdx,
          onChanged: (_) {
            setState(() {
              _state!.duplicateVariantIndexes[group.normalizedName] = group.variants.length - 1;
              _applyDuplicateChoice(group);
            });
          },
        ),
      ];
    }

    // НЕСКОЛЬКО листов → существующая логика
    return group.variants.map((v) {
      return RadioListTile<String>(
        title: Text('Лист: ${v.sheetName}'),
        subtitle: Text('Цена: ${v.product.price ?? "нет"}'),
        value: v.sheetName,
        groupValue: _state!.duplicatePriorities[group.normalizedName],
        onChanged: (val) {
          setState(() {
            _state!.duplicatePriorities[group.normalizedName] = val!;
            // Сбрасываем индекс, чтобы он не перекрывал новый выбор листа
            _state!.duplicateVariantIndexes.remove(group.normalizedName);
            _applyDuplicateChoice(group);
          });
        },
      );
    }).toList();
  }

  Future<void> _handleProblemsAction() async {
    final action = _state!.readProblemAction;
    if (action == null) return;
    await _finalizeParse(action: action);
  }

  Widget _buildProblemsStep() {
    final problems = _state!.readProblems;

    // Группируем по препарату (лист + строка + имя)
    final Map<String, List<ReadProblem>> groups = {};
    for (final p in problems) {
      final key = '${p.sheetName}#${p.rowIndex}#${p.productName}';
      groups.putIfAbsent(key, () => []).add(p);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Найдено проблем: ${problems.length} (в ${groups.length} препаратах)',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 8),
        const Text(
          'Некоторые значения в файле не удалось прочитать.',
          style: TextStyle(color: Colors.grey),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: groups.length,
            itemBuilder: (context, i) {
              final key = groups.keys.elementAt(i);
              final list = groups[key]!;
              final first = list.first;
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        first.productName,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${first.sheetName}, строка ${first.rowIndex}',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 6),
                      ...list.map((p) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '• ${p.reason}: "${p.rawValue}"',
                              style: const TextStyle(fontSize: 12, color: Colors.orange),
                            ),
                          )),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const Divider(),
        RadioListTile<ReadProblemAction>(
          title: const Text('Игнорировать проблемные препараты (сохранить только валидные)'),
          value: ReadProblemAction.ignore,
          groupValue: _state!.readProblemAction,
          onChanged: (v) => setState(() => _state!.readProblemAction = v),
          dense: true,
          contentPadding: EdgeInsets.zero,
        ),
        RadioListTile<ReadProblemAction>(
          title: const Text('Сохранить проблемные препараты с пустыми полями'),
          value: ReadProblemAction.saveEmpty,
          groupValue: _state!.readProblemAction,
          onChanged: (v) => setState(() => _state!.readProblemAction = v),
          dense: true,
          contentPadding: EdgeInsets.zero,
        ),
        const SizedBox(height: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              onPressed: () => ImportService.exportReadProblemsToExcel(problems),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Сохранить отчёт об ошибках'),
            ),
            TextButton.icon(
              onPressed: () {
                _state!.parsedRows.clear();
                _state!.readProblemAction = null;
                Navigator.pop(context);
              },
              icon: const Icon(Icons.close, size: 18, color: Colors.red),
              label: const Text('Прервать импорт', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      ],
    );
  }

}