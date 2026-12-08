// lib/services/import_service.dart
import 'dart:io';
import 'dart:typed_data';
import 'package:excel/excel.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../database/database_helper.dart';
import '../models/product.dart';
import '../models/import_state.dart';
import '../utils/data_normalizer.dart';
import '../utils/app_logger.dart';

class ImportService {
  
  // Словарь вынесен на уровень класса (сюда!)
  static const Map<String, List<String>> _columnKeywords = {
    'name': [
      'назван', 'наимен', 'номенкл', 'препарат', 'продукт', 'товар', 'удобрен', 'средств', 'сзр',
    ],
    'category': [
      'категор', 'групп', 'раздел', 'класс', 'тип', 'вид', 'назнач', 'характ', 'действ',
    ],
    'composition': [
      'действ', 'веществ', 'состав', 'формул', 'компонент', 'дв',
    ],
    'manufacturer': [
      'производ', 'произв', 'изготов', 'компан', 'бренд', 'фирм', 'вендор', 'торгов',
    ],
    'package': [
      'фасов', 'упак', 'объём', 'объем', 'объ', 'тар', 'единиц',
    ],
    'rate': [
      'норм', 'расход', 'дозир', 'норматив',
    ],
    'price': [
      'цен', 'стоим', 'прайс', 'тариф', 'ндс', 'руб',
    ],
    'description': [
      'описан', 'примен', 'характ', 'назнач', 'свойств', 'инструкц',
    ],
    'cultures': [
      'культур', 'обрабат', 'растен', 'посев',
    ],
    'diseases': [
      'болезн', 'заболев', 'вредит', 'вредн', 'сорн', 'защит',
    ],
    'unit': [
      'ед. изм', 'ед.изм', 'единиц', 'измерен','ед.',
    ],
  };

  /// Проверяет, является ли строка разделителем категории.
  /// Возвращает название категории, если строка — разделитель, иначе null.
  ///
  /// Критерии разделителя:
  /// 1. Не более 2 непустых ячеек (у препарата всегда заполнено 4–7).
  /// 2. Хотя бы одна непустая ячейка содержит текст ≤50 символов и ≤5 слов,
  ///    который нормализуется в известный тип препарата.
  /// Это отсекает ложные срабатывания на длинных описаниях состава
  /// (например, «Микробиологический фунгицид для защиты...»).
  static String? _detectCategoryInRow(List<Data?> row, int nameIdx) {
    // 1. Строка должна быть почти пустой
    int nonEmptyCount = 0;
    for (int c = 0; c < row.length; c++) {
      if (c == nameIdx) continue; 
      final val = row[c]?.value?.toString().trim() ?? '';
      if (val.isNotEmpty) nonEmptyCount++;
    }
    if (nonEmptyCount > 2) return null;

    // 2. Ищем короткий текст, который нормализуется в известный тип
    for (int c = 0; c < row.length; c++) {
      final val = row[c]?.value?.toString().trim() ?? '';
      if (val.isEmpty) continue;
      if (val.length > 50) continue;

      // НЕ считаем разделителем служебные строки
      final upper = val.toUpperCase();
      if (upper.startsWith('ИТОГО') ||
          upper.startsWith('ВСЕГО') ||
          upper.startsWith('СУММА') ||
          upper.startsWith('ПРИМЕЧАНИЕ')) {
        continue;
      }

      final norm = DataNormalizer.normalizeProductType(val);
      if (norm != 'Другое') return norm;
    }
    return null;
  }

