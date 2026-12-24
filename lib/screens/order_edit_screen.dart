// lib/screens/order_edit_screen.dart
import 'package:flutter/material.dart';
import '../database/database_helper.dart';
import '../models/order.dart';
import '../main.dart';
import 'order_manager.dart';
import 'calculator_manager.dart';
import 'sync_dialog.dart';
import 'catalog_screen.dart';
import '../models/product.dart';
import 'product_form_screen.dart';
import '../utils/app_logger.dart';
import '../utils/money.dart';

class OrderEditScreen extends StatefulWidget {
  final Order? order;

  const OrderEditScreen({super.key, this.order});

  @override
  State<OrderEditScreen> createState() => _OrderEditScreenState();
}

class _OrderEditScreenState extends State<OrderEditScreen> {
  final _clientCtrl = TextEditingController();
  final _shipmentCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  bool _isReorderMode = false;
  
  DateTime _orderDate = DateTime.now();
  String _status = 'Новый';

  List<OrderItem> get currentItems => OrderManager.instance.activeOrder.value?.items ?? [];

   // Карта актуальных данных из каталога (ID -> значение)
  Map<int, int> _catalogPriceCents = {};
  Map<int, double> _catalogRateMins = {};
  Map<int, double> _catalogRateMaxs = {};
  Map<int, String?> _catalogRateUnits = {};
  Map<int, String> _catalogRateDisplays = {};

  @override
  void initState() {
    super.initState();
    
    if (widget.order != null) {
      OrderManager.instance.setActiveOrder(widget.order!);
    } else {
      final current = OrderManager.instance.activeOrder.value;
      if (current == null) {
        OrderManager.instance.startNewOrder();
      }
    }

    final order = OrderManager.instance.activeOrder.value;
    if (order != null) {
      _clientCtrl.text = order.clientName;
      _orderDate = order.orderDate;
      _status = order.status;
      _notesCtrl.text = order.notes ?? '';
      _shipmentCtrl.text = '${_orderDate.day}.${_orderDate.month}.${_orderDate.year}';
    }

    OrderManager.instance.activeOrder.addListener(_onOrderUpdated);
    _loadCatalogPrices();
  }

  (double?, double?) _parseCatalogRateRange(String? consumptionRate) {
    if (consumptionRate == null || consumptionRate.isEmpty) return (null, null);
    final match = RegExp(r'(\d+[.,]?\d*)(?:\s*[-–—]\s*(\d+[.,]?\d*))?').firstMatch(consumptionRate);
    if (match == null) return (null, null);
    final minRate = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    final maxStr = match.group(2);
    final maxRate = maxStr != null ? double.tryParse(maxStr.replaceAll(',', '.')) : minRate;
    return (minRate, maxRate);
  }

  String _buildRateDisplay(Product p) {
    final rate = p.consumptionRate ?? '';
    final unit = p.rateUnit;
    if (rate.isEmpty) return unit ?? '—';
    return unit != null ? '$rate $unit' : rate;
  }

  Future<void> _loadCatalogPrices() async {
    final products = await DatabaseHelper.instance.getAllProducts();
    if (mounted) {
      setState(() {
        _catalogPriceCents = {
          for (var p in products) if (p.id != null) p.id!: p.priceCents ?? 0
        };
        _catalogRateMins = {};
        _catalogRateMaxs = {};
        for (final p in products) {
          if (p.id == null) continue;
          final (minR, maxR) = _parseCatalogRateRange(p.consumptionRate);
          if (minR != null) _catalogRateMins[p.id!] = minR;
          if (maxR != null) _catalogRateMaxs[p.id!] = maxR;
        }
        _catalogRateUnits = {
          for (var p in products) if (p.id != null) p.id!: p.rateUnit
        };
        _catalogRateDisplays = {
          for (var p in products) if (p.id != null) p.id!: _buildRateDisplay(p)
        };
      });
    }
  }

