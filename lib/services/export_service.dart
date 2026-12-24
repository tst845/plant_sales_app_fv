// lib/services/export_service.dart
import 'dart:typed_data';
// import 'package:excel/excel.dart' hide Border;
import 'package:excel_plus/excel_plus.dart' hide Border;

import '../models/product.dart';
import '../models/order.dart';
import '../screens/calculator_manager.dart' show CalcItem;
import '../utils/money.dart';

/// Сервис формирования Excel-файлов экспорта.
/// Только генерация байтов — диалоги, прогресс и FilePicker остаются в UI.
class ExportService {
  ExportService._();

  /// Каталог: простой экспорт (лист «Каталог», 11 колонок).
  /// Колонка «Ед. изм. нормы» стоит сразу после «Норма расхода» — подряд
  /// с составом и фасовкой, как при импорте каталога.
  static Uint8List buildCatalogExcel(List<Product> products) {
    final excel = Excel.createExcel();
    final sheet = excel['Каталог'];
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    sheet.appendRow([
      TextCellValue('Название'),
      TextCellValue('Тип'),
      TextCellValue('Действующие вещества'),
      TextCellValue('Описание'),
      TextCellValue('Норма расхода'),
      TextCellValue('Ед. изм. нормы'),
      TextCellValue('Фасовка'),
      TextCellValue('Цена, руб.'),
      TextCellValue('Производитель'),
      TextCellValue('Культуры'),
      TextCellValue('Болезни'),
    ]);

    for (final p in products) {
      sheet.appendRow([
        TextCellValue(p.name),
        TextCellValue(p.category),
        TextCellValue(p.composition ?? ''),
        TextCellValue(p.description ?? ''),
        TextCellValue(p.consumptionRate ?? ''),
        TextCellValue(p.rateUnit ?? ''),
        TextCellValue(p.package ?? ''),
        p.priceCents != null ? DoubleCellValue(p.priceCents! / 100.0) : TextCellValue(''),
        TextCellValue(p.manufacturer ?? ''),
        TextCellValue(p.cultures.join(', ')),
        TextCellValue(p.diseases.join(', ')),
      ]);
    }

    final bytes = excel.save();
    if (bytes == null) throw Exception('Не удалось сгенерировать файл');
    return Uint8List.fromList(bytes);
  }
  /// Бэкап всех заказов: два листа — «Заказы» (шапки) и «Позиции» (тело).
  /// В «Позициях» единица нормы и единица цены — отдельными колонками.
  static Uint8List buildOrdersBackupExcel(List<Order> orders) {
    final excel = Excel.createExcel();
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final sheetOrders = excel['Заказы'];
    sheetOrders.appendRow([
      TextCellValue('ID заказа'),
      TextCellValue('Дата'),
      TextCellValue('Клиент'),
      TextCellValue('Статус'),
      TextCellValue('Примечание'),
      TextCellValue('Итоговая сумма'),
    ]);

    final sheetItems = excel['Позиции'];
    sheetItems.appendRow([
      TextCellValue('ID заказа'),
      TextCellValue('ID Препарата'),
      TextCellValue('Наименование'),
      TextCellValue('Цена (базовая)'),
      TextCellValue('Скидка, % (Пример: 5,5 = 5,5%; −5 = наценка 5%)'),
      TextCellValue('Норма расхода'),
      TextCellValue('Ед. изм. нормы'),
      TextCellValue('Площадь / объём'),
      TextCellValue('Ед. цены'),
      TextCellValue('Стоимость позиции'),
    ]);

    for (final order in orders) {
      final dateStr =
          '${order.orderDate.day}.${order.orderDate.month}.${order.orderDate.year}';

      sheetOrders.appendRow([
        IntCellValue(order.id!),
        TextCellValue(dateStr),
        TextCellValue(order.clientName),
        TextCellValue(order.status),
        TextCellValue(order.notes ?? ''),
        DoubleCellValue(order.totalAmountCents / 100.0),
      ]);

      for (final item in order.items) {
        sheetItems.appendRow([
          IntCellValue(order.id!),
          item.productId != null
              ? IntCellValue(item.productId!)
              : TextCellValue(''),
          TextCellValue(item.productName),
          DoubleCellValue(item.basePriceCents / 100.0),
          DoubleCellValue(item.discountBp / 100.0),
          DoubleCellValue(item.rate),
          TextCellValue(item.rateUnit ?? ''),
          DoubleCellValue(item.area),
          TextCellValue(item.packageUnit),
          DoubleCellValue(item.totalPriceCents / 100.0),
        ]);
      }
    }

    final bytes = excel.save();
    if (bytes == null) throw Exception('Ошибка генерации');
    return Uint8List.fromList(bytes);
  }