  // === 1. АНАЛИЗ ЛИСТА (Скоринг шапки) ===
  static SheetConfig? analyzeSheet(Sheet sheet, String sheetName) {
    int bestScore = 0;
    int headerRowIndex = -1;

    // 1. Поиск строки шапки: корни в каждой ячейке + проверка данных под ней
    for (int i = 0; i < sheet.rows.length && i < 30; i++) {
      final row = sheet.rows[i];
      if (row.isEmpty) continue;
      final rowStr = row.map((c) => c?.value?.toString().toLowerCase() ?? '').join(' ');

      if (rowStr.contains('id заказа')) return null;

      int score = 0;
      for (final cell in row) {
        final lower = (cell?.value?.toString() ?? '').toLowerCase().trim();
        if (lower.isEmpty) continue;

        // Проверяем: содержит ли ячейка хоть один корень хотя бы из одного поля
        for (var entry in _columnKeywords.entries) {
          if (entry.value.any((kw) => lower.contains(kw))) {
            score++;
            break;
          }
        }
      }

      // Проверка: под шапкой должно быть хотя бы 2 непустые строки с данными
      int dataBelow = 0;
      for (int j = i + 1; j < sheet.rows.length && j < i + 5; j++) {
        final belowRow = sheet.rows[j];
        final nonEmpty = belowRow
            .where((c) => (c?.value?.toString().trim().isNotEmpty) ?? false)
            .length;
        if (nonEmpty >= 2) dataBelow++;
      }

      if (score > bestScore && score >= 3 && dataBelow >= 2) {
        bestScore = score;
        headerRowIndex = i;
      }
    }

    if (headerRowIndex == -1) return null;

    final headerRow = sheet.rows[headerRowIndex];
    final headerLabels = headerRow.map((c) => c?.value?.toString().trim() ?? '').toList();
    
    // 2. Распределение колонок с учетом весов
    final Map<String, List<int>> availableColumns = {};
    final Map<String, int?> selectedColumns = {};

    _columnKeywords.forEach((field, keywords) {
      availableColumns[field] = [];
      int? bestIdx = null;
      int bestColScore = 0;

      for (int i = 0; i < headerLabels.length; i++) {
        final lower = headerLabels[i].toLowerCase().trim();
        if (lower.isEmpty) continue;

        int colScore = 0;
        for (int k = 0; k < keywords.length; k++) {
          if (lower.contains(keywords[k])) {
            int weight = (keywords.length - k) * 10 + keywords[k].length;
            if (weight > colScore) colScore = weight;
          }
        }
        // Специальная проверка: заголовок ровно "ед" или "ед." (без других слов)
        if (field == 'unit' && (lower == 'ед' || lower == 'ед.')) {
          if (colScore < 15) colScore = 15; // приоритет выше, чем у случайных вхождений
        }
        // Для unit: исключаем ячейки, которые явно про цену
        if (field == 'unit' && (lower.contains('цен') || lower.contains('стоим') || lower.contains('руб'))) {
          colScore = 0;
        }

        if (colScore > 0) {
          availableColumns[field]!.add(i);
          if (colScore > bestColScore) {
            bestColScore = colScore;
            bestIdx = i;
          }
        }
      }
      selectedColumns[field] = bestIdx;
    });

    // 3. Определяем формат
    final hasCategoryCol = availableColumns['category']!.isNotEmpty;
    final dataRows = sheet.rows.sublist(headerRowIndex + 1);

    // Собираем категории из разделителей (если колонки нет)
    final List<String> detectedCats = [];
    if (!hasCategoryCol) {
      for (var row in dataRows) {
        if (row.isEmpty) continue;
        final cat = _detectCategoryInRow(row, selectedColumns['name'] ?? -1);
        if (cat != null && !detectedCats.contains(cat)) {
          detectedCats.add(cat);
        }
      }
    }
    return SheetConfig(
      sheetName: sheetName,
      format: hasCategoryCol ? 'catalog' : 'pricelist',
      categorySource: hasCategoryCol 
          ? CategorySource.column 
          : (detectedCats.isNotEmpty ? CategorySource.separatorRows : CategorySource.fallbackOnly),
      detectedCategories: detectedCats,
      headerLabels: headerLabels,
      availableColumns: availableColumns,
      selectedColumns: selectedColumns,
      headerRowIndex: headerRowIndex,
      dataRows: dataRows,
    );
  }

