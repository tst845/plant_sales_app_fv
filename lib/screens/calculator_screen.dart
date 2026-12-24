// lib\screens\calculator_screen.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'calculator_manager.dart';
import '../main.dart';
import '../models/order.dart';
import 'order_manager.dart';
import 'sync_dialog.dart';
import 'order_edit_screen.dart';
import '../utils/unit_converter.dart';
import '../constants/units.dart';
import '../utils/money.dart';

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});
  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  bool _isOrderMode = false;
  bool _isReorderMode = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: const Text('Калькулятор скидок'),
        actions: [
           if (_isReorderMode)
            TextButton(
              onPressed: () => setState(() => _isReorderMode = false),
              child: const Text('Готово', style: TextStyle(color: Colors.blue, fontWeight: FontWeight.bold)),
            ),
          // Кнопка "Синхронизация / В заказ"
          ValueListenableBuilder<bool>(
            valueListenable: OrderManager.instance.isSyncedWithCalculator,
            builder: (context, isSynced, child) {
              if (isSynced) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8.0),
                  child: ActionChip(
                    avatar: const Icon(Icons.link, color: Colors.white, size: 16),
                    label: const Text('Заказ', style: TextStyle(color: Colors.white)),
                    backgroundColor: Colors.blue,
                    onPressed: () {
                      _syncCalcToOrder(); 
                      mainScreenTabNotifier.value = 2; 
                      
                      // --- ДОБАВИТЬ ПЕРЕХОД ---
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const OrderEditScreen()),
                      );
                    },
                  ),
                );
              }
              return IconButton(
                icon: Icon(
                  Icons.receipt_long,
                  color: _isOrderMode ? Colors.orange : Colors.blueGrey,
                ),
                tooltip: 'В заказ',
                onPressed: () => setState(() => _isOrderMode = !_isOrderMode),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep, color: Colors.red),
            tooltip: 'Очистить всё',
            onPressed: () async {
              if (OrderManager.instance.isSyncedWithCalculator.value) {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Очистить всё?'),
                    content: const Text('Синхронизация с заказом будет разорвана, и все препараты будут удалены из заказа и калькулятора.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
                      ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Очистить', style: TextStyle(color: Colors.red))),
                    ]
                  )
                );
                if (confirm == true) {
                   CalculatorManager.instance.clearAll();
                   OrderManager.instance.clearActiveOrder();
                }
              } else {
                CalculatorManager.instance.clearAll();
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ValueListenableBuilder<List<CalcItem>>(
              valueListenable: CalculatorManager.instance.items,
              builder: (context, items, child) {
                if (items.isEmpty) {
                  return const Center(child: Text('Список пуст.\nДобавьте препараты из каталога.', textAlign: TextAlign.center));
                }

                return Column(
                  children: [
                    Expanded(
                      child: AnimatedPadding(
                        duration: const Duration(milliseconds: 150),
                        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
                        child: ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          itemCount: items.length,
                          onReorder: (oldIndex, newIndex) {
                            CalculatorManager.instance.reorderItems(oldIndex, newIndex);
                            if (OrderManager.instance.isSyncedWithCalculator.value) {
                              final order = OrderManager.instance.activeOrder.value;
                              if (order != null) {
                                final newOrderItems = CalculatorManager.instance.items.value.map((c) => OrderItem(
                                  productId: c.productId == 0 ? null : c.productId,
                                  productName: c.name,
                                  basePriceCents: c.basePriceCents,
                                  catalogPriceCents: c.catalogPriceCents,
                                  discountBp: c.discountBp ?? 0,
                                  rate: c.rate,
                                  rateUnit: c.rateUnit,
                                  area: c.area,
                                  packageUnit: c.basePriceUnit ?? 'ед.',
                                )).toList();
                                OrderManager.instance.updateItems(newOrderItems);
                              }
                            }
                          },
                          itemBuilder: (context, index) {
                            return _CalculatorItemCard(
                              key: ValueKey(items[index].productId),
                              item: items[index],
                              index: index,
                              isReorderMode: _isReorderMode,
                              onLongPress: () {
                                setState(() => _isReorderMode = true);
                              },
                              onUnitsPressed: () => _showUnitsDialog(items[index].productId),
                            );
                          },
                        ),
                      ),
                    ),
                    _buildTotalPanel(items),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: _isOrderMode && CalculatorManager.instance.items.value.isNotEmpty
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              FloatingActionButton.extended(
                heroTag: 'new_order',
                onPressed: () => _transferToOrder(context, isNew: true),
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('В новый заказ'),
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
              ),
              
              const SizedBox(height: 12),
              FloatingActionButton(
                heroTag: 'cancel',
                onPressed: () => setState(() => _isOrderMode = false),
                child: const Icon(Icons.close),
              ),
            ],
          )
        : null,
    );
  }

  Widget _buildTotalPanel(List<CalcItem> items) {
    double? totalCost;
    bool hasProblem = false;
    for (var item in items) {
      final c = item.totalCost;
      if (c == null) { hasProblem = true; break; }
      totalCost = (totalCost ?? 0) + c;
    }
    if (hasProblem) totalCost = null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        border: const Border(top: BorderSide(color: Colors.grey, width: 1)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text('Итого к оплате:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          Text(
            totalCost != null
              ? '${Money.formatCentsWithSeparators((totalCost * 100).round())} ₽'
              : '—',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20, color: Colors.green.shade700),
          ),
        ],
      ),
    );
  }

  BuildContext? _unitsDialogContext;

  Future<void> _showUnitsDialog(int productId) async {
    if (_unitsDialogContext != null && _unitsDialogContext!.mounted) {
      Navigator.of(_unitsDialogContext!).pop();
    }

    CalcItem item = CalculatorManager.instance.items.value.firstWhere(
      (e) => e.productId == productId,
      orElse: () => throw StateError('item not found'),
    );

    final rateUnitOptions = UnitConstants.rateUnits;

    await showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      barrierDismissible: false,
      builder: (ctx) {
        _unitsDialogContext = ctx;
        return StatefulBuilder(
          builder: (innerCtx, setDialogState) {
            final current = CalculatorManager.instance.items.value.firstWhere(
              (e) => e.productId == productId,
              orElse: () => item,
            );
            final targetOptions = current.rateUnit != null
                ? UnitConverter.availableConversions(current.rateUnit!)
                : <String>[];
            final validTarget =
                (current.targetUnit != null && targetOptions.contains(current.targetUnit))
                    ? current.targetUnit
                    : null;
            final validRateUnit =
                (current.rateUnit != null && rateUnitOptions.contains(current.rateUnit))
                    ? current.rateUnit
                    : null;

            return Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 80, left: 16, right: 16),
                child: AlertDialog(
                  titlePadding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  title: Row(
                    children: [
                      const Expanded(
                        child: Text('Единицы измерения',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const SizedBox(width: 100, child: Text('Единица нормы', style: TextStyle(fontSize: 13))),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 150,
                            child: DropdownButton<String>(
                              isExpanded: true,
                              isDense: true,
                              menuMaxHeight: 288,
                              value: validRateUnit,
                              items: [
                                const DropdownMenuItem<String>(value: '', child: Text('—')),
                                ...rateUnitOptions.map((u) => DropdownMenuItem<String>(
                                      value: u,
                                      child: Text(u, overflow: TextOverflow.ellipsis),
                                    )),
                              ],
                              onChanged: (v) {
                                final newVal = (v == null || v.isEmpty) ? null : v;
                                CalculatorManager.instance.updateRateUnit(productId, newVal);
                                setDialogState(() {});
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const SizedBox(width: 100, child: Text('Пересчитать в', style: TextStyle(fontSize: 13))),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 150,
                            child: DropdownButton<String>(
                              isExpanded: true,
                              isDense: true,
                              menuMaxHeight: 288,
                              value: validTarget,
                              items: [
                                const DropdownMenuItem<String>(value: '', child: Text('—')),
                                ...targetOptions.map((u) => DropdownMenuItem<String>(
                                      value: u,
                                      child: Text(u, overflow: TextOverflow.ellipsis),
                                    )),
                              ],
                              onChanged: targetOptions.isEmpty
                                  ? null
                                  : (v) {
                                      final newVal = (v == null || v.isEmpty) ? null : v;
                                      CalculatorManager.instance
                                          .updateTargetUnit(productId, newVal);
                                      setDialogState(() {});
                                    },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    _unitsDialogContext = null;
  }
  
  Future<void> _transferToOrder(BuildContext context, {required bool isNew}) async {
    final calcItems = CalculatorManager.instance.items.value;
    if (calcItems.isEmpty) return;

    if (isNew) {
      if (OrderManager.instance.activeOrder.value != null) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Внимание'),
            content: const Text('У вас есть активный заказ. Заменить его новым?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Заменить')),
            ],
          )
        );
        if (replace != true) return;
      }
      
      OrderManager.instance.startNewOrder();
      OrderManager.instance.isSyncedWithCalculator.value = true;
      
      final newItems = calcItems.map((c) => OrderItem(
        productId: c.productId == 0 ? null : c.productId,
        productName: c.name,
        basePriceCents: c.basePriceCents,
        catalogPriceCents: c.catalogPriceCents,
        discountBp: c.discountBp ?? 0,
        rate: c.rate,
        rateUnit: c.rateUnit,
        area: c.area,
        packageUnit: c.basePriceUnit ?? 'ед.',
      )).toList();
      
      OrderManager.instance.updateItems(newItems);
      CalculatorManager.instance.syncWithOrderItems(newItems);
      
      mainScreenTabNotifier.value = 2;
      setState(() => _isOrderMode = false);
      // --- ДОБАВИТЬ ПЕРЕХОД ---
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const OrderEditScreen()),
      );
    } else {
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
        mainScreenTabNotifier.value = 2;
        setState(() => _isOrderMode = false);
        // --- ДОБАВИТЬ ПЕРЕХОД ---
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const OrderEditScreen()),
        );
      }
    }
  }

  void _syncCalcToOrder() {
    if (!OrderManager.instance.isSyncedWithCalculator.value) return;
    
    final calcItems = CalculatorManager.instance.items.value;
    final order = OrderManager.instance.activeOrder.value;
    if (order == null) return;

    final List<OrderItem> newItems = calcItems.map((c) => OrderItem(
      productId: c.productId == 0 ? null : c.productId,
      productName: c.name,
      basePriceCents: c.basePriceCents,
      catalogPriceCents: c.catalogPriceCents,
      discountBp: c.discountBp ?? 0,
      rate: c.rate,
      rateUnit: c.rateUnit,
      area: c.area,
      packageUnit: c.basePriceUnit ?? 'ед.',
    )).toList();

    OrderManager.instance.updateItems(newItems);
  }
}