  void _onOrderUpdated() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    OrderManager.instance.activeOrder.removeListener(_onOrderUpdated);
    _clientCtrl.dispose();
    _shipmentCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleAddToCatalog(OrderItem item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить в каталог?'),
        content: Text('Препарата "${item.productName}" нет в каталоге. Записать его в базу?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Да, добавить')),
        ],
      ),
    );

    if (!mounted || confirm != true) return;

    final oldName = item.productName;

    // Передаём в форму начальные данные из заказа: имя, цена, норма, единица
    final initialProduct = Product(
      name: oldName,
      category: 'Другое',
      priceCents: item.basePriceCents,
      consumptionRate: item.rate > 0 ? item.rate.toString() : null,
      rateUnit: item.rateUnit,
      description: 'Добавлено из заказа',
    );

    final newId = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (context) => ProductFormScreen(product: initialProduct),
      ),
    );

    if (!mounted || newId == null) return;

    try {
      // Получаем свежий Product из БД (пользователь мог изменить единицу в форме)
      final allProducts = await DatabaseHelper.instance.getAllProducts();
      final created = allProducts.where((p) => p.id == newId).firstOrNull;

      await DatabaseHelper.instance.relinkOrderItems(
        oldName,
        newId,
        newRateUnit: created?.rateUnit,
        newPackageUnit: created?.derivePackageUnit(),
      );

      // Обновляем карту каталога, чтобы умная карточка увидела новую цену
      await _loadCatalogPrices();

      final active = OrderManager.instance.activeOrder.value;
      if (active != null) {
        final updatedItems = active.items.map((it) {
          if (it.productId != null) return it;
          if (it.productName != oldName) return it;
          return it.copyWith(
            productId: newId,
            catalogPriceCents: created?.priceCents,
            rateUnit: it.rateUnit ?? created?.rateUnit,
            packageUnit: (it.packageUnit.isEmpty || it.packageUnit == 'ед.')
                ? (created?.derivePackageUnit() ?? it.packageUnit)
                : it.packageUnit,
          );
        }).toList();

        OrderManager.instance.updateItems(updatedItems);

        if (OrderManager.instance.isSyncedWithCalculator.value) {
          CalculatorManager.instance.syncWithOrderItems(updatedItems);
        }
      }

      setState(() {});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Препарат добавлен в каталог и привязан')),
        );
      }
    } catch (e, st) {
      AppLogger().e('Ошибка привязки препарата к каталогу', error: e, stackTrace: st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка: $e')),
        );
      }
    }
  }

  Future<void> _save() async {
    if (_clientCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Укажите имя или компанию')));
      return;
    }

    final active = OrderManager.instance.activeOrder.value;
    if (active == null) return;

    final newOrder = active.copyWith(
      clientName: _clientCtrl.text.trim(),
      orderDate: _orderDate,
      status: _status,
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      items: currentItems,
    );

    try {
      if (newOrder.id == null) {
        await DatabaseHelper.instance.insertOrder(newOrder);
      } else {
        await DatabaseHelper.instance.updateOrder(newOrder);
      }

      DatabaseHelper.dbUpdateTrigger.value++;

      OrderManager.instance.clearActiveOrder();
      if (OrderManager.instance.isSyncedWithCalculator.value) {
        CalculatorManager.instance.clearAll();
      }

      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Ошибка сохранения: $e')));
      }
    }
  }

  final List<String> _statuses = ['Новый', 'В работе', 'Выполнен', 'Отменен'];

  void _toggleStatus() {
    setState(() {
      int currentIndex = _statuses.indexOf(_status);
      if (currentIndex == -1) currentIndex = 0;
      _status = _statuses[(currentIndex + 1) % _statuses.length];
    });
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Новый': return Colors.blue.shade700;
      case 'В работе': return Colors.orange.shade800;
      case 'Выполнен': return Colors.green.shade700;
      case 'Отменен': return Colors.red.shade700;
      default: return Colors.grey;
    }
  }

  Future<void> _addFromCatalog() async {
    final List<Product>? selectedProducts = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const CatalogScreen(isOrderSelectionMode: true),
      ),
    );

    if (selectedProducts == null || selectedProducts.isEmpty) return;

    final currentList = currentItems;
    final List<OrderItem> newList = List.from(currentList);
    final List<String> skippedNames = [];

    for (var p in selectedProducts) {
      final exists = currentList.any((item) => item.productId == p.id);
      
      if (exists) {
        skippedNames.add(p.name);
      } else {
        double rate = 1.0;
        if (p.consumptionRate != null && p.consumptionRate!.isNotEmpty) {
          final match = RegExp(r'(\d+[.,]?\d*)').firstMatch(p.consumptionRate!);
          if (match != null) {
            rate = double.tryParse(match.group(1)!.replaceAll(',', '.')) ?? 1.0;
          }
        }

        newList.add(OrderItem(
          productId: p.id,
          productName: p.name,
          basePriceCents: p.priceCents ?? 0,
          catalogPriceCents: p.priceCents, 
          discountBp: 0,
          rate: rate,
          rateUnit: p.rateUnit,
          area: 1.0,
          packageUnit: p.derivePackageUnit(),
        ));
      }
    }

    if (newList.length > currentList.length) {
      OrderManager.instance.updateItems(newList);
      if (OrderManager.instance.isSyncedWithCalculator.value) {
        CalculatorManager.instance.syncWithOrderItems(newList);
      }
      setState(() {});
    }

    if (skippedNames.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Уже есть в заказе: ${skippedNames.join(", ")}'), backgroundColor: Colors.orange),
      );
    }
  }

  Future<void> _addFromCalculator() async {
    final calcItems = CalculatorManager.instance.items.value;
    if (calcItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('В калькуляторе нет препаратов')));
      return;
    }

    final order = OrderManager.instance.activeOrder.value;
    if (order == null) return;
    // Подтягиваем catalogPriceCents для позиций заказа (на случай загрузки из БД)
    final orderItemsWithCatalog = order.items.map((item) {
      if (item.catalogPriceCents != null || item.productId == null) return item;
      return item.copyWith(catalogPriceCents: _catalogPriceCents[item.productId]);
    }).toList();

    final mergedItems = await showDialog<List<OrderItem>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SyncDialog(calcItems: calcItems, orderItems: orderItemsWithCatalog),
    );

    if (mergedItems != null) {
      OrderManager.instance.updateItems(mergedItems);
      CalculatorManager.instance.syncWithOrderItems(mergedItems);
      OrderManager.instance.isSyncedWithCalculator.value = true;
      setState(() {});
    }
  }

  Future<void> _loadToCalculator() async {
    if (currentItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Список препаратов заказа пуст')));
      return;
    }
    // Подтягиваем catalogPriceCents из актуального каталога для позиций, где его нет
    final promotedItems = currentItems.map((item) {
      if (item.catalogPriceCents != null || item.productId == null) return item;
      final catPrice = _catalogPriceCents[item.productId];
      return item.copyWith(catalogPriceCents: catPrice);
    }).toList();
    
    OrderManager.instance.updateItems(promotedItems);
    CalculatorManager.instance.syncWithOrderItems(promotedItems);
    OrderManager.instance.isSyncedWithCalculator.value = true;
    
    if (mounted) {
      mainScreenTabNotifier.value = 1; 
      Navigator.popUntil(context, (route) => route.isFirst); 
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.order == null ? 'Новый заказ' : 'Редактирование'),
        actions: [
          if (currentItems.any((item) => item.productId == null))
            IconButton(
              icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
              tooltip: 'Есть препараты вне каталога',
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('В заказе есть препараты не из каталога. Нажмите на иконку рядом с названием, чтобы добавить их.'),
                    duration: Duration(seconds: 4),
                  ),
                );
              },
            ),
          if (_isReorderMode)
            TextButton(
              onPressed: () => setState(() => _isReorderMode = false),
              child: const Text('Готово', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
            ),
          if (widget.order != null || OrderManager.instance.activeOrder.value?.id != null)
            IconButton(
              icon: const Icon(Icons.delete, color: Colors.red),
              onPressed: () {
                showDialog(context: context, builder: (ctx) => AlertDialog(
                  title: const Text('Удалить заказ?'),
                  content: const Text('Все позиции этого заказа также будут удалены.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
                    TextButton(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        final orderId = widget.order?.id ?? OrderManager.instance.activeOrder.value?.id;
                        if (orderId != null) {
                          await DatabaseHelper.instance.deleteOrder(orderId);
                        }
                        OrderManager.instance.clearActiveOrder();
                        if (mounted) Navigator.pop(context, true);
                      },
                      child: const Text('Удалить', style: TextStyle(color: Colors.red)),
                    ),
                  ],
                ));
              },
            ),
          IconButton(icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8.0),
                child: Text('Информация о клиенте', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.green)),
              ),
              ActionChip(
                label: Text(_status, style: TextStyle(color: _getStatusColor(_status), fontWeight: FontWeight.bold, fontSize: 13)),
                backgroundColor: _getStatusColor(_status).withValues(alpha: 0.1),
                side: BorderSide(color: _getStatusColor(_status)),
                onPressed: _toggleStatus,
              ),
            ],
          ),
          TextFormField(
            controller: _clientCtrl,
            decoration: const InputDecoration(labelText: 'Имя или Название компании *', border: OutlineInputBorder(), prefixIcon: Icon(Icons.person)),
            onChanged: (val) {
              final active = OrderManager.instance.activeOrder.value;
              if (active != null) {
                OrderManager.instance.activeOrder.value = active.copyWith(clientName: val);
              }
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _shipmentCtrl,
            readOnly: true,
            decoration: InputDecoration(
              labelText: 'Дата заказа',
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.calendar_today),
              hintText: '${_orderDate.day}.${_orderDate.month}.${_orderDate.year}',
            ),
            onTap: () async {
              final date = await showDatePicker(context: context, initialDate: _orderDate, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 365)));
              if (date != null) {
                setState(() {
                  _orderDate = date;
                  _shipmentCtrl.text = '${date.day}.${date.month}.${date.year}';
                  final active = OrderManager.instance.activeOrder.value;
                  if (active != null) {
                    OrderManager.instance.activeOrder.value = active.copyWith(orderDate: date);
                  }
                });
              }
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _notesCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Примечание', border: OutlineInputBorder(), alignLabelWithHint: true),
            onChanged: (val) {
              final active = OrderManager.instance.activeOrder.value;
              if (active != null) {
                OrderManager.instance.activeOrder.value = active.copyWith(notes: val.isEmpty ? null : val);
              }
            },
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildSectionTitle('Препараты (${currentItems.length})'),
              ValueListenableBuilder<bool>(
                valueListenable: OrderManager.instance.isSyncedWithCalculator,
                builder: (context, isSynced, child) {
                  if (!isSynced) return const SizedBox.shrink();
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.blue.shade200)
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.link, size: 14, color: Colors.blue.shade700),
                        const SizedBox(width: 4),
                        Text('Синхр. с калькулятором', style: TextStyle(fontSize: 12, color: Colors.blue.shade700)),
                      ],
                    ),
                  );
                }
              ),
            ],
          ),
          const SizedBox(height: 8),
          
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: _addFromCatalog,
                icon: const Icon(Icons.list_alt),
                label: const Text('Из каталога'),
              ),
              ElevatedButton.icon(
                onPressed: _addFromCalculator,
                icon: const Icon(Icons.calculate),
                label: const Text('Из калькулятора'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.orange, foregroundColor: Colors.white),
              ),
              ElevatedButton.icon(
                onPressed: _loadToCalculator,
                icon: const Icon(Icons.calculate_outlined),
                label: const Text('Рассчитать'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade700, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 12),
          
                    if (currentItems.isEmpty)
            const Center(child: Text('Список препаратов пуст', style: TextStyle(color: Colors.grey)))
          else
            ValueListenableBuilder<bool>(
              valueListenable: OrderManager.instance.isSyncedWithCalculator,
              builder: (context, isSynced, _) {
                return ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: currentItems.length,
                  onReorder: (oldIndex, newIndex) {
                    OrderManager.instance.reorderItems(oldIndex, newIndex);
                    if (OrderManager.instance.isSyncedWithCalculator.value) {
                      CalculatorManager.instance.syncWithOrderItems(OrderManager.instance.activeOrder.value!.items);
                    }
                  },
                  itemBuilder: (context, idx) {
                    var orderItem = currentItems[idx];
                    return _OrderItemCard(
                      key: ValueKey('${orderItem.productId ?? "unlinked"}_$idx'),
                      item: orderItem,
                      isSynced: isSynced,
                      catalogPriceCents: orderItem.productId != null ? _catalogPriceCents[orderItem.productId] : null,
                      catalogRateMin: orderItem.productId != null ? _catalogRateMins[orderItem.productId] : null,
                      catalogRateMax: orderItem.productId != null ? _catalogRateMaxs[orderItem.productId] : null,
                      catalogRateUnit: orderItem.productId != null ? _catalogRateUnits[orderItem.productId] : null,
                      catalogRateDisplay: orderItem.productId != null ? _catalogRateDisplays[orderItem.productId] : null,
                      index: idx,
                      isReorderMode: _isReorderMode,
                      onLongPress: () => setState(() => _isReorderMode = true),
                      onAddToCatalog: () => _handleAddToCatalog(orderItem),
                      onChanged: (updatedItem) {
                        var newList = List<OrderItem>.from(currentItems);
                        newList[idx] = updatedItem;
                        OrderManager.instance.updateItems(newList);
                        if (OrderManager.instance.isSyncedWithCalculator.value) {
                          CalculatorManager.instance.syncWithOrderItems(newList);
                        }
                      },
                      onDelete: () {
                        var newList = List<OrderItem>.from(currentItems);
                        newList.removeAt(idx);
                        OrderManager.instance.updateItems(newList);
                        if (OrderManager.instance.isSyncedWithCalculator.value) {
                          CalculatorManager.instance.syncWithOrderItems(newList);
                        }
                      },
                    );
                  },
                );
              },
            ),
        ]
      ),
      bottomNavigationBar: _buildBottomPanel(),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.green)),
    );
  }

  Widget _buildBottomPanel() {
    int totalCents = 0;
    for (var item in currentItems) {
      totalCents += item.totalPriceCents;
    }
    
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.grey.shade100, border: const Border(top: BorderSide(color: Colors.grey, width: 1))),
      child: SafeArea(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Итого к оплате:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text('${Money.formatCentsWithSeparators(totalCents)} ₽', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.green.shade700)),
          ],
        ),
      ),
    );
  }
}