  /// Один заказ (для отправки клиенту или сохранения).
  /// Состав колонок задаётся [columns] (диалог выбора в UI).
  /// [compositions] — карта productId → строка ДВ (из каталога).
  static Uint8List buildOrderExcel(
    Order order,
    Map<String, bool> columns,
    Map<int, String?> compositions,
  ) {
    final excel = Excel.createExcel();
    final sheet = excel['Заказ'];
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final dateStr =
        '${order.orderDate.day}.${order.orderDate.month}.${order.orderDate.year}';
    sheet.appendRow([TextCellValue('Заказ №${order.id ?? "Черновик"}')]);
    sheet.appendRow([TextCellValue('Клиент:'), TextCellValue(order.clientName)]);
    sheet.appendRow([
      TextCellValue('Дата:'),
      TextCellValue(dateStr),
      TextCellValue('Статус:'),
      TextCellValue(order.status),
    ]);
    sheet.appendRow([TextCellValue('')]);


    // Заголовки. Единица нормы идёт вместе с нормой, если не отключена явно.
    final bool showRate = columns['rate'] ?? false;
    final bool showRateUnit = columns['rateUnit'] ?? true;
    final bool showRateWithUnit = showRate && showRateUnit;
    final headers = <TextCellValue>[];
    if (columns['name'] ?? false) headers.add(TextCellValue('Наименование'));
    if (columns['composition'] ?? false) headers.add(TextCellValue('Действующие вещества'));
    if (columns['basePrice'] ?? false) headers.add(TextCellValue('Цена (прайс)'));
    if (columns['discount'] ?? false) headers.add(TextCellValue('Скидка, % (5,5 = 5,5%; −5 = наценка 5%)'));
    if (columns['finalPrice'] ?? false) headers.add(TextCellValue('Цена'));
    if (showRate) {
      headers.add(TextCellValue('Норма расхода'));
      if (showRateUnit) headers.add(TextCellValue('Ед. изм. нормы'));
    }
    if (columns['area'] ?? false) headers.add(TextCellValue('Площадь / объём'));
    if (columns['volume'] ?? false) headers.add(TextCellValue('Требуемый объем'));
    if (columns['total'] ?? false) headers.add(TextCellValue('Стоимость'));

    if (headers.isEmpty) throw Exception('Не выбрано ни одной колонки');
    sheet.appendRow(headers);

    // Строки
    for (final item in order.items) {
      final rowData = <CellValue?>[];
      if (columns['name'] ?? false) rowData.add(TextCellValue(item.productName));
      if (columns['composition'] ?? false) {
        final comp = item.productId != null ? (compositions[item.productId] ?? '') : '';
        rowData.add(TextCellValue(comp));
      }
      if (columns['basePrice'] ?? false) rowData.add(DoubleCellValue(item.basePriceCents / 100.0));
      if (columns['discount'] ?? false) rowData.add(DoubleCellValue(item.discountBp / 100.0));
      if (columns['finalPrice'] ?? false) rowData.add(DoubleCellValue(item.discountedPriceCents / 100.0));
      if (showRate) {
        rowData.add(DoubleCellValue(item.rate));
        if (showRateUnit) rowData.add(TextCellValue(item.rateUnit ?? ''));
      }
      if (columns['area'] ?? false) rowData.add(DoubleCellValue(item.area));
      if (columns['volume'] ?? false) {
        rowData.add(TextCellValue(
          '${item.requiredVolume.toStringAsFixed(2)} '
          '${item.rateUnit?.split('/').first ?? item.packageUnit}',
        ));
      }
      if (columns['total'] ?? false) rowData.add(DoubleCellValue(item.totalPriceCents / 100.0));
      sheet.appendRow(rowData);
    }

    if (columns['total'] ?? false) {
      final totalRow = List<CellValue?>.generate(headers.length - 1, (_) => TextCellValue(''));
      totalRow.add(DoubleCellValue(order.totalAmountCents / 100.0));
      sheet.appendRow(totalRow);
    }

    if (order.notes != null && order.notes!.isNotEmpty) {
      sheet.appendRow([TextCellValue('')]);
      sheet.appendRow([TextCellValue('Примечание:'), TextCellValue(order.notes!)]);
    }

    final bytes = excel.save();
    if (bytes == null) throw Exception('Ошибка генерации файла');
    return Uint8List.fromList(bytes);
  }