  // === 2. ПАРСИНГ ЛИСТА ===
  static List<Product> parseSheet(
    SheetConfig config,
    SheetStats stats, {
    required List<String> knownCultures,
    required List<String> knownDiseases,
    required List<String> knownActiveIngredients,
    required bool ignoreEmptyCells,
  }) {

    final List<Product> products = [];
    final int nameIdx = config.selectedColumns['name'] ?? -1;
    if (nameIdx == -1) return products;

    final categoryIdx = config.selectedColumns['category'] ?? -1;
    final compIdx = config.selectedColumns['composition'] ?? -1;
    final manIdx = config.selectedColumns['manufacturer'] ?? -1;
    final packIdx = config.selectedColumns['package'] ?? -1;
    final rateIdx = config.selectedColumns['rate'] ?? -1;
    final priceIdx = config.selectedColumns['price'] ?? -1;
    final descIdx = config.selectedColumns['description'] ?? -1;
    final cultIdx = config.selectedColumns['cultures'] ?? -1;
    final disIdx = config.selectedColumns['diseases'] ?? -1;
    final unitIdx = config.selectedColumns['unit'] ?? -1;

    String currentCategory = config.fallbackCategory;

    for (int i = 0; i < config.dataRows.length; i++) {
      final row = config.dataRows[i];
      if (row.isEmpty) continue;

      String getCell(int idx) => (idx != -1 && idx < row.length) ? (row[idx]?.value?.toString().trim() ?? '') : '';

      /// 1. Проверяем на строку-разделитель (только если колонки "Категория" нет)
      if (config.categorySource != CategorySource.column) {
        final cat = _detectCategoryInRow(row, nameIdx);
        if (cat != null) {
          currentCategory = cat;
          continue;
        }
      }

      // 2. Парсим препарат
      final name = getCell(nameIdx);
      if (name.isEmpty) continue; // Название обязательно всегда

      // Пропускаем очевидный мусор (итого, всего)
      final upperName = name.toUpperCase();
      if (upperName.startsWith('ИТОГО') || upperName.startsWith('ВСЕГО')) continue;

      stats.totalRows++;

      // Нормализуем категорию (приводим к единственному числу и исправляем опечатки)
      // Сохраняем «сырой» тип, нормализация произойдёт на шаге «Типы»
      final category = getCell(categoryIdx);
      final composition = getCell(compIdx);
      final manufacturer = getCell(manIdx);
      final package = getCell(packIdx);
      // Убираем пробелы вокруг дефиса/тире в норме расхода
      final rateStr = getCell(rateIdx).replaceAll(RegExp(r'\s*[-–—]\s*'), '-');
      final priceStr = getCell(priceIdx);
      final description = getCell(descIdx);
      final unitStr = getCell(unitIdx);

      // Нормализация
      double? price;
      if (priceStr.isNotEmpty) {
        price = double.tryParse(priceStr.replaceAll(',', '.').replaceAll(RegExp(r'[^\d.]'), ''));
        if (price == null) {
          stats.skipped++;
          stats.skippedDetails.add({'row': i+1, 'name': name, 'reason': 'Некорректная цена'});
          continue;
        }
      } else if (!ignoreEmptyCells) {
         price = null; // Затрем цену в БД, если разрешено
      }

      List<String> cultures = [];
      final cultStr = getCell(cultIdx);
      if (cultStr.isNotEmpty) {
         for (var c in DataNormalizer.splitRespectingBrackets(cultStr)) {
            final norm = DataNormalizer.normalizeCategoryNameSync(c, isCulture: true, knownCultures: knownCultures, knownDiseases: knownDiseases);
            if (norm.isNotEmpty) {
              cultures.add(norm);
              if (!knownCultures.contains(norm)) {
                stats.newCultures.add(norm);
                knownCultures.add(norm);
            }
            }
         }
      }

      List<String> diseases = [];
      final disStr = getCell(disIdx);
      if (disStr.isNotEmpty) {
         for (var d in DataNormalizer.splitRespectingBrackets(disStr)) {
            final norm = DataNormalizer.normalizeCategoryNameSync(d, isCulture: false, knownCultures: knownCultures, knownDiseases: knownDiseases);
            if (norm.isNotEmpty) {
               diseases.add(norm);
               if (!knownDiseases.contains(norm)) {
                stats.newDiseases.add(norm);
                knownDiseases.add(norm);
               }
            }
         }
      }

      final compositionStr = getCell(compIdx);
      
      // НОВАЯ ЛОГИКА ПАРСИНГА ДВ
      List<ProductActiveIngredient> parsedAIs = [];
      if (compositionStr.isNotEmpty) {
        final rawIngredients = DataNormalizer.parseComposition(compositionStr);
        for (var item in rawIngredients) {
          final rawName = item['substance'] ?? '';
          // Нормализуем название ДВ
          final normName = DataNormalizer.normalizeActiveIngredientName(rawName, knownActiveIngredients);
          
          if (normName.isNotEmpty) {
            final qtyStr = item['qty'];
            final qty = qtyStr != null && qtyStr.isNotEmpty ? double.tryParse(qtyStr.replaceAll(',', '.')) : null;
            
            parsedAIs.add(ProductActiveIngredient(
              name: normName,
              concentration: qty,
              unit: item['unit'] ?? '',
            ));
            
            // Если это новое ДВ, запоминаем его для следующих строк
            if (!knownActiveIngredients.contains(normName)) {
              knownActiveIngredients.add(normName);
            }
          }
        }
      }


      // --- Сборка нормы расхода с учётом колонки единиц ---
      String finalRate = rateStr;
      if (rateStr.isNotEmpty && unitStr.isNotEmpty) {
        // Проверяем, есть ли уже буквы/слэш в норме (значит, единица уже есть)
        final hasFullUnitInRate = RegExp(
          r'/\s*(га|т|кг|л|шт)\b',
          caseSensitive: false,
        ).hasMatch(rateStr);

        if (!hasFullUnitInRate) {
          if (unitStr.contains('/')) {
            finalRate = '$rateStr $unitStr';
          } else {
            finalRate = '$rateStr $unitStr/га';
          }
        }
      }

      // --- Сборка фасовки с учётом колонки единиц ---
      String finalPackage = package;
      if (package.isNotEmpty && unitStr.isNotEmpty) {
        final hasUnitInPackage = RegExp(
          r'\b(мг|мл|кг|г|л|шт|уп)\b',
          caseSensitive: false,
        ).hasMatch(package);
        if (!hasUnitInPackage) {
          // Берём числитель из единицы: "л/га" → "л", "л" → "л"
          final numerator = unitStr.contains('/') ? unitStr.split('/').first : unitStr;
          finalPackage = '$package $numerator';
        }
      }

      products.add(Product(
        name: name,
        category: category,
        composition: composition.isNotEmpty ? composition : null,
        manufacturer: manufacturer.isNotEmpty ? manufacturer : null,
        package: finalPackage.isNotEmpty ? finalPackage : null,
        consumptionRate: finalRate.isNotEmpty ? finalRate : null,
        rateUnit: finalRate.isNotEmpty 
            ? DataNormalizer.extractRateUnit(finalRate) 
            : null,  
        price: price,
        description: description.isNotEmpty ? description : null,
        cultures: cultures,
        diseases: diseases,
        activeIngredients: parsedAIs,
      ));
      stats.accepted++;
    }
    return products;
  }