// --- КАРТОЧКА ПРЕПАРАТА ---
class _OrderItemCard extends StatefulWidget {
  final OrderItem item;
  final Function(OrderItem) onChanged;
  final VoidCallback onDelete;
  final int index;
  final bool isReorderMode;
  final bool isSynced;
  final VoidCallback onLongPress;
  final VoidCallback? onAddToCatalog;
  final int? catalogPriceCents;
  final double? catalogRateMin;
  final double? catalogRateMax;
  final String? catalogRateUnit;
  final String? catalogRateDisplay;

  const _OrderItemCard({
    super.key,
    required this.item,
    required this.onChanged,
    required this.onDelete,
    required this.index,
    required this.isReorderMode,
    required this.isSynced,
    required this.onLongPress,
    this.onAddToCatalog,
    required this.catalogPriceCents,
    required this.catalogRateMin,
    required this.catalogRateMax,
    required this.catalogRateUnit,
    required this.catalogRateDisplay,
  });

  @override
  State<_OrderItemCard> createState() => _OrderItemCardState();
}

class _OrderItemCardState extends State<_OrderItemCard> {
  late TextEditingController _areaCtrl;
  late TextEditingController _rateCtrl;
  late TextEditingController _volumeCtrl;
  late TextEditingController _discountCtrl;
  late TextEditingController _nameCtrl; 
  late TextEditingController _priceCtrl; 

