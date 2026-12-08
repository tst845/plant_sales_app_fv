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

  // Карта актуальных цен из каталога (ID -> Цена)
  Map<int, double> _catalogPrices = {};
  Map<int, double> _catalogRates = {}; 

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

  Future<void> _loadCatalogPrices() async {
    final products = await DatabaseHelper.instance.getAllProducts();
    if (mounted) {
      setState(() {
        _catalogPrices = {
          for (var p in products) if (p.id != null) p.id!: p.price ?? 0.0
        };
        _catalogRates = { // <-- ДОБАВИТЬ
          for (var p in products) if (p.id != null) p.id!: double.tryParse(p.consumptionRate?.replaceAll(',', '.') ?? '1.0') ?? 1.0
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

    // ProductFormScreen возвращает bool (true), а не ID
    final newId = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (context) => ProductFormScreen(
          product: Product(
            name: oldName,
            category: 'Другое',
            price: item.basePrice,
            description: 'Добавлено из заказа',
          ),
        ),
      ),
    );

    if (!mounted || newId == null) return;

    try {
      // 1. Привязываем препарат ко всем заказам в БД по СТАРОМУ имени
      await DatabaseHelper.instance.relinkOrderItems(oldName, newId);

      // 2. Обновляем текущий заказ в памяти
      final orders = await DatabaseHelper.instance.getAllOrders();
      if (!mounted) return;
      
      final currentOrderId = OrderManager.instance.activeOrder.value?.id;
      if (currentOrderId != null) {
        final updatedOrder = orders.firstWhere((o) => o.id == currentOrderId);
        OrderManager.instance.setActiveOrder(updatedOrder);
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
        String packageUnit = 'ед.';

        // 1. Число из нормы
        if (p.consumptionRate != null && p.consumptionRate!.isNotEmpty) {
          final match = RegExp(r'(\d+[.,]?\d*)').firstMatch(p.consumptionRate!);
          if (match != null) {
            rate = double.tryParse(match.group(1)!.replaceAll(',', '.')) ?? 1.0;
          }

          // 2. Единица нормы — из consumptionRate
          final unitMatch = RegExp(
            r'(л/га|кг/га|г/га|мл/га|л/т|кг/т)',
            caseSensitive: false,
          ).firstMatch(p.consumptionRate!);
          if (unitMatch != null) {
            packageUnit = unitMatch.group(1)!.toLowerCase();
          }
        }

        // 3. Fallback: если единица не найдена — берём из фасовки
        if (packageUnit == 'ед.' && p.package != null && p.package!.isNotEmpty) {
          final lower = p.package!.toLowerCase();
          if (lower.contains('мл')) packageUnit = 'мл';
          else if (lower.contains('кг')) packageUnit = 'кг';
          else if (lower.contains('г')) packageUnit = 'г';
          else if (lower.contains('л')) packageUnit = 'л';
        }

        newList.add(OrderItem(
          productId: p.id,
          productName: p.name,
          basePrice: p.price ?? 0.0,
          discountPercent: 0.0,
          rate: rate,
          area: 1.0,
          packageUnit: packageUnit,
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

    final mergedItems = await showDialog<List<OrderItem>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SyncDialog(calcItems: calcItems, orderItems: order.items),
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

    CalculatorManager.instance.syncWithOrderItems(currentItems);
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
            ReorderableListView.builder(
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
                // ВАЖНО: Используем idx в ключе, чтобы избежать багов с фокусом при редактировании имени
                return _OrderItemCard(
                  key: ValueKey('${orderItem.productId ?? "unlinked"}_$idx'),
                  item: orderItem,
                  catalogPrice: orderItem.productId != null ? _catalogPrices[orderItem.productId] : null,
                  catalogRate: orderItem.productId != null ? _catalogRates[orderItem.productId] : null,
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
    double total = 0;
    for (var item in currentItems) {
      total += item.totalPrice;
    }
    
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.grey.shade100, border: const Border(top: BorderSide(color: Colors.grey, width: 1))),
      child: SafeArea(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Итого к оплате:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text('${total.toStringAsFixed(2)} ₽', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.green.shade700)),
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
  final VoidCallback onLongPress;
  final VoidCallback? onAddToCatalog;
  final double? catalogPrice; 
  final double? catalogRate; 

  const _OrderItemCard({
    super.key,
    required this.item,
    required this.onChanged,
    required this.onDelete,
    required this.index,
    required this.isReorderMode,
    required this.onLongPress,
    this.onAddToCatalog,
    required this.catalogPrice,
    required this.catalogRate,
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

  double? _originalPrice;
  double? _originalRate;
  double? _originalDiscount;

  @override
  void initState() {
    super.initState();
    _areaCtrl = TextEditingController(text: widget.item.area.toString().replaceAll('.', ','));
    _rateCtrl = TextEditingController(text: widget.item.rate.toString().replaceAll('.', ','));
    _volumeCtrl = TextEditingController(text: widget.item.requiredVolume.toStringAsFixed(2).replaceAll('.', ','));
    _discountCtrl = TextEditingController(text: widget.item.discountPercent.toString().replaceAll('.', ','));
    _nameCtrl = TextEditingController(text: widget.item.productName);
    _priceCtrl = TextEditingController(text: widget.item.basePrice.toStringAsFixed(2).replaceAll('.', ','));

    _originalPrice = widget.item.basePrice;
    _originalRate = widget.item.rate;
  }
  
  @override
  void didUpdateWidget(covariant _OrderItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!_nameFocus.hasFocus && oldWidget.item.productName != widget.item.productName) {
      final newText = widget.item.productName;
      if (_nameCtrl.text != newText) _nameCtrl.text = newText;
    }
    if (!_priceFocus.hasFocus && oldWidget.item.basePrice != widget.item.basePrice) {
      final newText = widget.item.basePrice.toStringAsFixed(2).replaceAll('.', ',');
      if (_priceCtrl.text != newText) _priceCtrl.text = newText;
    }
    if (!_rateFocus.hasFocus && oldWidget.item.rate != widget.item.rate) {
      final newText = widget.item.rate.toString().replaceAll('.', ',');
      if (_rateCtrl.text != newText) _rateCtrl.text = newText;
    }
    if (!_discountFocus.hasFocus && oldWidget.item.discountPercent != widget.item.discountPercent) {
      final newText = widget.item.discountPercent.toString().replaceAll('.', ',');
      if (_discountCtrl.text != newText) _discountCtrl.text = newText;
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
    setState(() {
      if (_useCatalogData) {
        // Возврат к данным заказа
        widget.onChanged(widget.item.copyWith(
          basePrice: _originalPrice ?? widget.item.basePrice,
          rate: _originalRate ?? widget.item.rate,
          discountPercent: _originalDiscount ?? widget.item.discountPercent,
        ));
        _useCatalogData = false;
        _originalPrice = null;
        _originalRate = null;
        _originalDiscount = null;
      } else {
        // Переключение на данные каталога
        _originalPrice = widget.item.basePrice;
        _originalRate = widget.item.rate;
        _originalDiscount = widget.item.discountPercent;
        
        widget.onChanged(widget.item.copyWith(
          basePrice: widget.catalogPrice ?? widget.item.basePrice,
          rate: widget.catalogRate ?? widget.item.rate,
          discountPercent: 0, // <-- СБРОС скидки при использовании каталога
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
    final double discountedPrice = widget.item.discountedPrice;
    final double totalCost = widget.item.totalPrice;
    final bool isLinked = widget.item.productId != null;
    
    // Несовпадения с каталогом
    final bool priceMismatch = isLinked && widget.catalogPrice != null &&
        (widget.catalogPrice! - widget.item.basePrice).abs() > 0.01;
    final bool rateMismatch = isLinked && widget.catalogRate != null &&
        (widget.catalogRate! - widget.item.rate).abs() > 0.01;

    // Кнопка переключателя нужна, если есть расхождение или уже переключено
    final bool showToggle = isLinked && (priceMismatch || rateMismatch || _useCatalogData);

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
              if (isUnlinked) ...[
                // Непривязанный — поле ввода цены
                SizedBox(
                  width: 120,
                  child: TextFormField(
                    controller: _priceCtrl,
                    focusNode: _priceFocus, 
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    decoration: const InputDecoration(labelText: 'Цена, ₽', isDense: true),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (v) {
                      final price = double.tryParse(v.replaceAll(',', '.')) ?? 0.0;
                      widget.onChanged(widget.item.copyWith(basePrice: price));
                    },
                  ),
                ),
              ] else ...[
                // Привязанный — цена + чип источника + переключатель
                Row(
                  children: [
                    if (showToggle) ...[
                      _buildSourceChip(),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      '${widget.item.basePrice.toStringAsFixed(2)} ₽',
                      style: TextStyle(
                        fontSize: 14, 
                        fontWeight: FontWeight.bold,
                        color: _useCatalogData ? Colors.green.shade800 : Colors.black,
                      ),
                    ),
                    if (widget.item.discountPercent.abs() > 0.01)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          widget.item.discountPercent > 0
                              ? '−${widget.item.discountPercent.toStringAsFixed(1)}%'
                              : '+${(-widget.item.discountPercent).toStringAsFixed(1)}%',
                          style: TextStyle(
                            fontSize: 13, 
                            color: widget.item.discountPercent > 0 ? Colors.red : Colors.orange.shade800,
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
                  ],
                ),
              ],
              
              const SizedBox(height: 4),
              
              // === СТРОКА "ИТОГО" ===
              Text(
                'Итого: ${discountedPrice.toStringAsFixed(2)} ₽',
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
                      decoration: const InputDecoration(labelText: 'Площадь, га', isDense: true, border: OutlineInputBorder()),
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
                      decoration: const InputDecoration(labelText: 'Норма, на га', isDense: true, border: OutlineInputBorder()),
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
                      decoration: InputDecoration(labelText: 'Требуется, ${widget.item.packageUnit}', isDense: true, border: const OutlineInputBorder()),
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
                      decoration: const InputDecoration(labelText: 'Скидка, %', isDense: true, border: OutlineInputBorder()),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (val) {
                        final newDiscount = double.tryParse(val.replaceAll(',', '.')) ?? 0.0;
                        if (_useCatalogData) _resetCatalogFlag();
                        widget.onChanged(widget.item.copyWith(discountPercent: newDiscount));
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
                          '${totalCost.toStringAsFixed(2)} ₽',
                          style: TextStyle(fontWeight: FontWeight.bold, color: isUnlinked ? Colors.orange.shade900 : Colors.green, fontSize: 16),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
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
      _originalPrice = null;
      _originalRate = null;
      _originalDiscount = null;
    });
  }
}