  // === 3. ПОИСК ДУБЛЕЙ ===
  static List<DuplicateGroup> findDuplicates(List<Product> products, Map<Product, String> productToSheet) {
    final Map<String, List<DuplicateVariant>> grouped = {};
    
    for (var p in products) {
      final normName = p.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final sheetName = productToSheet[p] ?? 'Unknown'; 
      grouped.putIfAbsent(normName, () => []).add(
        DuplicateVariant(sheetName: sheetName, rowIndex: 0, product: p)
      );
    }

    final duplicates = <DuplicateGroup>[];
    grouped.forEach((normName, variants) {
      if (variants.length > 1) {
        duplicates.add(DuplicateGroup(normalizedName: normName, variants: variants));
      }
    });
    return duplicates;
  }

  // === 4. УМНОЕ СЛИЯНИЕ ДУБЛЕЙ ===
  static Product mergeDuplicates(DuplicateGroup group, String? prioritySheetName, {int? variantIndex}) {
    // 1. Находим приоритетный вариант
    DuplicateVariant priorityVariant;
    if (variantIndex != null && variantIndex >= 0 && variantIndex < group.variants.length) {
      priorityVariant = group.variants[variantIndex];
    } else {
      priorityVariant = group.variants.firstWhere(
        (v) => v.sheetName == prioritySheetName,
        orElse: () => group.variants.first,
      );
    }
    var merged = priorityVariant.product;

    // 2. Дополняем пустые поля из других вариантов
    for (var variant in group.variants) {
      if (identical(variant, priorityVariant)) continue;
      var p = variant.product;
            
      merged = Product(
        id: merged.id,
        name: merged.name,
        category: merged.category.isNotEmpty ? merged.category : p.category,
        composition: merged.composition ?? p.composition,
        manufacturer: merged.manufacturer ?? p.manufacturer,
        package: merged.package ?? p.package,
        consumptionRate: merged.consumptionRate ?? p.consumptionRate,
        price: merged.price ?? p.price,
        description: merged.description ?? p.description,
        cultures: {...merged.cultures, ...p.cultures}.toList(),
        diseases: {...merged.diseases, ...p.diseases}.toList(),
      );
    }
    return merged;
  }

