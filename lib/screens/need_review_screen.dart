// lib\screens\need_review_screen.dart
import 'package:flutter/material.dart';
import '../models/need_item.dart';
import '../models/product.dart';
import '../models/order.dart';
import '../database/database_helper.dart';
import 'calculator_manager.dart';
import 'order_manager.dart';
import '../main.dart';
import '../utils/data_normalizer.dart';
import '../models/units.dart';
import '../constants/units.dart';

class NeedReviewScreen extends StatefulWidget {
  final List<NeedItem> items;
  final MassInputMode mode;
  const NeedReviewScreen({super.key, required this.items, required this.mode});

  @override
  State<NeedReviewScreen> createState() => _NeedReviewScreenState();
}

class _NeedReviewScreenState extends State<NeedReviewScreen> {
  List<NeedItem> _processedItems = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _processItems();
  }

  void _addWarning(NeedItem item, String warning) {
    item.warning = item.warning == null ? warning : '${item.warning} $warning';
  }

  Future<void> _processItems() async {
    final allProducts = await DatabaseHelper.instance.getAllProducts();
    _processedItems.clear(); 

    // Индексы существующих продуктов: exact + по нормализованному ключу
    final Map<String, Product> existingExact = {};
    final Map<String, Product> existingByKey = {};
    for (final p in allProducts) {
      existingExact[p.name] = p;
      existingByKey.putIfAbsent(DataNormalizer.normalizeProductNameKey(p.name), () => p);
    }

    // Частота имён (по нормализованному ключу)
    final Map<String, int> nameCounts = {};
    for (var item in widget.items) {
      final key = DataNormalizer.normalizeProductNameKey(item.rawName);
      if (key.isNotEmpty) {
        nameCounts[key] = (nameCounts[key] ?? 0) + 1;
      }
    }

    for (var item in widget.items) {
      // 1. СБРОС СТАТУСОВ
      item.warning = null;
      item.error = null;
      item.orderBlockReason = null;
      item.rateFromDb = false;
      item.matchedProduct = null;  

      // Нормализуем отображаемое имя (кроме случая relink с пустым новым именем)
      if (widget.mode != MassInputMode.relink || item.rawName.trim().isNotEmpty) {
        item.rawName = DataNormalizer.normalizeProductNameDisplay(item.rawName);
      }

      final nameKey = DataNormalizer.normalizeProductNameKey(item.rawName);
      
      // Нормализуем тип (приводим "Гербециды" к "Гербицид")
      if (item.type != null) {
        item.type = DataNormalizer.normalizeProductType(item.type!);
      }

      // 2. ОБЩИЕ ПРОВЕРКИ
      // Проверка на дубликаты внутри введенного списка
      // В _processItems, заменить блок с дубликатами на:
      if (nameCounts[nameKey] != null && nameCounts[nameKey]! > 1) {
        if (widget.mode == MassInputMode.need) {
          item.error = 'Дубликат в списке. В заказе может быть только одна позиция на препарат.';
        } else if (widget.mode == MassInputMode.catalogAdd) {
          item.error = 'Дубликат в списке. В каталоге не может быть двух препаратов с одинаковым названием.';
        } else {
          item.error = 'Дубликат в списке. Удалите лишнюю позицию или измените название.';
        }
      }

      // Поиск совпадения в БД: точное имя, затем нормализованный ключ
      final existingProduct = existingExact[item.rawName] ?? existingByKey[nameKey];
      if (existingProduct != null) {
        item.matchedProduct = existingProduct;
      }

      

      // 3. СПЕЦИФИЧЕСКИЕ ПРОВЕРКИ ПО РЕЖИМАМ
      if (widget.mode == MassInputMode.catalogAdd) {
        if (existingProduct != null) {
          item.error = 'Препарат с таким именем уже есть в каталоге (Тип: ${existingProduct.category}).';
        }
      } 
      else if (widget.mode == MassInputMode.relink) {
        final oldKey = DataNormalizer.normalizeProductNameKey(item.oldRawName);
        
        if (nameKey == oldKey) {
          // Имя не менялось
          if (existingProduct != null) {
            item.warning = 'Препарат найден в каталоге.';
          }
        } else {
          // Имя менялось
          if (existingProduct != null) {
            item.warning = 'В каталоге уже есть препарат с новым именем. Позиции из заказов будут привязаны к нему.';
          }
        }
      }
      else if (widget.mode == MassInputMode.need) {
        if (existingProduct == null) {
          item.warning = 'Не найден в каталоге. Будет добавлен как текст.';
        } else {
          final p = existingProduct;

          // Подтягиваем цену из БД, если не введена
          if (item.priceCents == null && p.priceCents != null) {
            item.priceCents = p.priceCents;
          }

          // Предупреждение о расхождении цены
          if (item.price != null && p.price != null && p.price! > 0) {
            if ((item.price! - p.price!).abs() > 0.01) {
              final discount = ((p.price! - item.price!) / p.price!) * 100;
              final sign = discount >= 0 ? 'скидка' : 'наценка';
              _addWarning(item, 'Цена ${item.price!.toStringAsFixed(2)} ₽ '
                  'отличается от указанной в каталоге: ${p.price!.toStringAsFixed(2)} ₽. '
                  'Будет рассчитана $sign ${discount.abs().toStringAsFixed(1)}%.');
            }
          }
          
          // 1. Подтягиваем норму из БД, если не введена
          if (item.rate == null && p.consumptionRate != null) {
            final match = RegExp(r'(\d+[.,]?\d*)').firstMatch(p.consumptionRate!);
            if (match != null) {
              item.rate = double.tryParse(match.group(1)!.replaceAll(',', '.'));
              item.rateFromDb = true;
            }
          }

          // 2. Проверка выхода за норму расхода
          if (item.rate != null && p.consumptionRate != null) {
            final bounds = p.consumptionRate!.replaceAll(',', '.').split('-');
            if (bounds.length == 2) {
              final min = double.tryParse(bounds[0]);
              final max = double.tryParse(bounds[1]);
              if (min != null && max != null && (item.rate! < min || item.rate! > max)) {
                final unit = p.rateUnit != null ? ' ${p.rateUnit}' : '';
                _addWarning(item, 'Норма ${item.rate} вне диапазона (${p.consumptionRate}$unit).');
              }
            }
          }

           // 3. Математическая проверка: (Норма * Площадь = Кол-во)
          if (item.rate != null && item.area != null && item.quantity != null) {
            double calcQty = item.rate! * item.area!;
            if ((calcQty - item.quantity!).abs() > 0.1) { // Погрешность 0.1
              _addWarning(item, 'Не сходится: Норма × Площадь ≠ Кол-во. Очистите лишнее поле.');
            }
          }

          // 4. Проверка совпадения единиц нормы с каталогом
          final pUnit = p.rateUnit;
          if (pUnit != null && pUnit.isNotEmpty && item.effectiveRateUnit != pUnit) {
            item.orderBlockReason =
                'Единицы нормы не совпадают с каталогом ($pUnit). '
                'При добавлении в заказ будет активирована синхронизация с калькулятором.';
          }

        }
      }

      _processedItems.add(item);
    }

    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _transfer({required bool includeOrder}) async {
    // === ПРОВЕРКА КОНФЛИКТОВ С АКТИВНЫМ ЗАКАЗОМ ===
    if (includeOrder) {
      final activeOrder = OrderManager.instance.activeOrder.value;
      if (activeOrder != null && activeOrder.items.isNotEmpty) {
        final conflicts = _processedItems
            .where((item) => item.matchedProduct != null &&
                   activeOrder.items.any((o) => o.productId == item.matchedProduct!.id))
            .map((item) => item.matchedProduct!.name)
            .toList();

        if (conflicts.isNotEmpty && mounted) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Конфликт с активным заказом'),
              content: Text(
                'В текущем активном заказе уже есть препараты:\n'
                '${conflicts.join(", ")}.\n\n'
                'Эти позиции не будут добавлены повторно (их данные в заказе сохранятся). '
                'Остальные препараты будут добавлены. Продолжить?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Отмена'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Продолжить'),
                ),
              ],
            ),
          );
          if (confirmed != true) return; // Прерываем перенос
        }
      }
    }

    // === ЛОГИКА ПЕРЕНОСА (ваш существующий код) ===
    int addedToCalc = 0;
    int addedToOrder = 0;

    List<OrderItem> newOrderItems = [];
    if (includeOrder) {
      if (OrderManager.instance.activeOrder.value == null) {
        OrderManager.instance.startNewOrder();
      }
      newOrderItems = List.from(OrderManager.instance.activeOrder.value!.items);
    }

    final initialOrderItemsCount = newOrderItems.length;
    
    for (var item in _processedItems) {
      if (item.matchedProduct != null) {
        final p = item.matchedProduct!;
        
        if (CalculatorManager.instance.addProduct(p)) {
          // Передаём пользовательскую норму и единицу из потребности,
          // если они отличаются от каталожных
          if (item.rate != null) {
            CalculatorManager.instance.updateRate(p.id!, item.rate.toString());
          }
          final userUnit = item.effectiveRateUnit;
          if (userUnit != p.rateUnit) {
            CalculatorManager.instance.updateRateUnit(p.id!, userUnit);
          }
          if (item.price != null && p.price != null && p.price! > 0
              && (item.price! - p.price!).abs() > 0.01) {
            final discount = ((p.price! - item.price!) / p.price!) * 100;
            CalculatorManager.instance.updatePercent(p.id!, discount.toString());
          }
          addedToCalc++;
        }

        if (includeOrder) {
          double finalRate = double.parse((item.rate ?? 1.0).toStringAsFixed(3));
          double finalArea;
          if (item.area != null) {
            finalArea = double.parse(item.area!.toStringAsFixed(3));
          } else if (item.quantity != null && finalRate > 0) {
            finalArea = double.parse((item.quantity! / finalRate).toStringAsFixed(3));
          } else {
            finalArea = 1.0;
          }
          
          final alreadyInOriginalOrder = newOrderItems
              .sublist(0, initialOrderItemsCount)
              .any((o) => o.productId == p.id);
          
          if (!alreadyInOriginalOrder) {
            double basePrice = p.price ?? 0.0;
            double discount = 0.0;

            if (basePrice > 0 && item.price != null && item.price! > 0) {
              if ((item.price! - basePrice).abs() > 0.01) {
                // ОКРУГЛЯЕМ ДО 3 ЗНАКОВ
                discount = ((basePrice - item.price!) / basePrice) * 100;
              }
            } else if (basePrice == 0 && item.price != null) {
              basePrice = item.price!;
            }

            newOrderItems.add(OrderItem(
              productId: p.id,
              productName: p.name,
              basePrice: basePrice,
              discountPercent: discount,
              rate: finalRate,
              rateUnit: item.effectiveRateUnit,
              area: finalArea,
              packageUnit: p.derivePackageUnit(),
            ));
            addedToOrder++;
          }
        }
      } else {
        if (includeOrder) {
          if (!newOrderItems.any((o) => o.productName == item.rawName)) {
            newOrderItems.add(OrderItem(
              productId: null,
              productName: item.rawName,
              basePrice: item.price ?? 0.0,
              discountPercent: 0.0,
              rate: item.rate ?? 1.0,
              rateUnit: item.rateUnit,
              area: item.area ?? 1.0,
              packageUnit: 'ед.',
            ));
            addedToOrder++;
          }
        }
      }
    }

    if (includeOrder) {
      OrderManager.instance.updateItems(newOrderItems);
      CalculatorManager.instance.syncWithOrderItems(newOrderItems);
      OrderManager.instance.isSyncedWithCalculator.value = true;

      // Явно триггерим обновление UI
      DatabaseHelper.dbUpdateTrigger.value++; 
      mainScreenTabNotifier.value = 2; // Переходим на вкладку Заказы
    } else {
      mainScreenTabNotifier.value = 1; // Переходим на вкладку Калькулятор
    }

    // === УВЕДОМЛЕНИЕ О ЗАВЕРШЕНИИ ===
    if (mounted) {
      String msg;
      if (includeOrder) {
        // Получаем имя заказа
        final activeOrder = OrderManager.instance.activeOrder.value;
        final clientName = activeOrder?.clientName.trim() ?? '';
        final orderName = clientName.isEmpty ? 'Черновик' : clientName;
        
        msg = 'Добавлено в заказ "$orderName": $addedToOrder, В калькулятор: $addedToCalc';
      } else {
        msg = 'Добавлено в калькулятор: $addedToCalc';
      }

      Navigator.popUntil(context, (route) => route.isFirst);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

    /// Форматирует норму с единицей, если у matched-продукта она известна.
  String _formatRateWithUnit(NeedItem item) {
    final unit = item.matchedProduct?.rateUnit;
    return unit != null ? '${item.rate} $unit' : '${item.rate}';
  }
  (double, double)? _parseCatalogRateRange(String? consumptionRate) {
    if (consumptionRate == null || consumptionRate.isEmpty) return null;
    final match = RegExp(r'(\d+[.,]?\d*)(?:\s*[-–—]\s*(\d+[.,]?\d*))?').firstMatch(consumptionRate);
    if (match == null) return null;
    final minRate = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (minRate == null) return null;
    final maxStr = match.group(2);
    final maxRate = maxStr != null ? double.tryParse(maxStr.replaceAll(',', '.')) : minRate;
    return (minRate, maxRate ?? minRate);
  }

  void _showMassFixDialog() {
    const tol = 0.01;
    int rateFixCount = 0;
    int unitFixCount = 0;

    for (final item in _processedItems) {
      final p = item.matchedProduct;
      if (p == null) continue;

      final range = _parseCatalogRateRange(p.consumptionRate);
      if (range != null) {
        final (minR, maxR) = range;
        if (item.rate == null) {
          rateFixCount++;
        } else {
          final r = item.rate!;
          if (r < minR - tol || r > maxR + tol) rateFixCount++;
          else if (maxR == minR && (r - minR).abs() > tol) rateFixCount++;
        }
      }

      if (p.rateUnit != null && p.rateUnit!.isNotEmpty) {
        if (item.rateUnit != p.rateUnit) unitFixCount++;
      }
    }

    bool fixRate = false;
    bool fixUnit = false;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            titlePadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            title: Row(
              children: [
                const Expanded(
                  child: Text('Исправить норму?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'При подтверждении данные будут исправлены в соответствии со значениями в каталоге.',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  title: Text('Значение нормы расхода (препаратов: $rateFixCount)'),
                  value: fixRate,
                  onChanged: (v) => setDialogState(() => fixRate = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
                CheckboxListTile(
                  title: Text('Единицы измерения нормы расхода (препаратов: $unitFixCount)'),
                  value: fixUnit,
                  onChanged: (v) => setDialogState(() => fixUnit = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ],
            ),
            actions: [
              ElevatedButton(
                onPressed: (fixRate || fixUnit)
                    ? () async {
                        Navigator.pop(ctx);
                        await _applyMassFix(fixRate: fixRate, fixUnit: fixUnit);
                      }
                    : null,
                child: const Text('Подтвердить'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _applyMassFix({required bool fixRate, required bool fixUnit}) async {
    const tol = 0.01;
    int fixedCount = 0;

    for (final item in _processedItems) {
      final p = item.matchedProduct;
      if (p == null) continue;
      bool changed = false;

      if (fixRate) {
        final range = _parseCatalogRateRange(p.consumptionRate);
        if (range != null) {
          final (minR, maxR) = range;
          if (item.rate == null) {
            item.rate = minR;
            changed = true;
          } else {
            final r = item.rate!;
            if (r < minR - tol) {
              item.rate = minR;
              changed = true;
            } else if (r > maxR + tol) {
              item.rate = maxR;
              changed = true;
            } else if (maxR == minR && (r - minR).abs() > tol) {
              item.rate = minR;
              changed = true;
            }
          }
        }
      }

      if (fixUnit) {
        if (p.rateUnit != null && p.rateUnit!.isNotEmpty) {
          if (item.rateUnit != p.rateUnit) {
            item.rateUnit = p.rateUnit;
            changed = true;
          }
        }
      }

      if (changed) fixedCount++;
    }

    if (fixedCount > 0) {
      await _processItems();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Исправлено препаратов: $fixedCount'), backgroundColor: Colors.green),
        );
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Нечего исправлять')),
      );
    }
  }

  Future<void> _submitAction() async {
    if (widget.mode != MassInputMode.catalogAdd && widget.mode != MassInputMode.relink) {
      return;
    }

    final toProcess = _processedItems.where((i) => i.error == null).toList();
    final skipped = _processedItems.where((i) => i.error != null).toList();

    if (toProcess.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Все позиции содержат ошибки. Нечего сохранять.'), backgroundColor: Colors.red),
      );
      return;
    }

    // Списки для отчёта
    final List<String> createdNames = [];
    final List<String> linkedNames = [];
    final List<String> skippedNames = skipped.map((i) => i.rawName).toList();
    final Set<String> affectedOrderClients = {};

    try {
      if (widget.mode == MassInputMode.catalogAdd) {
        // === СОЗДАНИЕ В КАТАЛОГЕ ===
        final newProducts = <Product>[];
        for (var item in toProcess) {
          newProducts.add(Product(
            name: DataNormalizer.normalizeProductNameDisplay(item.rawName),
            category: item.type ?? 'Другое',
            price: item.price,
            // formulationType не передаём: inferFormulationOrState в _insertSingleProduct
             // выведет ПФ из названия, если она там есть.
          ));
          createdNames.add(item.rawName.trim());
        }
        await DatabaseHelper.instance.insertProductsBatch(newProducts);
      } else {
        // === ПРИВЯЗКА ===
        // Загружаем ВСЕ связи одним запросом
        final allUnlinkedOrders = await DatabaseHelper.instance.getAllUnlinkedOrdersByProduct();

        for (var item in toProcess) {
          if (item.matchedProduct != null) {
            // Уже в каталоге — только привязываем
            final affected = allUnlinkedOrders[item.oldRawName] ?? [];
            affectedOrderClients.addAll(affected);

            final mp = item.matchedProduct!;
            await DatabaseHelper.instance.relinkOrderItems(
              item.oldRawName,
              mp.id!,
              newName: DataNormalizer.normalizeProductNameDisplay(item.rawName),
              newRateUnit: mp.rateUnit,
              newPackageUnit: mp.derivePackageUnit(),
            );
            linkedNames.add('${item.oldRawName} → ${item.matchedProduct!.name}');
          } else {
            // Новый препарат — создаём и привязываем
            final product = Product(
              name: DataNormalizer.normalizeProductNameDisplay(item.rawName),
              category: item.type ?? 'Другое',
              price: item.price,
              // formulationType не передаём: _insertSingleProduct выведет ПФ из названия
            );
            final newId = await DatabaseHelper.instance.insertProduct(product);

            final affected = allUnlinkedOrders[item.oldRawName] ?? [];
            affectedOrderClients.addAll(affected);

            await DatabaseHelper.instance.relinkOrderItems(
              item.oldRawName,
              newId,
              newName: DataNormalizer.normalizeProductNameDisplay(item.rawName),
            );
            createdNames.add(item.rawName.trim());
          }
        }
        
      }
      // ОПОВЕЩАЕМ ВСЕ ЭКРАНЫ ОБ ИЗМЕНЕНИЯХ В БД
      DatabaseHelper.dbUpdateTrigger.value++;
      
      // Если у нас есть активный заказ в памяти, его тоже нужно обновить
      final currentActive = OrderManager.instance.activeOrder.value;
      if (currentActive != null && currentActive.id != null) {
        final freshOrders = await DatabaseHelper.instance.getAllOrders();
        final fresh = freshOrders.where((o) => o.id == currentActive.id).firstOrNull;
        if (fresh != null) {
          OrderManager.instance.setActiveOrder(fresh); // Обновляем данные в памяти
        }
      }

      if (OrderManager.instance.isSyncedWithCalculator.value && currentActive != null) {
        final updatedItems = OrderManager.instance.activeOrder.value?.items ?? [];
        CalculatorManager.instance.syncWithOrderItems(updatedItems);
      }

      // === ОТЧЁТ ПОСЛЕ СОХРАНЕНИЯ ===
      if (!mounted) return;

      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Отчёт о сохранении'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (createdNames.isNotEmpty) ...[
                    Text(
                      '✓ Создано новых (${createdNames.length}):',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green, fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    ...createdNames.take(15).map((n) => Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 2),
                          child: Text('• $n', style: const TextStyle(fontSize: 13)),
                        )),
                    if (createdNames.length > 15)
                      Text('... и ещё ${createdNames.length - 15}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 12),
                  ],

                  if (linkedNames.isNotEmpty) ...[
                    Text(
                      '↔ Привязано к существующим (${linkedNames.length}):',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blue, fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    ...linkedNames.take(15).map((n) => Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 2),
                          child: Text('• $n', style: const TextStyle(fontSize: 13)),
                        )),
                    if (linkedNames.length > 15)
                      Text('... и ещё ${linkedNames.length - 15}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 12),
                  ],

                  if (skippedNames.isNotEmpty) ...[
                    Text(
                      '⚠ Пропущено (${skippedNames.length}):',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.orange, fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    ...skippedNames.take(15).map((n) => Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 2),
                          child: Text('• $n', style: const TextStyle(fontSize: 13)),
                        )),
                    if (skippedNames.length > 15)
                      Text('... и ещё ${skippedNames.length - 15}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 12),
                  ],

                  if (affectedOrderClients.isNotEmpty) ...[
                    Text(
                      '📦 Затронуто заказов: ${affectedOrderClients.length}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    ...affectedOrderClients.take(10).map((n) => Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 2),
                          child: Text('• $n', style: const TextStyle(fontSize: 13)),
                        )),
                    if (affectedOrderClients.length > 10)
                      Text('... и ещё ${affectedOrderClients.length - 10}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],

                  if (createdNames.isEmpty && linkedNames.isEmpty && skippedNames.isEmpty)
                    const Text('Нет изменений.', style: TextStyle(color: Colors.grey)),
                ],
              ),
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.popUntil(context, (route) => route.isFirst);
              },
              child: const Text('Готово'),
            ),
          ],
        ),
      );
    } catch (e, st) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка сохранения: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Scaffold(body: Center(child: CircularProgressIndicator()));

    bool hasUnmatched = _processedItems.any((i) => !i.isMatched);
    bool hasErrors = _processedItems.any((i) => i.error != null);
    bool hasOrderBlock = _processedItems.any((i) => i.orderBlockReason != null);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Проверка данных'),
        actions: [
          if (widget.mode == MassInputMode.need)
            IconButton(
              icon: const Icon(Icons.auto_fix_high),
              tooltip: 'Массовые правки нормы',
              onPressed: _showMassFixDialog,
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: _processedItems.length,
              itemBuilder: (context, index) {
                final item = _processedItems[index];
                final hasError = item.error != null;
                final hasWarning = item.warning != null;
                
                Color? bgColor;
                Color iconColor;
                IconData iconData;

                if (hasError) {
                  bgColor = Colors.red.shade50;
                  iconColor = Colors.red;
                  iconData = Icons.error;
                } else if (hasWarning) {
                  if (widget.mode == MassInputMode.relink) {
                    bgColor = null; // Обычный фон
                    iconColor = Colors.green;
                    iconData = Icons.inventory_2; // Иконка каталога
                  } else {
                    bgColor = Colors.orange.shade50;
                    iconColor = Colors.orange;
                    iconData = Icons.warning_amber_rounded;
                  }
                } else {
                  bgColor = null;
                  iconColor = Colors.green;
                  iconData = Icons.check_circle;
                }

                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  color: bgColor,
                  child: ListTile(
                    leading: Icon(iconData, color: iconColor),
                    title: Text(item.matchedProduct?.name ?? item.rawName, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.type != null) Text('Тип: ${item.type}', style: const TextStyle(fontSize: 12)),
                        if (item.rate != null) 
                          Row(
                            children: [
                              Text('Норма: ${item.rate}${item.matchedProduct?.rateUnit != null ? ' ${item.matchedProduct!.rateUnit}' : ''}'),
                              if (item.rateFromDb)
                                const Text(' (из БД)', style: TextStyle(fontStyle: FontStyle.italic, color: Colors.blue, fontSize: 12)),
                            ],
                          ),
                        if (item.price != null)
                          Row(
                            children: [
                              Text('Цена: ${item.price!.toStringAsFixed(2)} ₽'),
                              // Если цена отличается от каталожной — показываем её
                              if (item.matchedProduct?.price != null &&
                                  (item.matchedProduct!.price! - item.price!).abs() > 0.01)
                                Text(
                                  ' (каталог: ${item.matchedProduct!.price!.toStringAsFixed(2)} ₽)',
                                  style: const TextStyle(
                                    fontStyle: FontStyle.italic,
                                    color: Colors.blue,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        if (item.area != null) Text('${item.areaLabel}: ${item.area}'),
                        if (item.quantity != null) Text('${item.quantityLabel}: ${item.quantity}'),
                        
                        if (item.error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(item.error!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                          ),
                        if (item.warning != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              item.warning!, 
                              style: TextStyle(
                                color: (widget.mode == MassInputMode.relink) ? Colors.green : Colors.orange, 
                                fontWeight: FontWeight.bold
                              )
                            ),
                          ),
                        if (item.orderBlockReason != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              item.orderBlockReason!,
                              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                            ),
                          ),


                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          
        // Нижняя панель
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: Colors.grey.shade300))),
            child: Column(
              children: [
                // Предупреждение для режима "Потребность"
                if (widget.mode == MassInputMode.need && hasUnmatched)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8.0),
                    child: Text(
                      'Ненайденные препараты не попадут в калькулятор',
                      style: TextStyle(color: Colors.red, fontSize: 12),
                    ),
                  ),
                if (widget.mode == MassInputMode.need && hasOrderBlock)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8.0),
                    child: Text(
                      'Единицы нормы не совпадают с каталогом. Кнопка «В калькулятор» недоступна — используйте «В заказ» (с автоматической синхронизацией).',
                      style: TextStyle(color: Colors.red, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                // УНИВЕРСАЛЬНЫЙ РЯД КНОПОК
                Row(
                  children: [
                    // Кнопка "Назад/Отмена" (есть во всех режимах)
                    if (widget.mode != MassInputMode.need) ...[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.deepPurple,
                            side: const BorderSide(color: Colors.deepPurple),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: const Text('Назад'),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],

                    // КНОПКИ ДЛЯ РЕЖИМА "ПОТРЕБНОСТЬ"
                    if (widget.mode == MassInputMode.need) ...[
                      Expanded(
                        child: ElevatedButton(
                          onPressed: (hasErrors || hasOrderBlock) ? null : () {
                            if (hasUnmatched) {
                              showDialog(context: context, builder: (ctx) => AlertDialog(
                                title: const Text('Внимание'),
                                content: const Text('Не все препараты найдены в базе. Они не попадут в калькулятор. Продолжить?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
                                  ElevatedButton(onPressed: () { Navigator.pop(ctx); _transfer(includeOrder: false); }, child: const Text('Продолжить')),
                                ],
                              ));
                            } else {
                              _transfer(includeOrder: false);
                            }
                          },
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.orange, foregroundColor: Colors.white),
                          child: const Text('В калькулятор'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: hasErrors ? null : () => _transfer(includeOrder: true),
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                          child: const Text('В заказ'),
                        ),
                      ),
                    ],

                    // КНОПКА ДЛЯ РЕЖИМА "ДОБАВЛЕНИЕ В КАТАЛОГ"
                    if (widget.mode == MassInputMode.catalogAdd)
                      Expanded(
                        child: ElevatedButton(
                          // Не блокируем — ошибки показываются в отчёте, валидные позиции сохраняются
                          onPressed: _submitAction, 
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                          child: const Text('Сохранить в каталог'),
                        ),
                      ),

                    // КНОПКА ДЛЯ РЕЖИМА "ПРИВЯЗКА"
                    if (widget.mode == MassInputMode.relink)
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _submitAction, 
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green, 
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Подтвердить'),
                        ),
                      ),
                  ],
                )
              ],
            ),
          )
        ],
      ),
    );
  }
}