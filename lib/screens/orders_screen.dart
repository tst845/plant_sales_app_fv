// lib\screens\orders_screen.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // Для HapticFeedback
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:excel/excel.dart' hide Border;
import 'dart:io';
import 'dart:typed_data';
import '../models/order.dart';
import '../models/need_item.dart'; // <-- Для MassInputMode
import '../database/database_helper.dart';
import '../services/need_import_service.dart';
import '../utils/app_logger.dart';
import 'order_edit_screen.dart';
import 'order_manager.dart';
import 'calculator_manager.dart';
import 'need_collector_screen.dart';
import 'need_mapping_screen.dart';
import 'need_import_handler.dart';


class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  List<Order> _orders = [];
  bool _isLoading = true;
  // --- НОВЫЕ ПЕРЕМЕННЫЕ ДЛЯ ПОИСКА ---
  bool _isSearching = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  // Новые настройки сортировки
  bool _sortByStatus = false;
  bool _sortByDate = true;
  bool _statusAscending = true; // true: Новый -> Отменен, false: Отменен -> Новый
  bool _dateAscending = false;  // true: Старые -> Новые, false: Новые -> Старые

  final bool _useDemoData = false; 
  int? _contextMenuOrderId; // ID заказа, для которого открыто меню

  int _unlinkedCount = 0;

  Future<void> _checkUnlinked() async {
    final count = await DatabaseHelper.instance.getUnlinkedCount();
    if (mounted) setState(() => _unlinkedCount = count);
  }

  @override
  void initState() {
    super.initState();
    _loadOrders();
    _checkUnlinked();
    OrderManager.instance.activeOrder.addListener(_onDraftChanged);
    DatabaseHelper.dbUpdateTrigger.addListener(_onDbUpdate);
  }
  
  @override
  void dispose() {
    OrderManager.instance.activeOrder.removeListener(_onDraftChanged);
    DatabaseHelper.dbUpdateTrigger.removeListener(_onDbUpdate);
    _searchController.dispose(); 
    _searchFocusNode.dispose();
    super.dispose();
  }
  void _onDbUpdate() {
    if (mounted) _loadOrders();
  }

  void _onDraftChanged() {
    if (mounted) setState(() {});
  }

  Future<List<String>?> _showSheetSelectionDialog(List<Map<String, dynamic>> parsedSheets) async {
    final selected = <String>{parsedSheets.first['sheetName']};
    return await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Выбор листов'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Выберите листы для импорта:', style: TextStyle(color: Colors.grey)),
                const SizedBox(height: 8),
                ...parsedSheets.map((s) {
                  final name = s['sheetName'] as String;
                  final rowCount = (s['dataRows'] as List).length;
                  return CheckboxListTile(
                    title: Text(name),
                    subtitle: Text('$rowCount строк'),
                    value: selected.contains(name),
                    onChanged: (v) {
                      setModalState(() {
                        if (v == true) { selected.add(name); } else { selected.remove(name); }
                      });
                    },
                  );
                }),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('Отмена')),
            ElevatedButton(
              onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, selected.toList()),
              child: const Text('Далее'),
            ),
          ],
        ),
      ),
    );
  }

  Future<Map<String, bool>?> _showColumnsSelectionDialog() async {
    bool incName = true;
    bool incComposition = true;
    bool incBasePrice = true;
    bool incDiscount = true;
    bool incFinalPrice = true;
    bool incRate = true;
    bool incArea = true;
    bool incVolume = true;
    bool incTotal = true;

    return await showDialog<Map<String, bool>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return AlertDialog(
            title: const Text('Экспорт заказа в Excel'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Выберите колонки для выгрузки:', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  CheckboxListTile(title: const Text('Наименование'), value: incName, onChanged: (v) => setModalState(() => incName = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Действующие вещества (ДВ)'), value: incComposition, onChanged: (v) => setModalState(() => incComposition = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Цена (прайс)'), value: incBasePrice, onChanged: (v) => setModalState(() => incBasePrice = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Скидка, %'), value: incDiscount, onChanged: (v) => setModalState(() => incDiscount = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Цена'), value: incFinalPrice, onChanged: (v) => setModalState(() => incFinalPrice = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Норма расхода'), value: incRate, onChanged: (v) => setModalState(() => incRate = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Площадь, га'), value: incArea, onChanged: (v) => setModalState(() => incArea = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Требуемый объем'), value: incVolume, onChanged: (v) => setModalState(() => incVolume = v!), dense: true, contentPadding: EdgeInsets.zero),
                  CheckboxListTile(title: const Text('Стоимость позиции'), value: incTotal, onChanged: (v) => setModalState(() => incTotal = v!), dense: true, contentPadding: EdgeInsets.zero),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('Отмена')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, {
                  'name': incName, 'basePrice': incBasePrice, 'discount': incDiscount,
                  'composition': incComposition,
                  'finalPrice': incFinalPrice, 'rate': incRate, 'area': incArea,
                  'volume': incVolume, 'total': incTotal,
                }), 
                child: const Text('Продолжить')
              ),
            ],
          );
        }
      ),
    );
  }

  Future<void> _loadOrders() async {
    setState(() => _isLoading = true);
    _checkUnlinked();

    if (_useDemoData) {
      // ... (оставляем демо-данные как было) ...
      await Future.delayed(const Duration(milliseconds: 300));
      setState(() {
        _orders = [
          Order(id: 1, clientName: 'ООО "АгроПром"', orderDate: DateTime(2026, 11, 1), status: 'Новый', items: []),
          Order(id: 2, clientName: 'Иванов И.И.', orderDate: DateTime(2026, 10, 28), status: 'Выполнен', items: []),
        ];
        _isLoading = false;
      });
    } else {
      final loaded = await DatabaseHelper.instance.getAllOrders();
      setState(() {
        _orders = loaded;
        _isLoading = false;
      });
    }
  }
  
  Color _getStatusColor(String status) {
    switch (status) {
      case 'Новый': return Colors.green.shade600;
      case 'В работе': return Colors.blue.shade600;
      case 'Выполнен': return  Colors.orange.shade700;
      case 'Отменен': return Colors.red.shade600;
      default: return Colors.grey;
    }
  }

  IconData _getStatusIcon(String status) {
    switch (status) {
      case 'Новый': return Icons.fiber_new;
      case 'В работе': return Icons.hourglass_top;
      case 'Выполнен': return Icons.check_circle;
      case 'Отменен': return Icons.cancel;
      default: return Icons.receipt_long;
    }
  }

  List<Order> get _sortedOrders {
    var list = List<Order>.from(_orders);

    // --- ФИЛЬТРАЦИЯ ПО ПОИСКУ ---
    if (_searchQuery.isNotEmpty) {
      list = list.where((o) => 
        o.clientName.toLowerCase().contains(_searchQuery.toLowerCase())
      ).toList();
    }
    
    int getStatusWeight(String status) {
      switch (status) {
        case 'Новый': return 1;
        case 'В работе': return 2;
        case 'Выполнен': return 3;
        case 'Отменен': return 4;
        default: return 5;
      }
    }

    list.sort((a, b) {
      int cmp = 0;

      // 1. Сначала сортируем по статусу (если включено)
      if (_sortByStatus) {
        cmp = getStatusWeight(a.status).compareTo(getStatusWeight(b.status));
        if (!_statusAscending) cmp = -cmp;
      }

      // 2. Если статусы равны (или сортировка по статусу выключена) - сортируем по дате
      if (cmp == 0 && _sortByDate) {
        cmp = a.orderDate.compareTo(b.orderDate);
        if (!_dateAscending) cmp = -cmp;
      }
      
      // 3. Если обе сортировки выключены, применяем дефолт: сначала новые
      if (cmp == 0 && !_sortByStatus && !_sortByDate) {
        cmp = a.orderDate.compareTo(b.orderDate);
        cmp = -cmp; 
      }

      return cmp;
    });
    
    return list;
  }
   
  void _showSortSheet() {
    bool tempSortByStatus = _sortByStatus;
    bool tempSortByDate = _sortByDate;
    bool tempStatusAsc = _statusAscending;
    bool tempDateAsc = _dateAscending;

    showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Сортировка', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              
              // Сортировка по статусу
              SwitchListTile(
                title: const Text('По статусу'),
                value: tempSortByStatus,
                onChanged: (v) => setModalState(() => tempSortByStatus = v),
                contentPadding: EdgeInsets.zero,
                secondary: tempSortByStatus ? IconButton(
                  icon: Icon(tempStatusAsc ? Icons.arrow_upward : Icons.arrow_downward),
                  onPressed: () => setModalState(() => tempStatusAsc = !tempStatusAsc),
                  tooltip: tempStatusAsc ? 'Новый -> Отменен' : 'Отменен -> Новый',
                ) : null,
              ),
              const Divider(),
              
              // Сортировка по дате
              SwitchListTile(
                title: const Text('По дате'),
                value: tempSortByDate,
                onChanged: (v) => setModalState(() => tempSortByDate = v),
                contentPadding: EdgeInsets.zero,
                secondary: tempSortByDate ? IconButton(
                  icon: Icon(tempDateAsc ? Icons.arrow_upward : Icons.arrow_downward),
                  onPressed: () => setModalState(() => tempDateAsc = !tempDateAsc),
                  tooltip: tempDateAsc ? 'Старые -> Новые' : 'Новые -> Старые',
                ) : null,
              ),
              
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity, height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade600, foregroundColor: Colors.white),
                  onPressed: () {
                    setState(() {
                      _sortByStatus = tempSortByStatus;
                      _sortByDate = tempSortByDate;
                      _statusAscending = tempStatusAsc;
                      _dateAscending = tempDateAsc;
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('Применить'),
                ),
              )
            ],
          ),
        ),
      ),
    );
  }

  Future<Map<int, String>> _buildCompositionMap() async {
    final products = await DatabaseHelper.instance.getAllProducts();
    final compMap = <int, String>{};
    for (var p in products) {
      if (p.id != null) {
        if (p.activeIngredients.isNotEmpty) {
          compMap[p.id!] = p.activeIngredients
              .map((i) => '${i.name} ${i.concentration ?? ""} ${i.unit}'.trim())
              .join('; ');
        } else {
          compMap[p.id!] = p.composition ?? '';
        }
      }
    }
    return compMap;
  }

  // Генерация байтов Excel (для отправки и сохранения)
  Uint8List _generateOrderExcelBytes(
    Order order,
    Map<String, bool> columns,
    Map<int, String?> compositions, // <-- ВОТ ЭТОТ ПАРАМЕТР ПРОПУЩЕН У ВАС
  ) {
    final excel = Excel.createExcel();
    final Sheet sheet = excel['Заказ'];
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final dateStr = '${order.orderDate.day}.${order.orderDate.month}.${order.orderDate.year}';
    sheet.appendRow([TextCellValue('Заказ №${order.id ?? "Черновик"}')]);
    sheet.appendRow([TextCellValue('Клиент:'), TextCellValue(order.clientName)]);
    sheet.appendRow([TextCellValue('Дата:'), TextCellValue(dateStr), TextCellValue('Статус:'), TextCellValue(order.status)]);
    sheet.appendRow([TextCellValue('')]);

    // Формируем заголовки
    List<TextCellValue> headers = [];
    if (columns['name']!) headers.add(TextCellValue('Наименование'));
    if (columns['composition']!) headers.add(TextCellValue('Действующие вещества'));
    if (columns['basePrice']!) headers.add(TextCellValue('Цена (прайс)'));
    if (columns['discount']!) headers.add(TextCellValue('Скидка, %'));
    if (columns['finalPrice']!) headers.add(TextCellValue('Цена'));
    if (columns['rate']!) headers.add(TextCellValue('Норма расхода'));
    if (columns['area']!) headers.add(TextCellValue('Площадь, га'));
    if (columns['volume']!) headers.add(TextCellValue('Требуемый объем'));
    if (columns['total']!) headers.add(TextCellValue('Стоимость'));

    if (headers.isEmpty) throw Exception('Не выбрано ни одной колонки');
    sheet.appendRow(headers);

    // Заполняем строки
    for (var item in order.items) {
      List<CellValue?> rowData = [];
      if (columns['name']!) rowData.add(TextCellValue(item.productName));
      
      if (columns['composition']!) {
        String comp = '';
        if (item.productId != null) {
          comp = compositions[item.productId] ?? '';
        }
        rowData.add(TextCellValue(comp));
      }

      if (columns['basePrice']!) rowData.add(DoubleCellValue(item.basePrice));
      if (columns['discount']!) rowData.add(DoubleCellValue(item.discountPercent));
      if (columns['finalPrice']!) rowData.add(DoubleCellValue(item.discountedPrice));
      if (columns['rate']!) rowData.add(DoubleCellValue(item.rate));
      if (columns['area']!) rowData.add(DoubleCellValue(item.area));
      if (columns['volume']!) rowData.add(TextCellValue('${item.requiredVolume.toStringAsFixed(2)} ${item.packageUnit}'));
      if (columns['total']!) rowData.add(DoubleCellValue(item.totalPrice));
      sheet.appendRow(rowData);
    }

    if (columns['total']!) {
      List<CellValue?> totalRow = List.generate(headers.length - 1, (_) => TextCellValue(''));
      totalRow.add(DoubleCellValue(order.totalAmount));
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

  // Отправка в мессенджер
  Future<void> _shareOrderToMessenger(Order order) async {
    final columns = await _showColumnsSelectionDialog();
    if (columns == null) return;

    try {
      final compMap = await _buildCompositionMap();
      final bytes = _generateOrderExcelBytes(order, columns, compMap);

      final tempDir = await getTemporaryDirectory();
      final dateStr = '${order.orderDate.day}.${order.orderDate.month}.${order.orderDate.year}';
      final file = File('${tempDir.path}/Заказ_${order.id}_$dateStr.xlsx');
      await file.writeAsBytes(bytes);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Заказ №${order.id} для ${order.clientName}',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка при отправке: $e')),
        );
      }
    }
  }

  void _showOrderActions(BuildContext context, Order order) {
    final isDraft = order.id == null;
    
    // Определяем, является ли текущий заказ активным
    final activeOrder = OrderManager.instance.activeOrder.value;
    final isActive = activeOrder != null && activeOrder.id == order.id;

    // Включаем подсветку карточки
    setState(() {
      _contextMenuOrderId = order.id; 
    });

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ИНФОРМАЦИЯ О ЗАКАЗЕ В ЗАГОЛОВКЕ ШТОРКИ
                Text(
                  isDraft ? 'Черновик' : 'Заказ №${order.id}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.green),
                ),
                Text(
                  order.clientName.isEmpty ? 'Без имени' : order.clientName,
                  style: const TextStyle(fontSize: 16, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                // Горизонтально прокручиваемый список кнопок
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      // 1. Блок скачивания и отправки (только для сохраненных)
                      if (!isDraft) ...[
                        _buildActionButton(
                          icon: Icons.download,
                          label: 'Скачать Excel',
                          color: Colors.blue,
                          onTap: () {
                            Navigator.pop(ctx); // Закрываем шторку
                            _exportOrderToExcel(order);
                          },
                        ),
                        const SizedBox(width: 16),
                        _buildActionButton(
                          icon: Icons.share,
                          label: 'Отправить в мессенджер',
                          color: Colors.green,
                          onTap: () {
                            Navigator.pop(ctx); // Закрываем шторку
                            _shareOrderToMessenger(order);
                          },
                        ),
                        const SizedBox(width: 16),
                      ],
                      
                      // 2. Кнопка редактирования
                      _buildActionButton(
                        icon: Icons.edit,
                        label: 'Редактировать',
                        color: Colors.orange,
                        onTap: () async {
                          Navigator.pop(ctx); // Закрываем шторку
                          
                          OrderManager.instance.setActiveOrder(order);
                          final res = await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => OrderEditScreen(order: isDraft ? null : order),
                            ),
                          );
                          if (res == true) _loadOrders();
                        },
                      ),

                      // 3. Кнопка быстрого сохранения (в самом конце)
                      if (isDraft || isActive) ...[
                        const SizedBox(width: 16), // Отступ перед кнопкой
                        _buildActionButton(
                          icon: Icons.save,
                          label: 'Сохранить',
                          color: Colors.green,
                          onTap: () {
                            Navigator.pop(ctx); // Закрываем шторку
                            _saveActiveOrder(context, order); // Вызываем сохранение
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).then((_) {
      // Этот блок срабатывает, когда шторка полностью закрылась (любым способом)
      if (mounted) {
        setState(() {
          _contextMenuOrderId = null; // Убираем подсветку
        });
      }
    });
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 100, // Фиксированная ширина для аккуратности
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: color.withValues(alpha: 0.1),
              child: Icon(icon, color: color, size: 28),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

    Widget _buildOrderCard(Order order, Order? activeOrder) {
    final bool isDraft = order.id == null;
    final bool isActive = activeOrder != null && activeOrder.id == order.id;
    
    // Проверяем, открыто ли меню для этого заказа
    final bool isMenuOpenForThisOrder = _contextMenuOrderId == order.id;

    // Логика подсветки:
    // 1. Если открыто меню — красим в светло-зеленый (или голубой)
    // 2. Иначе, если это черновик или активный заказ — в голубой
    final Color? cardColor = isMenuOpenForThisOrder 
        ? Colors.green.shade100 // Яркая подсветка для меню
        : (isDraft || isActive ? Colors.blue.shade50 : null);

    // Логика рамки
    final BorderSide borderSide = isMenuOpenForThisOrder
        ? BorderSide(color: Colors.green.shade600, width: 2) // Жирная рамка для меню
        : (isDraft || isActive 
            ? BorderSide(color: Colors.blue.shade300, width: 1.5) 
            : BorderSide.none);

    final dateStr = '${order.orderDate.day}.${order.orderDate.month}.${order.orderDate.year}';

    return InkWell(
      // Обработка долгого нажатия
      onLongPress: () {
        HapticFeedback.vibrate(); // Легкая вибрация
        _showOrderActions(context, order);
      },
      borderRadius: BorderRadius.circular(12),
      child: Dismissible(
        key: Key('order_${order.id ?? 'draft'}'),
        direction: DismissDirection.endToStart,
        background: Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(color: Colors.red.shade400, borderRadius: BorderRadius.circular(12)),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          child: const Icon(Icons.delete_forever, color: Colors.white, size: 32),
        ),
        confirmDismiss: (direction) async {
          return await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Удаление заказа'),
              content: Text(isDraft ? 'Удалить черновик?' : 'Вы уверены, что хотите удалить заказ №${order.id}?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true), 
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                  child: const Text('Удалить')
                ),
              ],
            ),
          );
        },
        onDismissed: (direction) async {
          if (isDraft) {
            OrderManager.instance.clearActiveOrder();
          } else {
            await DatabaseHelper.instance.deleteOrder(order.id!);
          }
          DatabaseHelper.dbUpdateTrigger.value++; 
          _loadOrders();
        },

        child: Card(
          margin: const EdgeInsets.only(bottom: 8),
          color: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: borderSide, // <-- Применяем рамку
          ),
          child: ExpansionTile(
            leading: CircleAvatar(
              backgroundColor: isDraft ? Colors.blue : _getStatusColor(order.status),
              child: Icon(isDraft ? Icons.edit_document : _getStatusIcon(order.status), color: Colors.white),
            ),
            // Заголовок теперь содержит имя и кнопку быстрого сохранения
            title: Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isDraft
                          ? 'Черновик (${order.clientName.isEmpty ? "Без имени" : order.clientName})'
                          : order.clientName,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isDraft ? Colors.blue.shade900 : null,
                      ),
                      softWrap: true,
                    ),
                  ),
                  // Кнопка сохранения для активного заказа
                  if (isActive || isDraft)
                    IconButton(
                      icon: const Icon(Icons.save, color: Colors.green),
                      tooltip: 'Быстрое сохранение',
                      onPressed: () => _saveActiveOrder(context, order),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('от $dateStr'),
                Text('Позиций: ${order.items.length}'),
              ],
            ),
            children: [
              const Divider(height: 1),
              if (order.items.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Text('Заказ пуст'),
                )
              else
                ...order.items.map((item) => ListTile(
                      dense: true,
                      title: Text(item.productName),
                      subtitle: Text(
                        'Норма: ${item.rate} ${item.packageUnit}/га | Требуется: ${item.requiredVolume.toStringAsFixed(2)} ${item.packageUnit}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: Text(
                        '${item.totalPrice.toStringAsFixed(2)} ₽',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green),
                      ),
                    )),
              // Итоговая сумма
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      'Итого: ${order.totalAmount.toStringAsFixed(2)} ₽',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.green),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

    Future<void> _showUnlinkedDialog() async {
    // ИСПОЛЬЗУЕМ ПРАВИЛЬНЫЙ МЕТОД, который возвращает имена клиентов
    final report = await DatabaseHelper.instance.getUnattachedProductsWithOrders();
    if (!mounted) return;
    
    if (report.isEmpty) {
      _checkUnlinked();
      return;
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Требуется ваше решение', style: TextStyle(fontSize: 18)),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'В ваших заказах найдены препараты, которых нет в каталоге. Вы можете добавить их в справочник, чтобы в будущем с ними было проще работать. Для этого нажмите «Подробнее».',
                style: TextStyle(fontSize: 13, color: Colors.black87),
              ),
              const SizedBox(height: 16),
              // Flexible нужен, чтобы длинный список не переполнил диалог
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: report.length,
                  itemBuilder: (context, index) {
                    final item = report[index];
                    
                    final clientsStr = item['clients']?.toString() ?? '';
                    final clients = clientsStr.split('||');
                    final uniqueClients = clients.where((c) => c.isNotEmpty).toSet().toList();
                    String orderText;
                    
                    if (uniqueClients.isEmpty) {
                      orderText = 'Нет данных';
                    } else if (uniqueClients.length <= 3) {
                      orderText = uniqueClients.join(', ');
                    } else {
                      orderText = '${uniqueClients.length} заказов';
                    }

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        item['product_name']?.toString() ?? 'Без названия', 
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      subtitle: Text(
                        'В заказах: $orderText',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      dense: true,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false), 
            child: const Text('Закрыть'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Подробнее'),
          ),
        ],
      ),
    );

    if (result == true && mounted) {
      // Передаем список имен в экран привязки
      final namesToRelink = report.map((e) => e['product_name'] as String).toList();
      
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => NeedCollectorScreen(
            mode: MassInputMode.relink,
            initialProductNames: namesToRelink,
          ),
        ),
      );
      if (!mounted) return;
      _loadOrders();
      _checkUnlinked();
    }
  }

  // Future<void> _importNeedFromExcel() async {
  //   try {
  //     final result = await FilePicker.pickFiles(
  //       type: FileType.custom,
  //       allowedExtensions: ['xlsx'],
  //     );
  //     if (result == null || result.isEmpty) return;

  //     final path = result.first.path;
  //     if (path == null) return;

  //     final bytes = await File(path).readAsBytes();
  //     Excel excel;
  //     try {
  //       excel = Excel.decodeBytes(bytes);
  //     } catch (e) {
  //       if (mounted) {
  //         ScaffoldMessenger.of(context).showSnackBar(
  //           const SnackBar(
  //             content: Text('Файл содержит неподдерживаемые стили (вероятно, отредактирован на телефоне). Сохраните его через Excel на компьютере и попробуйте снова.'),
  //             backgroundColor: Colors.red,
  //             duration: Duration(seconds: 6),
  //           ),
  //         );
  //       }
  //       return;
  //     }

  //     final parsedSheets = NeedImportService.parseExcel(excel);
  //     if (parsedSheets.isEmpty) {
  //       if (mounted) {
  //         ScaffoldMessenger.of(context).showSnackBar(
  //           const SnackBar(
  //             content: Text('Не удалось найти шапку таблицы. Проверьте, что в файле есть колонки "Наименование" и хотя бы ещё одна с данными.'),
  //             backgroundColor: Colors.red,
  //             duration: Duration(seconds: 5),
  //           ),
  //         );
  //       }
  //       return;
  //     }

  //     // Диалог выбора листов
  //     final selectedSheets = await _showSheetSelectionDialog(parsedSheets);
  //     if (selectedSheets == null || selectedSheets.isEmpty) return;
  //     // ФИЛЬТРУЕМ ЛИСТЫ: оставляем только те, что выбрал пользователь
  //     final filteredSheets = parsedSheets
  //         .where((s) => selectedSheets.contains(s['sheetName']))
  //         .toList();

  //     if (!mounted) return;
  //     final importedItems = await Navigator.push<List<NeedItem>>(
  //       context,
  //       MaterialPageRoute(
  //         builder: (context) => NeedMappingScreen(parsedSheets: filteredSheets),
  //       ),
  //     );

  //     if (importedItems == null || importedItems.isEmpty) return;
  //     if (!mounted) return;

  //     // Открываем редактор с готовым списком
  //     await Navigator.push(
  //       context,
  //       MaterialPageRoute(
  //         builder: (context) => NeedCollectorScreen(
  //           mode: MassInputMode.need,
  //           initialItems: importedItems,
  //         ),
  //       ),
  //     );
      
  //     if (!mounted) return;
  //     _loadOrders();
  //   } catch (e, st) {
  //     AppLogger().e('Ошибка импорта потребности из Excel', error: e, stackTrace: st);
  //     if (mounted) {
  //       ScaffoldMessenger.of(context).showSnackBar(
  //         SnackBar(content: Text('Ошибка импорта: $e'), backgroundColor: Colors.red),
  //       );
  //     }
  //   }
  // }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Заказы'),
        actions: [
          if (_unlinkedCount > 0)
            IconButton(
              icon: Badge(
                label: Text('$_unlinkedCount'),
                backgroundColor: Colors.orange,
                child: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
              ),
              tooltip: 'Есть препараты вне каталога',
              onPressed: _showUnlinkedDialog,
            ),
          
          IconButton(
            icon: const Icon(Icons.playlist_add, color: Colors.green),
            tooltip: 'Сбор заказа по потребности',
            onPressed: () async {
              final result = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Сбор заказа'),
                  content: const Text('Выберите способ ввода:'),
                  actions: [
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        // _importNeedFromExcel();
                        NeedImportHandler.start(context);
                      },
                      child: const Text('Импорт из Excel'),
                    ),
                    ElevatedButton(onPressed: () => Navigator.pop(ctx, 'manual'), child: const Text('Вручную')),
                  ],
                )
              );

              if (result == 'manual') {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const NeedCollectorScreen()));
              } 
            },
          ),
          IconButton(icon: const Icon(Icons.sort), onPressed: _showSortSheet),
          IconButton(
            icon: const Icon(Icons.refresh), 
            tooltip: 'Обновить',
            onPressed: _loadOrders,
          ),
        ],
        // --- СТРОКА ПОИСКА КАК В КАТАЛОГЕ ---
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60.0), // Высота под строку поиска
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              decoration: InputDecoration(
                hintText: 'Поиск по клиенту...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                          _searchFocusNode.unfocus();
                        },
                      )
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
                isDense: true, // Компактный вид
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
              onSubmitted: (_) => _searchFocusNode.unfocus(), // Скрываем клавиатуру по Enter
            ),
          ),
        ),
        // ------------------------------------
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ValueListenableBuilder(
              valueListenable: OrderManager.instance.activeOrder,
              builder: (context, activeOrder, child) {
                final hasDraft = activeOrder != null && activeOrder.id == null;

                final displayList = [
                  if (hasDraft) activeOrder,
                  ..._sortedOrders,
                ];

                // Если список пуст после фильтрации
                if (displayList.isEmpty) {
                  if (_searchQuery.isNotEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.search_off, size: 60, color: Colors.grey.shade400),
                          const SizedBox(height: 16),
                          Text(
                            'По запросу "$_searchQuery" ничего не найдено',
                            style: const TextStyle(fontSize: 16, color: Colors.grey),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    );
                  }
                  return const Center(
                    child: Text('Нет заказов.\nНажмите + чтобы создать.'),
                  );
                }

                return GestureDetector(
                  onTap: () => _searchFocusNode.unfocus(), // Скрываем клавиатуру при тапе по списку
                  child: ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: displayList.length,
                    itemBuilder: (context, index) {
                      final order = displayList[index];
                      return _buildOrderCard(order, activeOrder);
                    },
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          // ПРИНУДИТЕЛЬНО создаем новый заказ перед открытием
          OrderManager.instance.startNewOrder(); 
          
          final res = await Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const OrderEditScreen()),
          );
          if (res == true) _loadOrders();
        },
        icon: const Icon(Icons.add),
        label: const Text('Новый заказ'),
        backgroundColor: Colors.green,
        foregroundColor: Colors.white,
      ),
    );
  }

  // Метод экспорта остается без изменений
  Future<void> _exportOrderToExcel(Order order) async {
    final columns = await _showColumnsSelectionDialog();
    if (columns == null) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const AlertDialog(
        content: Row(children: [CircularProgressIndicator(), SizedBox(width: 20), Text('Генерация Excel...')]),
      ),
    );

    try {
      // ОДНА строка вместо длинного цикла
      final compMap = await _buildCompositionMap();
      
      final uint8Bytes = _generateOrderExcelBytes(order, columns, compMap);

      if (mounted) Navigator.of(context, rootNavigator: true).pop();

      final dateStr = '${order.orderDate.day}.${order.orderDate.month}.${order.orderDate.year}';
      final defaultFileName = 'order_${order.id ?? 'draft'}_$dateStr.xlsx';

      final Uri? outputUri = await FilePicker.saveFile(
        dialogTitle: 'Сохранить заказ',
        fileName: defaultFileName,
        bytes: uint8Bytes,
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );

      if (outputUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Заказ успешно экспортирован'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка экспорта: $e')),
      );
    }
  }

  Future<void> _saveActiveOrder(BuildContext context, Order order) async {
    // Берем актуальные данные из менеджера, так как пользователь мог что-то изменить
    final active = OrderManager.instance.activeOrder.value;
    if (active == null) return;

    if (active.clientName.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Укажите имя или компанию для сохранения'), backgroundColor: Colors.orange),
      );
      return;
    }

    try {
      if (active.id == null) {
        await DatabaseHelper.instance.insertOrder(active);
      } else {
        await DatabaseHelper.instance.updateOrder(active);
      }

      // Очищаем синхронизацию с калькулятором, как это делает экран редактирования
      if (OrderManager.instance.isSyncedWithCalculator.value) {
        CalculatorManager.instance.clearAll();
      }

      // Очищаем активный заказ (кнопка пропадет, заказ перейдет в обычный список)
      OrderManager.instance.clearActiveOrder();
      
      // Обновляем UI
      DatabaseHelper.dbUpdateTrigger.value++;
      _loadOrders();

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Заказ сохранен'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка сохранения: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }




}