  final FocusNode _volumeFocus = FocusNode();
  final FocusNode _areaFocus = FocusNode();
  final FocusNode _rateFocus = FocusNode();
  final FocusNode _discountFocus = FocusNode();
  final FocusNode _priceFocus = FocusNode();
  final FocusNode _nameFocus = FocusNode();

  // Флаг для переключателя цены
  bool _useCatalogData = false;

  int? _originalPriceCents;
  double? _originalRate;
  int? _originalDiscountBp;
  String? _originalRateUnit;

  @override
  void initState() {
    super.initState();
    _areaCtrl = TextEditingController(text: widget.item.area.toString().replaceAll('.', ','));
    _rateCtrl = TextEditingController(text: widget.item.rate.toString().replaceAll('.', ','));
    _volumeCtrl = TextEditingController(text: widget.item.requiredVolume.toStringAsFixed(2).replaceAll('.', ','));
    _discountCtrl = TextEditingController(text: Money.formatBp(widget.item.discountBp));
    _nameCtrl = TextEditingController(text: widget.item.productName);
    _priceCtrl = TextEditingController(
      text: widget.item.basePriceCents == 0 ? '' : Money.formatCents(widget.item.basePriceCents),
    );

    _originalPriceCents = widget.item.basePriceCents;
    _originalRate = widget.item.rate;
  }
  