class _CalculatorItemCard extends StatefulWidget {
  final CalcItem item;
  final int index;
  final bool isReorderMode;
  final VoidCallback onLongPress;
  final VoidCallback onUnitsPressed;

  const _CalculatorItemCard({
    super.key,
    required this.item,
    required this.index,
    required this.isReorderMode,
    required this.onLongPress,
    required this.onUnitsPressed,
  });

  @override
  State<_CalculatorItemCard> createState() => _CalculatorItemCardState();
}

class _CalculatorItemCardState extends State<_CalculatorItemCard> {
  late TextEditingController _percentCtrl, _rubCtrl, _finalCtrl, _rateCtrl, _areaCtrl, _volumeCtrl, _basePriceCtrl;
  final FocusNode _percentFocus = FocusNode(), _rubFocus = FocusNode(), _finalFocus = FocusNode(), _rateFocus = FocusNode(), _areaFocus = FocusNode(), _volumeFocus = FocusNode(), _basePriceFocus = FocusNode();
  final GlobalKey _cardKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _initControllers();
    for (final f in [_percentFocus, _rubFocus, _finalFocus, _rateFocus, _areaFocus, _volumeFocus]) {
      f.addListener(_onFieldFocus);
    }
  }

  void _onFieldFocus() {
    if (_rateFocus.hasFocus || _areaFocus.hasFocus || _volumeFocus.hasFocus ||
        _percentFocus.hasFocus || _rubFocus.hasFocus || _finalFocus.hasFocus) {
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted && _cardKey.currentContext != null) {
          Scrollable.ensureVisible(
            _cardKey.currentContext!,
            alignment: 1.0,
            duration: const Duration(milliseconds: 200),
          );
        }
      });
    }
  }


  void _initControllers() {
    _basePriceCtrl = TextEditingController(
        text: widget.item.basePriceCents == 0 ? '' : _formatMoney(widget.item.basePrice));
    _percentCtrl = TextEditingController(
        text: widget.item.discountBp != null ? Money.formatBp(widget.item.discountBp) : '');
    _rubCtrl = TextEditingController(text: _formatMoney(widget.item.rub));
    _finalCtrl = TextEditingController(text: _formatMoney(widget.item.finalPrice));
    _rateCtrl = TextEditingController(text: _formatQty(widget.item.rate));
    _areaCtrl = TextEditingController(text: _formatQty(widget.item.displayArea));
    _volumeCtrl = TextEditingController(text: _formatQty(widget.item.displayRequiredVolume));
  }

  @override
  void didUpdateWidget(covariant _CalculatorItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_basePriceFocus.hasFocus) {
      final newText = widget.item.basePriceCents == 0 ? '' : _formatMoney(widget.item.basePrice);
      if (_basePriceCtrl.text != newText) _basePriceCtrl.text = newText;
    }
    if (!_percentFocus.hasFocus) {
      final newText = widget.item.discountBp != null ? Money.formatBp(widget.item.discountBp) : '';
      if (_percentCtrl.text != newText) _percentCtrl.text = newText;
    }
    if (!_rubFocus.hasFocus) _rubCtrl.text = _formatMoney(widget.item.rub);
    if (!_finalFocus.hasFocus) _finalCtrl.text = _formatMoney(widget.item.finalPrice);
    if (!_rateFocus.hasFocus) _rateCtrl.text = _formatQty(widget.item.rate);
    if (!_areaFocus.hasFocus) _areaCtrl.text = _formatQty(widget.item.displayArea);
    if (!_volumeFocus.hasFocus) _volumeCtrl.text = _formatQty(widget.item.displayRequiredVolume);
  }

  String _formatMoney(double? val) {
    if (val == null) return '';
    return val.toStringAsFixed(2).replaceAll('.', ',');
  }

  String _formatQty(double? val) {
    if (val == null) return '';
    if (val == 0) return '0';
    if (val == val.roundToDouble()) return val.toInt().toString();
    if (val.abs() >= 0.001) {
      var s = val.toStringAsFixed(3).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
      return s.replaceAll('.', ',');
    }
    if (val.abs() >= 0.000001) {
      var s = val.toStringAsFixed(6).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
      return s.replaceAll('.', ',');
    }
    return val.toStringAsExponential(2).replaceAll('.', ',');
  }

  @override
  void dispose() {
    _basePriceCtrl.dispose();
    _percentCtrl.dispose(); _rubCtrl.dispose(); _finalCtrl.dispose(); _rateCtrl.dispose(); _areaCtrl.dispose(); _volumeCtrl.dispose();
    _basePriceFocus.dispose();
    _percentFocus.dispose(); _rubFocus.dispose(); _finalFocus.dispose(); _rateFocus.dispose(); _areaFocus.dispose(); _volumeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final displayNum = item.displayNumerator;
    final displayDen = item.displayDenominator;
    final basePriceUnit = item.basePriceUnit;
    final bool basePriceEditable =
        item.productId == 0 || item.catalogPriceCents == null || item.catalogPriceCents == 0;
    
    final priceUnit = item.rateNumerator ?? item.basePriceUnit;
    final priceValue = item.priceInRateNumerator;
    final basePriceStr = priceUnit != null
        ? '${priceValue.toStringAsFixed(2)} ₽/$priceUnit'
        : '${priceValue.toStringAsFixed(2)} ₽';

    // Цена за единицу displayDen
    final pricePerDen = item.pricePerDisplayDenominator;
    final hasDiscount = item.percent != null && item.percent! > 0;
    final pricePerDenFinal = (pricePerDen != null && hasDiscount)
        ? pricePerDen * (1 - item.percent! / 100)
        : pricePerDen;
    final denUnit = displayDen ?? 'ед.';

    final pricePerDenStr = pricePerDen != null
        ? (hasDiscount
            ? 'Цена за $denUnit: ${pricePerDen.toStringAsFixed(2)} ₽ ~ ${pricePerDenFinal!.toStringAsFixed(2)} ₽'
            : 'Цена за $denUnit: ${pricePerDen.toStringAsFixed(2)} ₽')
        : 'Цена за $denUnit: —';

    final totalCostStr = item.totalCost != null
        ? '${Money.formatCentsWithSeparators((item.totalCost! * 100).round())} ₽'
        : '—';

    // Кнопка ⇄: красная, если единица не определена или несовместима с ценой
    final showRedIcon = item.hasUnitMismatch;
    final iconColor = showRedIcon ? Colors.red : Colors.blueGrey;

    return GestureDetector(
      key: _cardKey,
      onLongPress: widget.onLongPress,
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // СТРОКА 1: drag + название + ⇄ + крестик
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
                  Expanded(
                    child: Text(item.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  IconButton(
                    icon: Icon(Icons.swap_horiz, color: iconColor),
                    tooltip: 'Единицы измерения',
                    onPressed: widget.onUnitsPressed,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.red),
                    onPressed: () => CalculatorManager.instance.removeItem(item.productId),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),

              // СТРОКА 2: Базовая цена + сброс
              Row(
                children: [
                  Expanded(
                    child: basePriceEditable
                        ? TextField(
                            controller: _basePriceCtrl,
                            focusNode: _basePriceFocus,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                            decoration: InputDecoration(
                              isDense: true,
                              border: const OutlineInputBorder(),
                              suffixText: basePriceUnit != null ? '₽/$basePriceUnit' : '₽',
                              suffixStyle: const TextStyle(fontSize: 11, color: Colors.grey),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                            style: const TextStyle(color: Color.fromARGB(255, 1, 134, 195), fontSize: 14, fontWeight: FontWeight.w600),
                            onChanged: (v) => CalculatorManager.instance.updateBasePrice(item.productId, v),
                          )
                        : Text(
                            basePriceStr,
                            style: const TextStyle(color: Color.fromARGB(255, 1, 134, 195), fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.blueGrey),
                    tooltip: 'Сбросить',
                    onPressed: () => CalculatorManager.instance.resetItem(item.productId),
                    padding: EdgeInsets.zero, constraints: const BoxConstraints(), visualDensity: VisualDensity.compact,
                  ),
                ],
              ),

              // СТРОКА 3: Цена за знаменатель (₽/га, ₽/т, ...)
              Text(
                pricePerDenStr,
                style: TextStyle(color: Colors.orange.shade800, fontSize: 13),
              ),

              const SizedBox(height: 12),

              // СТРОКА 4: Скидка
              Row(
                children: [
                  Expanded(child: TextField(controller: _percentCtrl, focusNode: _percentFocus, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))], decoration: const InputDecoration(labelText: '%', isDense: true, border: OutlineInputBorder()), onChanged: (v) => CalculatorManager.instance.updatePercent(item.productId, v))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _rubCtrl, focusNode: _rubFocus, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))], decoration: const InputDecoration(labelText: 'Руб.', isDense: true, border: OutlineInputBorder()), onChanged: (v) => CalculatorManager.instance.updateRub(item.productId, v))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _finalCtrl, focusNode: _finalFocus, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))], decoration: const InputDecoration(labelText: 'Итого', isDense: true, border: OutlineInputBorder()), style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold), onChanged: (v) => CalculatorManager.instance.updateFinal(item.productId, v))),
                ],
              ),

              const SizedBox(height: 12),

              // СТРОКА 5: Площадь / Норма / Требуется
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _areaCtrl,
                      focusNode: _areaFocus,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      decoration: InputDecoration(labelText: item.areaLabel, isDense: true, border: const OutlineInputBorder()),
                      onChanged: (v) => CalculatorManager.instance.updateArea(item.productId, v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _rateCtrl,
                      focusNode: _rateFocus,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      decoration: InputDecoration(
                        labelText: item.rateLabel,
                        isDense: true,
                        suffixText: item.rateUnit ?? '',
                        suffixStyle: const TextStyle(fontSize: 12, color: Colors.grey),
                        border: item.hasAmbiguousRateUnit
                            ? const OutlineInputBorder(borderSide: BorderSide(color: Colors.orange, width: 2))
                            : const OutlineInputBorder(),
                      ),
                      onChanged: (v) => CalculatorManager.instance.updateRate(item.productId, v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _volumeCtrl,
                      focusNode: _volumeFocus,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      decoration: InputDecoration(
                        labelText: item.volumeLabel,
                        suffixText: item.displayNumerator ?? '',
                        suffixStyle: const TextStyle(fontSize: 12, color: Colors.grey),
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) => CalculatorManager.instance.updateVolume(item.productId, v),
                    ),
                  ),
                ],
              ),
              if (item.rateConversionHint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text(
                    item.rateConversionHint,
                    style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600),
                  ),
                ),

              const SizedBox(height: 12),

              // СТРОКА 6: Итого
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    totalCostStr,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.green),
                  ),
                  if (item.hasPriceUnitWarning && item.priceWarningUnit != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 16),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              'Убедитесь, что используете цену за ${item.priceWarningUnit}',
                              style: const TextStyle(color: Colors.orange, fontSize: 12),
                              softWrap: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}