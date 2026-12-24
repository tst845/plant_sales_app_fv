// lib/models/import_state.dart
import 'package:flutter/foundation.dart';
import 'product.dart';

enum ImportStep { sheets, columns, problems, emptyCells, types, duplicates, mode, report }
enum ImportMode { addOnly, updateOnly, updateAndAdd }

enum CategorySource { column, separatorRows, fallbackOnly }

enum ReadProblemAction { ignore, saveEmpty }

class ReadProblem {
  final String sheetName;
  final int rowIndex;
  final String productName;
  final String field;       // 'rate' | 'rate_unit' | 'price' | 'composition'
  final String rawValue;
  final String reason;

  ReadProblem({
    required this.sheetName,
    required this.rowIndex,
    required this.productName,
    required this.field,
    required this.rawValue,
    required this.reason,
  });
}

class SheetConfig {
  final String sheetName;
  final String format; // 'catalog' | 'pricelist'
  CategorySource categorySource; // не final — может меняться при выборе колонки в UI
  
  final List<String> headerLabels;
  final Map<String, List<int>> availableColumns;
  final Map<String, int?> selectedColumns;
  final int headerRowIndex;
  final List<dynamic> dataRows;
  final String? defaultRateUnit;   // Единица из заголовка колонки «Норма» (напр. 'кг/га')
  
  // Список найденных в файле категорий (для отображения в UI)
  final List<String> detectedCategories; 
  
  // Категория по умолчанию (для формы C или если разделитель не распознан)
  String fallbackCategory;

  SheetConfig({
    required this.sheetName,
    required this.format,
    required this.categorySource,
    required this.headerLabels,
    required this.availableColumns,
    required this.selectedColumns,
    required this.headerRowIndex,
    required this.dataRows,
    this.detectedCategories = const [],
    this.defaultRateUnit,
    this.fallbackCategory = 'Другое',
  });

  bool get hasName => selectedColumns['name'] != null;
  bool get hasCategory => categorySource == CategorySource.column 
      ? selectedColumns['category'] != null 
      : true; // Для прайсов категория всегда "есть" (через разделители или дефолт)
}

class SheetStats {
  int totalRows = 0;
  int accepted = 0;
  int skipped = 0;
  int usedHeaderDefaultUnit = 0;   // Сколько раз единица взята из заголовка колонки «Норма»
  final List<Map<String, dynamic>> skippedDetails = [];
  // final List<ReadProblem> readProblems = [];
  // final List<Product> problematicProducts = [];
  final Set<String> newCultures = {};
  final Set<String> newDiseases = {};
}

class DuplicateVariant {
  final String sheetName;
  final int rowIndex;
  final Product product;
  
  DuplicateVariant({
    required this.sheetName, 
    required this.rowIndex, 
    required this.product
  });
}

class DuplicateGroup {
  final String normalizedName;
  final List<DuplicateVariant> variants;
  
  DuplicateGroup({
    required this.normalizedName, 
    required this.variants
  });
}

class ImportResult {
  final int added;
  final int updated;
  final int skipped;
  final List<String> errors;
  final int newCultures;
  final int newDiseases;
  final int ignoredProblems;
  final int savedWithEmpty;
  final int nameConflicts;

  ImportResult({
    required this.added,
    required this.updated,
    required this.skipped,
    required this.errors,
    required this.newCultures,
    required this.newDiseases,
    this.ignoredProblems = 0,
    this.savedWithEmpty = 0,
    this.nameConflicts = 0,
  });
}

class ImportState extends ChangeNotifier {
  String filePath;
  List<String> availableSheets;
  List<String> selectedSheets;
  Map<String, SheetConfig> configs;
    // Шаг «Типы»
  List<String> problematicTypes = [];
  Map<String, String> typeMappings = {};
  
  bool ignoreEmptyCells = true;
  // Индекс варианта для дублей внутри одного листа (0 = первый, len-1 = последний).
  // Если ключ есть — имеет приоритет над duplicatePriorities.
  Map<String, int> duplicateVariantIndexes = {};
  // Приоритет для дублей: нормализованное имя -> имя листа
  Map<String, String> duplicatePriorities;
  List<DuplicateGroup> duplicates;
  bool duplicatesIgnored = false; // Если пользователь нажал "Игнорировать дубли"
  
  ImportMode mode = ImportMode.updateAndAdd;
  
  List<ParsedRow> parsedRows = [];
  List<Product> parsedProducts = [];
  Map<String, SheetStats> sheetStats = {};

  ReadProblemAction? readProblemAction;
  int ignoredProblemsCount = 0;
  int savedWithEmptyCount = 0;

  List<ReadProblem> get readProblems =>
      parsedRows.expand((r) => r.problems).toList();
  bool get hasReadProblems => parsedRows.any((r) => r.hasProblems);

  // Результаты
  ImportResult? result;
// для Excel формул
  bool readFormulas = true;
  Set<String> clearFormulaCells = {};

  ImportState({
    required this.filePath,
    required this.availableSheets,
    List<String>? selectedSheets,          // ← было this.selectedSheets = const []
    Map<String, SheetConfig>? configs,
    Map<String, String>? duplicatePriorities,
    List<DuplicateGroup>? duplicates,      // ← на всякий случай тоже
  })  : selectedSheets = selectedSheets ?? [],     // ← новый mutable-список
        configs = configs ?? {},
        duplicatePriorities = duplicatePriorities ?? {},
        duplicates = duplicates ?? [];

  void notify() => notifyListeners();
}

class ParsedRow {
  final Product product;
  final List<ReadProblem> problems;
  final String sheetName;

  ParsedRow({
    required this.product,
    required this.problems,
    required this.sheetName,
  });

  bool get hasProblems => problems.isNotEmpty;
}