    /// Каталог с опциональными колонками расчётов из калькулятора.
  /// Базовые колонки всегда включают «Ед. изм. нормы» после «Норма расхода».
  /// [calcItems] != null — calc-колонки включены (каждая по своему флагу).
  static Uint8List buildCatalogWithCalcsExcel(
    List<Product> products, {
    List<CalcItem>? calcItems,
    bool expPercent = false,
    bool expRub = false,
    bool expCalcRate = false,
    bool expFinalPack = false,
    bool expFinalHa = false,
  }) {
    final hasCalc = calcItems != null;
    final excel = Excel.createExcel();
    final sheet = excel['Каталог'];
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final headers = <TextCellValue>[
      TextCellValue('Название'),
      TextCellValue('Тип'),
      TextCellValue('Действующие вещества'),
      TextCellValue('Описание'),
      TextCellValue('Норма расхода'),
      TextCellValue('Ед. изм. нормы'),
      TextCellValue('Фасовка'),
      TextCellValue('Цена, руб.'),
      TextCellValue('Производитель'),
      TextCellValue('Культуры'),
      TextCellValue('Болезни'),
    ];
    if (hasCalc) {
      if (expPercent) headers.add(TextCellValue('Скидка, % (Пример: 5,5 = 5,5%; −5 = наценка 5%)'));
      if (expRub) headers.add(TextCellValue('Скидка, руб.'));
      if (expCalcRate) headers.add(TextCellValue('Норма (калькулятор)'));
      if (expFinalPack) headers.add(TextCellValue('Итоговая цена за упак.'));
      if (expFinalHa) headers.add(TextCellValue('Итоговая цена за га'));
    }
    sheet.appendRow(headers);

    for (final p in products) {
      final rowData = <CellValue?>[
        TextCellValue(p.name),
        TextCellValue(p.category),
        TextCellValue(p.composition ?? ''),
        TextCellValue(p.description ?? ''),
        TextCellValue(p.consumptionRate ?? ''),
        TextCellValue(p.rateUnit ?? ''),
        TextCellValue(p.package ?? ''),
        p.priceCents != null ? DoubleCellValue(p.priceCents! / 100.0) : TextCellValue(''),
        TextCellValue(p.manufacturer ?? ''),
        TextCellValue(p.cultures.join(', ')),
        TextCellValue(p.diseases.join(', ')),
      ];

      if (hasCalc) {
        CalcItem? calcItem;
        try {
          calcItem = calcItems!.firstWhere((e) => e.productId == p.id);
        } catch (_) {}

        if (expPercent) {
          rowData.add(TextCellValue(
            calcItem?.discountBp != null
                ? (calcItem!.discountBp! / 10000).toStringAsFixed(4)
                : '',
          ));
        }
        if (expRub) {
          rowData.add(calcItem?.rubCents != null
              ? DoubleCellValue(calcItem!.rubCents! / 100.0)
              : TextCellValue(''));
        }
        if (expCalcRate) {
          // Норма и единица — одной колонкой (текстом)
          if (calcItem != null) {
            final unit = calcItem.rateUnit;
            final rateStr = (unit != null && unit.isNotEmpty)
                ? '${calcItem.rate} $unit'
                : calcItem.rate.toString();
            rowData.add(TextCellValue(rateStr));
          } else {
            rowData.add(TextCellValue(''));
          }
        }
        if (expFinalPack || expFinalHa) {
          int? finalPackCents;
          int? finalHaCents;
          if (calcItem != null && calcItem.discountBp != null) {
            finalPackCents = Money.applyDiscount(calcItem.basePriceCents, calcItem.discountBp!);
            finalHaCents = Money.roundHalfEven(finalPackCents * calcItem.rate);
          }
          if (expFinalPack) {
            rowData.add(finalPackCents != null
                ? DoubleCellValue(finalPackCents / 100.0)
                : TextCellValue(''));
          }
          if (expFinalHa) {
            rowData.add(finalHaCents != null
                ? DoubleCellValue(finalHaCents / 100.0)
                : TextCellValue(''));
          }
        }
      }

      sheet.appendRow(rowData);
    }

    final bytes = excel.save();
    if (bytes == null) throw Exception('Ошибка генерации');
    return Uint8List.fromList(bytes);
  }

}// end class