  // === 5. ЭКСПОРТ ДУБЛЕЙ ===
  static Future<void> exportDuplicatesToExcel(List<DuplicateGroup> duplicates) async {
    final excel = Excel.createExcel();
    final sheet = excel['Дубли'];
    
    sheet.appendRow([
      TextCellValue('ЛИСТ'), TextCellValue('Название'), TextCellValue('Тип'),
      TextCellValue('Состав'), TextCellValue('Описание'), TextCellValue('Норма'),
      TextCellValue('Фасовка'), TextCellValue('Цена'), TextCellValue('Производитель'),
      TextCellValue('Культуры'), TextCellValue('Болезни'),
    ]);

    for (var group in duplicates) {
      for (var variant in group.variants) {
        var p = variant.product;
        sheet.appendRow([
          TextCellValue(variant.sheetName),
          TextCellValue(p.name),
          TextCellValue(p.category),
          TextCellValue(p.composition ?? ''),
          TextCellValue(p.description ?? ''),
          TextCellValue(p.consumptionRate ?? ''),
          TextCellValue(p.package ?? ''),
          p.price != null ? DoubleCellValue(p.price!) : TextCellValue(''),
          TextCellValue(p.manufacturer ?? ''),
          TextCellValue(p.cultures.join(', ')),
          TextCellValue(p.diseases.join(', ')),
        ]);
      }
    }

    final bytes = excel.save();
    if (bytes == null) return;

    final uint8Bytes = Uint8List.fromList(bytes); // Конвертируем в Uint8List

    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/duplicates_${DateTime.now().millisecondsSinceEpoch}.xlsx');
    await file.writeAsBytes(uint8Bytes);

    await FilePicker.saveFile(
      dialogTitle: 'Сохранить дубли',
      fileName: 'duplicates.xlsx',
      bytes: uint8Bytes, // Передаем Uint8List
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );

  }