  @override
  void didUpdateWidget(covariant _OrderItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!_nameFocus.hasFocus && oldWidget.item.productName != widget.item.productName) {
      final newText = widget.item.productName;
      if (_nameCtrl.text != newText) _nameCtrl.text = newText;
    }
    if (!_priceFocus.hasFocus && oldWidget.item.basePriceCents != widget.item.basePriceCents) {
      final newText = widget.item.basePriceCents == 0 ? '' : Money.formatCents(widget.item.basePriceCents);
      if (_priceCtrl.text != newText) _priceCtrl.text = newText;
    }
    if (!_rateFocus.hasFocus && oldWidget.item.rate != widget.item.rate) {
      final newText = widget.item.rate.toString().replaceAll('.', ',');
      if (_rateCtrl.text != newText) _rateCtrl.text = newText;
    }
    if (!_discountFocus.hasFocus && oldWidget.item.discountBp != widget.item.discountBp) {
      final newText = Money.formatBp(widget.item.discountBp);
      if (_discountCtrl.text != newText) _discountCtrl.text = newText;
    }
    if (!_areaFocus.hasFocus && oldWidget.item.area != widget.item.area) {
      final newText = widget.item.area.toString().replaceAll('.', ',');
      if (_areaCtrl.text != newText) _areaCtrl.text = newText;
    }
    if (!_volumeFocus.hasFocus && oldWidget.item.requiredVolume != widget.item.requiredVolume) {
      final newText = widget.item.requiredVolume.toStringAsFixed(2).replaceAll('.', ',');
      if (_volumeCtrl.text != newText) _volumeCtrl.text = newText;
    }
  }

  @override
  void dispose() {
    _areaCtrl.dispose(); _rateCtrl.dispose(); _volumeCtrl.dispose(); _discountCtrl.dispose();
    _priceFocus.dispose();
    _nameFocus.dispose();
    _nameCtrl.dispose(); _priceCtrl.dispose();
    _areaFocus.dispose(); _rateFocus.dispose(); _discountFocus.dispose(); _volumeFocus.dispose();
    super.dispose();
  }

  void _toggleCatalogData() {
    // Блокируем, только если в каталоге единица точно известна и отличается.
    // Если catalogRateUnit == null (не загружено / в каталоге нет) — не блокируем.
    if (!_useCatalogData &&
        widget.catalogRateUnit != null &&
        widget.catalogRateUnit != widget.item.rateUnit) {
      _showUnitMismatchBlockDialog();
      return;
    }
    setState(() {
      if (_useCatalogData) {
        widget.onChanged(widget.item.copyWith(
          basePriceCents: _originalPriceCents ?? widget.item.basePriceCents,
          rate: _originalRate ?? widget.item.rate,
          rateUnit: _originalRateUnit ?? widget.item.rateUnit,
          discountBp: _originalDiscountBp ?? widget.item.discountBp,
        ));
        _useCatalogData = false;
        _originalPriceCents = null;
        _originalRate = null;
        _originalRateUnit = null;
        _originalDiscountBp = null;
      } else {
        _originalPriceCents = widget.item.basePriceCents;
        _originalRate = widget.item.rate;
        _originalRateUnit = widget.item.rateUnit;
        _originalDiscountBp = widget.item.discountBp;

        widget.onChanged(widget.item.copyWith(
          basePriceCents: widget.catalogPriceCents ?? widget.item.basePriceCents,
          rate: widget.catalogRateMin ?? widget.item.rate,
          rateUnit: widget.catalogRateUnit ?? widget.item.rateUnit,
          discountBp: 0,
        ));
        _useCatalogData = true;
      }
    });
  }

  Widget _buildSourceChip() {
    final isCatalog = _useCatalogData;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isCatalog ? Colors.green.shade50 : Colors.blue.shade50,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: isCatalog ? Colors.green.shade300 : Colors.blue.shade300,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isCatalog ? Icons.storefront : Icons.receipt_long,
            size: 12,
            color: isCatalog ? Colors.green.shade800 : Colors.blue.shade800,
          ),
          const SizedBox(width: 3),
          Text(
            isCatalog ? 'Каталог' : 'Заказ',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: isCatalog ? Colors.green.shade800 : Colors.blue.shade800,
            ),
          ),
        ],
      ),
    );
  }

    @override
  Widget build(BuildContext context) {
    final bool isUnlinked = widget.item.productId == null;
    final bool isLinked = widget.item.productId != null;
    final bool priceEditable = isUnlinked ||
        widget.catalogPriceCents == null ||
        widget.catalogPriceCents == 0;

    // Несовпадения с каталогом
    final bool priceMismatch = isLinked && widget.catalogPriceCents != null &&
        widget.catalogPriceCents != widget.item.basePriceCents;
    final bool rateUnitMismatch = isLinked && widget.catalogRateUnit != widget.item.rateUnit;

    bool rateMismatch = false;
    if (isLinked && !rateUnitMismatch) {
      final userRate = widget.item.rate;
      if (widget.catalogRateMin != null) {
        // В каталоге норма есть
        if (userRate <= 0) {
          rateMismatch = true; // пользователь стёр
        } else {
          const tol = 0.01;
          final minR = widget.catalogRateMin!;
          final maxR = widget.catalogRateMax ?? minR;
          if (userRate < minR - tol || userRate > maxR + tol) rateMismatch = true;
        }
      } else {
        // В каталоге нормы нет, а в заказе есть — расхождение
        if (userRate > 0) rateMismatch = true;
      }
    }

    final bool blocked = isLinked && rateUnitMismatch && !widget.isSynced;
    final bool showToggle = isLinked && (priceMismatch || rateMismatch || rateUnitMismatch || _useCatalogData);

    // Части единицы нормы для подписей
    final String? rateUnit = widget.item.rateUnit;
    final String rateNum = rateUnit?.split('/').first ?? widget.item.packageUnit;
    final String rateDen = rateUnit?.split('/').last ?? 'га';

    return GestureDetector(
      onLongPress: widget.onLongPress,
      child: Card(
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 2,
        color: isUnlinked ? Colors.orange.shade50 : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: isUnlinked ? BorderSide(color: Colors.orange.shade400, width: 1) : BorderSide.none,
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // === СТРОКА С НАЗВАНИЕМ ===
              Row(
                children: [
                  if (widget.isReorderMode) ...[
                    ReorderableDragStartListener(
                      index: widget.index,
                      child: const Padding(
                        padding: EdgeInsets.only(right: 8.0),
                        child: Icon(Icons.drag_handle, color: Colors.grey),
                      ),
                    ),
                  ],
                  
                  if (isUnlinked && widget.onAddToCatalog != null)
                    IconButton(
                      icon: const Icon(Icons.add_alert, color: Colors.orange, size: 22),
                      tooltip: 'Добавить в каталог',
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onAddToCatalog,
                    ),

                  Expanded(
                    child: isUnlinked 
                      ? TextFormField(
                          controller: _nameCtrl,
                          focusNode: _nameFocus,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.green),
                          decoration: const InputDecoration(isDense: true, hintText: 'Название препарата'),
                          onChanged: (v) => widget.onChanged(widget.item.copyWith(productName: v)),
                        )
                      : Text(
                          widget.item.productName, 
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.green)
                        ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.red), 
                    onPressed: widget.onDelete, 
                    visualDensity: VisualDensity.compact
                  ),
                ],
              ),
              const Divider(),
              
              // === СТРОКА ЦЕНЫ / СКИДКИ ===
              if (priceEditable) ...[
                Row(
                  children: [
                    if (showToggle) ...[
                      _buildSourceChip(),
                      const SizedBox(width: 6),
                    ],
                    SizedBox(
                      width: 120,
                      child: TextFormField(
                        controller: _priceCtrl,
                        focusNode: _priceFocus,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        decoration: const InputDecoration(labelText: 'Цена, ₽', isDense: true),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (v) {
                          final cents = Money.parseCents(v) ?? 0;
                          if (_useCatalogData) _resetCatalogFlag();
                          widget.onChanged(widget.item.copyWith(basePriceCents: cents));
                        },
                      ),
                    ),
                    if (showToggle)
                      IconButton(
                        icon: Icon(
                          _useCatalogData ? Icons.undo : Icons.sync, 
                          color: Colors.orange, 
                          size: 20,
                        ),
                        tooltip: _useCatalogData 
                            ? 'Вернуть цену и норму из заказа' 
                            : 'Взять цену и норму из каталога',
                        visualDensity: VisualDensity.compact,
                        onPressed: _toggleCatalogData,
                      ),
                    if (rateMismatch || rateUnitMismatch)
                      IconButton(
                        icon: const Icon(Icons.help_outline, color: Colors.orange, size: 18),
                        tooltip: 'Пояснение по норме',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        onPressed: () {
                          if (rateUnitMismatch) {
                            _showUnitMismatchBlockDialog();
                          } else {
                            _showRateMismatchDialog();
                          }
                        },
                      ),
                  ],
                ),
              ] else ...[
                Row(
                  children: [
                    if (showToggle) ...[
                      _buildSourceChip(),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      '${Money.formatCents(widget.item.basePriceCents)} ₽',
                      style: TextStyle(
                        fontSize: 14, 
                        fontWeight: FontWeight.bold,
                        color: _useCatalogData ? Colors.green.shade800 : Colors.black,
                      ),
                    ),
                    if (widget.item.discountBp != 0)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          widget.item.discountBp > 0
                              ? '−${Money.formatBp(widget.item.discountBp)}%'
                              : '+${Money.formatBp(-widget.item.discountBp)}%',
                          style: TextStyle(
                            fontSize: 13, 
                            color: widget.item.discountBp > 0 ? Colors.red : Colors.orange.shade800,
                          ),
                        ),
                      ),
                    if (showToggle)
                      IconButton(
                        icon: Icon(
                          _useCatalogData ? Icons.undo : Icons.sync, 
                          color: Colors.orange, 
                          size: 20,
                        ),
                        tooltip: _useCatalogData 
                            ? 'Вернуть цену и норму из заказа' 
                            : 'Взять цену и норму из каталога',
                        visualDensity: VisualDensity.compact,
                        onPressed: _toggleCatalogData,
                      ),
                    if (rateMismatch || rateUnitMismatch)
                      IconButton(
                        icon: const Icon(Icons.help_outline, color: Colors.orange, size: 18),
                        tooltip: 'Пояснение по норме',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        onPressed: () {
                          if (rateUnitMismatch) {
                            _showUnitMismatchBlockDialog();
                          } else {
                            _showRateMismatchDialog();
                          }
                        },
                      ),
                  ],
                ),
              ],
              
              const SizedBox(height: 4),
              
              // === СТРОКА "ИТОГО" ===
              Text(
                'Итого: ${Money.formatCents(widget.item.discountedPriceCents)} ₽',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.blue),
              ),

              const SizedBox(height: 12),
              
              // === ПОЛЯ: ПЛОЩАДЬ, НОРМА, ТРЕБУЕТСЯ ===
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _areaCtrl,
                      focusNode: _areaFocus,
                      enabled: !blocked,
                      decoration: InputDecoration(labelText: 'Площадь, $rateDen', isDense: true, border: const OutlineInputBorder()),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (val) {
                        final newArea = double.tryParse(val.replaceAll(',', '.')) ?? 0.0;
                        if (_useCatalogData) _resetCatalogFlag();
                        widget.onChanged(widget.item.copyWith(area: newArea));
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _rateCtrl,
                      focusNode: _rateFocus,
                      enabled: !blocked,
                      decoration: InputDecoration(
                        labelText: 'Норма',
                        suffixText: rateUnit ?? '',
                        suffixStyle: const TextStyle(fontSize: 12, color: Colors.grey),
                        isDense: true,
                        border: const OutlineInputBorder(),
                        enabledBorder: (rateMismatch || rateUnitMismatch)
                            ? const OutlineInputBorder(
                                borderSide: BorderSide(color: Colors.orange, width: 2),
                              )
                            : null,
                        disabledBorder: (rateMismatch || rateUnitMismatch)
                            ? const OutlineInputBorder(
                                borderSide: BorderSide(color: Colors.orange, width: 2),
                              )
                            : null,
                        focusedBorder: (rateMismatch || rateUnitMismatch)
                            ? const OutlineInputBorder(
                                borderSide: BorderSide(color: Colors.orange, width: 2),
                              )
                            : null,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (val) {
                        final newRate = double.tryParse(val.replaceAll(',', '.')) ?? 0.0;
                        if (_useCatalogData) _resetCatalogFlag();
                        widget.onChanged(widget.item.copyWith(rate: newRate));
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _volumeCtrl,
                      focusNode: _volumeFocus,
                      enabled: !blocked,
                      decoration: InputDecoration(
                        labelText: 'Требуется',
                        suffixText: rateNum,
                        suffixStyle: const TextStyle(fontSize: 12, color: Colors.grey),
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (val) {
                        final newVolume = double.tryParse(val.replaceAll(',', '.')) ?? 0.0;
                        if (widget.item.rate > 0) {
                          final newArea = double.parse((newVolume / widget.item.rate).toStringAsFixed(3));
                          if (_useCatalogData) _resetCatalogFlag();
                          widget.onChanged(widget.item.copyWith(area: newArea));
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              
              // === СКИДКА И СУММА ===
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _discountCtrl,
                      focusNode: _discountFocus,
                      enabled: !blocked,
                      decoration: const InputDecoration(labelText: 'Скидка, %', isDense: true, border: OutlineInputBorder()),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (val) {
                        final bp = Money.parseBp(val) ?? 0;
                        if (_useCatalogData) _resetCatalogFlag();
                        widget.onChanged(widget.item.copyWith(discountBp: bp));
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                      decoration: BoxDecoration(
                        color: isUnlinked ? Colors.orange.shade100 : Colors.green.shade50,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: isUnlinked ? Colors.orange.shade300 : Colors.green.shade200),
                      ),
                      child: Center(
                        child: Text(
                          '${Money.formatCentsWithSeparators(widget.item.totalPriceCents)} ₽',
                          style: TextStyle(fontWeight: FontWeight.bold, color: isUnlinked ? Colors.orange.shade900 : Colors.green, fontSize: 16),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (blocked) ...[
                const SizedBox(height: 8),
                Row(
                  children: const [
                    Icon(Icons.info_outline, size: 14, color: Colors.orange),
                    SizedBox(width: 4),
                    Text('Используйте калькулятор.',
                        style: TextStyle(fontSize: 12, color: Colors.orange)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // Сброс флага при ручном редактировании
  void _resetCatalogFlag() {
    setState(() {
      _useCatalogData = false;
      _originalPriceCents = null;
      _originalRate = null;
      _originalRateUnit = null;
      _originalDiscountBp = null;
    });
  }

  void _showRateMismatchDialog() {
    final isLinked = widget.item.productId != null;
    final bool priceMismatch = isLinked && widget.catalogPriceCents != null &&
        widget.catalogPriceCents != widget.item.basePriceCents;
    final bool rateUnitMismatch = isLinked && widget.catalogRateUnit != widget.item.rateUnit;

    bool rateMismatch = false;
    if (isLinked && !rateUnitMismatch) {
      final userRate = widget.item.rate;
      if (widget.catalogRateMin != null) {
        if (userRate <= 0) {
          rateMismatch = true;
        } else {
          const tol = 0.01;
          final minR = widget.catalogRateMin!;
          final maxR = widget.catalogRateMax ?? minR;
          if (userRate < minR - tol || userRate > maxR + tol) rateMismatch = true;
        }
      } else {
        if (userRate > 0) rateMismatch = true;
      }
    }

    final itemRate = '${widget.item.rate} ${widget.item.rateUnit ?? ''}'.trim();
    final rows = <Widget>[];
    if (priceMismatch) {
      rows.add(Text('Цена (прайс): в каталоге ${Money.formatCents(widget.catalogPriceCents)} ₽, '
          'в заказе ${Money.formatCents(widget.item.basePriceCents)} ₽'));
      rows.add(const SizedBox(height: 4));
    }
    if (rateMismatch) {
      rows.add(Text('Норма: в каталоге ${widget.catalogRateDisplay ?? "—"}, в заказе $itemRate'));
      rows.add(const SizedBox(height: 4));
    }
    if (rateUnitMismatch) {
      rows.add(Text(
        'Единицы нормы: в каталоге ${widget.catalogRateUnit ?? "—"}, '
        'в заказе ${widget.item.rateUnit ?? "—"}',
      ));
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Несоответствия с каталогом', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ...rows,
            if (rateUnitMismatch) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Icon(Icons.help_outline, color: Colors.orange, size: 16),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Применить норму из каталога нельзя: единицы измерения различаются. '
                      'Используйте калькулятор для смены единиц — там работает пересчёт.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Закрыть')),
        ],
      ),
    );
  }

  void _showUnitMismatchBlockDialog() {
    final itemRate = '${widget.item.rate} ${widget.item.rateUnit ?? ''}'.trim();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Единицы нормы не совпадают', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('В каталоге: ${widget.catalogRateDisplay ?? "—"}'),
            const SizedBox(height: 4),
            Text('В заказе: $itemRate'),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Icon(Icons.help_outline, color: Colors.orange, size: 16),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Применить норму из каталога нельзя: единицы измерения различаются, '
                    'а площадь/объём в заказе нельзя корректно пересчитать автоматически. '
                    'Используйте калькулятор для смены единиц — там работает пересчёт.',
                    style: TextStyle(fontSize: 12, color: Colors.black87),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Понятно')),
        ],
      ),
    );
  }


}