  // === 6. ПРИМЕНЕНИЕ ИМПОРТА ===
  static Future<ImportResult> applyImport(ImportState state) async 
  { try{
      final db = DatabaseHelper.instance;
      final database = await db.database;
      
      int added = 0;
      int updated = 0;
      int skipped = 0;
      List<String> errors = [];

      final allProducts = await db.getAllProducts();
      final existingProductsMap = {
        for (var prod in allProducts)
          prod.name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase(): prod
      };


      await database.transaction((txn) async {
        for (var p in state.parsedProducts) {
          final normName = p.name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
          final existingProduct = existingProductsMap[normName];
          final isExisting = existingProduct != null;

          // 1. Применяем маппинг типов из шага "Типы"
          final String finalCategory;
          if (state.typeMappings.containsKey(p.category)) {
            // Пользователь явно выбрал тип → нормализуем на всякий случай
            finalCategory = DataNormalizer.normalizeProductType(state.typeMappings[p.category]!);
          } else {
            // Не маппил: пробуем нормализовать, но если не получается — оставляем как в файле
            final norm = DataNormalizer.normalizeProductType(p.category);
            finalCategory = norm == 'Другое' ? p.category : norm;
          }

          // 2. Валидация для НОВЫХ препаратов
          if (!isExisting && finalCategory.trim().isEmpty) {
            skipped++;
            errors.add('${p.name}: нет категории (пропущен)');
            continue;
          }

          // 3. Обновление существующего
          if (isExisting) {
            if (state.mode == ImportMode.addOnly) {
              skipped++;
              continue;
            }

            final id = existingProduct.id!;

            if (state.ignoreEmptyCells) {
              final mergedProduct = Product(
                id: id,
                name: p.name,
                // ИСПОЛЬЗУЕМ finalCategory, а не p.category
                category: finalCategory.isNotEmpty ? finalCategory : existingProduct.category,
                composition: p.composition ?? existingProduct.composition,
                manufacturer: p.manufacturer ?? existingProduct.manufacturer,
                package: p.package ?? existingProduct.package,
                consumptionRate: p.consumptionRate ?? existingProduct.consumptionRate,
                price: p.price ?? existingProduct.price,
                description: p.description ?? existingProduct.description,
                cultures: p.cultures.isNotEmpty ? p.cultures : existingProduct.cultures,
                diseases: p.diseases.isNotEmpty ? p.diseases : existingProduct.diseases,
                activeIngredients: p.activeIngredients.isNotEmpty ? p.activeIngredients : [],
              );
              await db.updateProductWithExecutor(mergedProduct, txn);
              updated++;
            } else {
              // ❗ Заменяем category на finalCategory
              await db.updateProductWithExecutor(
                p.copyWith(id: id, category: finalCategory),
                txn,
              );
              updated++;
            }
          }
          // 4. Добавление нового
          else {
            if (state.mode == ImportMode.updateOnly) {
              skipped++;
              continue;
            }
            // ❗ Вставляем с finalCategory (чтобы работал маппинг типов)
            final productToInsert = p.copyWith(category: finalCategory);
            final newId = await db.insertProductWithExecutor(productToInsert, txn);
            added++;
            existingProductsMap[normName] = productToInsert.copyWith(id: newId);
          }
        }
      }).timeout(
              const Duration(seconds: 60),
              onTimeout: () {
                throw Exception(
                  'Импорт занял больше 60 секунд и был прерван. '
                  'Скорее всего, в БД осталась блокировка — перезапустите приложение.',
                );
              },
            );
      
      return ImportResult(
        added: added, 
        updated: updated, 
        skipped: skipped, 
        errors: errors,
        newCultures: state.sheetStats.values.fold(0, (sum, s) => sum + s.newCultures.length),
        newDiseases: state.sheetStats.values.fold(0, (sum, s) => sum + s.newDiseases.length),
      );
  } catch (e, st) {
    AppLogger().e(
      'applyImport: ошибка импорта каталога '
      '(продуктов в очереди: ${state.parsedProducts.length}, режим: ${state.mode})',
      error: e,
      stackTrace: st,
    );
    rethrow; // Важно: пробрасываем дальше, чтобы UI показал ошибку
  }
    
  }

}