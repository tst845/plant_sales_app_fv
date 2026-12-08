// lib/screens/need_collector_screen.dart
import 'package:flutter/material.dart';
import '../models/need_item.dart';
import '../models/product.dart';
import '../database/database_helper.dart';
import '../utils/app_logger.dart';
import 'need_review_screen.dart';
import '../services/need_import_service.dart';
import 'need_mapping_screen.dart';

class NeedCollectorScreen extends StatefulWidget {
  final MassInputMode mode;
  final List<String> initialProductNames; 
  final List<NeedItem>? initialItems;

  const NeedCollectorScreen({
    super.key, 
    this.mode = MassInputMode.need,
    this.initialProductNames = const [],
    this.initialItems,
  });

  @override
  State<NeedCollectorScreen> createState() => _NeedCollectorScreenState();
}

class _NeedCollectorScreenState extends State<NeedCollectorScreen> {
  final List<NeedItem> _items = [];
  final Set<String> _activeFields = {}; 
  List<Product> _allProducts = [];
  
  final ScrollController _scrollController = ScrollController(); 
  int? _lastAddedIndex; 

  bool get _isCatalogMode => widget.mode != MassInputMode.need;

  @override
  void initState() {
    super.initState();
    _loadProducts();

    if (_isCatalogMode) {
      _activeFields.addAll(['type', 'manufacturer', 'price']);
    }

    // ПРИОРИТЕТ 1: если передан готовый список (из импорта) — используем его
    if (widget.initialItems != null && widget.initialItems!.isNotEmpty) {
      _items.clear();
      _items.addAll(widget.initialItems!);
      
      // Автоматически активируем поля, которые есть в данных
      for (var item in _items) {
        if (item.rate != null) _activeFields.add('norm');
        if (item.area != null) _activeFields.add('area');
        if (item.quantity != null) _activeFields.add('qty');
        if (item.price != null) _activeFields.add('price');
      }
      return;
    }

    // ПРИОРИТЕТ 2: режим привязки
    if (widget.mode == MassInputMode.relink) {
      for (var name in widget.initialProductNames) {
        _items.add(NeedItem(rawName: name, oldRawName: name, type: 'Фунгицид'));
      }
    } else {
      _items.add(NeedItem(type: 'Фунгицид'));
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadRelinkDetails() async {
    if (widget.mode != MassInputMode.relink) return;
    
    final details = await DatabaseHelper.instance.getUnlinkedProductsWithDetails();
    final detailsMap = {
      for (var d in details) (d['product_name'] as String).toLowerCase(): d
    };
    
    for (var item in _items) {
      final d = detailsMap[item.rawName.toLowerCase()];
      if (d != null) {
        item.price = (d['max_price'] as num?)?.toDouble(); // <-- max_price
      }
      // Проверяем, есть ли уже в каталоге
      final existing = _allProducts.where(
        (p) => p.name.toLowerCase() == item.rawName.toLowerCase()
      ).firstOrNull;
      if (existing != null) {
        item.matchedProduct = existing;
        item.type = existing.category;
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadProducts() async {
    final products = await DatabaseHelper.instance.getAllProducts();
    if (mounted) {
      setState(() => _allProducts = products);
      await _loadRelinkDetails();
    }
  }

  void _addRow() {
    setState(() {
      _items.add(NeedItem(type: 'Фунгицид'));
      _lastAddedIndex = _items.length - 1; 
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _removeRow(int index) => setState(() => _items.removeAt(index));

  Future<void> _toggleField(String field) async {
    // Включение поля — просто добавляем и выходим
    if (!_activeFields.contains(field)) {
      setState(() => _activeFields.add(field));
      return;
    }

    // Проверяем, есть ли данные в этом поле хотя бы у одной позиции
    bool hasData = _items.any((item) {
      switch (field) {
        case 'norm': return item.rate != null;
        case 'area': return item.area != null;
        case 'qty': return item.quantity != null;
        case 'price': return item.price != null;
        default: return false;
      }
    });

    // Если данных нет — просто отключаем
    if (!hasData) {
      setState(() => _activeFields.remove(field));
      return;
    }

    // Если данные есть — спрашиваем подтверждение
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сбросить данные?'),
        content: const Text(
          'В поле есть введённые значения. Если убрать его, '
          'все данные будут удалены во всех позициях. Продолжить?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Сбросить', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _activeFields.remove(field);
      for (var item in _items) {
        if (field == 'norm') item.rate = null;
        if (field == 'area') item.area = null;
        if (field == 'qty') item.quantity = null;
        if (field == 'price') item.price = null;
      }
    });
  }

  Future<void> _proceed() async {
    final validItems = _items.where((i) => i.rawName.trim().isNotEmpty).toList();
    if (validItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Добавьте хотя бы одну позицию')));
      return;
    }

    // Для ВСЕХ режимов переходим на экран проверки. 
    // Он сам сделает валидацию, покажет диалог и сохранит в БД.
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => NeedReviewScreen(items: validItems, mode: widget.mode),
      ),
    );
  }

  bool _isSaving = false;
  void _isLoadingDialog(bool val) => setState(() => _isSaving = val);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.mode == MassInputMode.relink 
          ? 'Проверьте данные' 
          : (widget.mode == MassInputMode.catalogAdd ? 'Создание в каталоге' : 'Ввод потребности')),
        actions: [
          if (widget.mode == MassInputMode.relink)
            IconButton(
              icon: const Icon(Icons.help_outline, color: Colors.deepPurple),
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Как это работает?'),
                    content: const Text(
                      'Приложение нашло совпадения названий в заказах и каталоге.\n\n'
                      '• Если препарат уже есть в каталоге (серый блок), подтвердите, что это один и тот же продукт. Если это разные препараты, измените название.\n\n'
                      '• Если препарата нет в каталоге (зелёный блок), он будет создан.\n\n'
                      '• Если какую-то позицию не нужно добавлять, просто удалите её крестиком.\n\n'
                      'Данные в самих заказах при этом не изменятся.'
                    ),
                    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Понятно'))],
                  ),
                );
              },
            ),
            // Постоянная кнопка подтверждения
          _isSaving 
            ? const Padding(padding: EdgeInsets.all(16), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
            : IconButton(
                icon: const Icon(Icons.check, color: Colors.green),
                onPressed: _proceed,
                tooltip: _isCatalogMode ? 'Записать' : 'Проверить',
              )

        ],
      ),
      body: Column(
        children: [
          // Чипы показываем ТОЛЬКО в режиме потребности
          if (widget.mode == MassInputMode.need)
            Padding(
              padding: const EdgeInsets.only(left: 12.0, right: 12.0, top: 8.0, bottom: 8.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Добавить поля:', style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildFieldChip('norm', 'Норма'),
                        const SizedBox(width: 8),
                        _buildFieldChip('area', 'Площадь'),
                        const SizedBox(width: 8),
                        _buildFieldChip('qty', 'Кол-во'),
                        const SizedBox(width: 8),
                        _buildFieldChip('price', 'Цена'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          
          if (widget.mode == MassInputMode.need) const Divider(height: 1),
          
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              itemCount: _items.length,
              itemBuilder: (context, index) {
                return _NeedItemCard(
                  key: ValueKey(_items[index]), 
                  item: _items[index],
                  myIndex: index,
                  activeFields: _activeFields,
                  allProducts: _allProducts,
                  isCatalogMode: _isCatalogMode,
                  canEditName: true, // Теперь редактирование разрешено везде (для relink — через «Сменить название»)
                  onRemove: () => _removeRow(index),  // всегда разрешить
                  autoFocus: _lastAddedIndex == index, 
                  existingNamesInList: _items.map((i) => i.rawName).toList(), 
                  mode: widget.mode,
                );
              },
            ),
          ),

          // Кнопку добавления скрываем для режима привязки
          if (widget.mode != MassInputMode.relink)
            Padding(
              padding: const EdgeInsets.only(left: 16.0, right: 16.0, top: 8.0, bottom: 8.0),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _addRow,
                  icon: const Icon(Icons.add),
                  label: Text(widget.mode == MassInputMode.need ? 'Добавить позицию' : 'Добавить еще'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFieldChip(String key, String label) {
    final isActive = _activeFields.contains(key);
    return FilterChip(
      label: Text(label),
      selected: isActive,
      onSelected: (_) => _toggleField(key),
      selectedColor: Colors.green.shade100,
      checkmarkColor: Colors.green.shade800,
    );
  }
}

// ==========================================
// КАРТОЧКА ВВОДА
// ==========================================
class _NeedItemCard extends StatefulWidget {
  final NeedItem item;
  final Set<String> activeFields;
  final List<Product> allProducts;
  final bool isCatalogMode;
  final bool canEditName;
  final VoidCallback? onRemove;
  final bool autoFocus; 
  final List<String> existingNamesInList;
  final int myIndex; 
  final MassInputMode mode;

  const _NeedItemCard({
    required super.key,
    required this.item,
    required this.activeFields,
    required this.allProducts,
    required this.isCatalogMode,
    required this.canEditName,
    this.onRemove,
    this.autoFocus = false, 
    required this.existingNamesInList, 
    required this.myIndex,
    required this.mode,
  });

  @override
  State<_NeedItemCard> createState() => _NeedItemCardState();
}

class _NeedItemCardState extends State<_NeedItemCard> {
  late TextEditingController _nameCtrl;
  late TextEditingController _normCtrl;
  late TextEditingController _areaCtrl;
  late TextEditingController _qtyCtrl;
  late TextEditingController _priceCtrl;
  
  List<Product> _suggestions = [];

  final FocusNode _priceFocus = FocusNode();

  /// Возвращает 1-based номер другой позиции с тем же именем, или null.
  int? get _duplicateRowNumber {
    final myName = widget.item.rawName.trim().toLowerCase();
    if (myName.isEmpty) return null;
    for (int i = 0; i < widget.existingNamesInList.length; i++) {
      if (i == widget.myIndex) continue;
      if (widget.existingNamesInList[i].trim().toLowerCase() == myName) {
        return i + 1; // 1-based для пользователя
      }
    }
    return null;
  }

  /// Возвращает true, если такое же имя уже есть в другой позиции
  bool get _isDuplicateInList {
    final myName = widget.item.rawName.trim().toLowerCase();
    if (myName.isEmpty) return false;
    return widget.existingNamesInList
            .where((n) => n.trim().toLowerCase() == myName)
            .length >
        1;
  }

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.item.rawName);
    _normCtrl = TextEditingController(text: widget.item.rate?.toString().replaceAll('.', ',') ?? '');
    _areaCtrl = TextEditingController(text: widget.item.area?.toString().replaceAll('.', ',') ?? '');
    _qtyCtrl = TextEditingController(text: widget.item.quantity?.toString().replaceAll('.', ',') ?? '');
    
    _priceCtrl = TextEditingController(text: widget.item.price?.toString().replaceAll('.', ',') ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _normCtrl.dispose();
    _areaCtrl.dispose();
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    _priceFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _NeedItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Синхронизация цены: сравниваем ТЕКСТ в контроллере с новым значением.
    // И не трогаем, если пользователь сам сейчас печатает (есть фокус).
    final newPriceText = widget.item.price?.toStringAsFixed(2).replaceAll('.', ',') ?? '';
    if (_priceCtrl.text != newPriceText && !_priceFocus.hasFocus) {
      _priceCtrl.text = newPriceText;
    }
  }

  void _onNameChanged(String query) {
    // Fallback: пустое поле = «не менять имя»
    widget.item.rawName = query.trim().isEmpty
    ? widget.item.oldRawName
    : query;

    // Re-check existence in catalog (только для relink)
    if (widget.mode == MassInputMode.relink) {
      final existing = widget.allProducts.where(
        (p) => p.name.trim().toLowerCase() == widget.item.rawName.trim().toLowerCase()
      ).firstOrNull;
      widget.item.matchedProduct = existing;
      if (existing != null) {
        widget.item.type = existing.category;
      }
    }

    if (widget.isCatalogMode || query.trim().isEmpty) {
      setState(() => _suggestions = []);
      return;
    }
    final q = query.toLowerCase();
    final usedElsewhere = widget.existingNamesInList
        .where((n) => n.trim().toLowerCase() != query.trim().toLowerCase())
        .map((n) => n.trim().toLowerCase())
        .toSet();

    setState(() {
      _suggestions = widget.allProducts
          .where((p) =>
              p.name.toLowerCase().contains(q) &&
              !usedElsewhere.contains(p.name.toLowerCase().trim()))
          .take(5)
          .toList();
    });
  }

  void _selectSuggestion(Product p) {
    _nameCtrl.text = p.name;
    widget.item.rawName = p.name;
    widget.item.matchedProduct = p; 
    setState(() => _suggestions = []);
  }

  Widget _buildRelinkRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              '$label:',
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    
  }

  Widget _buildRelinkNameField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Текущее имя (read-only) — крупно
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            children: [
              Icon(Icons.inventory_2_outlined, size: 16, color: Colors.grey.shade600),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.item.oldRawName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
              ),
            ],
          ),
        ),
        // Новое имя (опционально)
        TextField(
          controller: _nameCtrl,
          decoration: InputDecoration(
            labelText: 'Сменить название (необязательно)',
            hintText: 'Оставьте пустым, чтобы сохранить текущее',
            isDense: true,
            border: const OutlineInputBorder(),
            suffixIcon: _nameCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    tooltip: 'Сбросить',
                    onPressed: () {
                      _nameCtrl.clear();
                      _onNameChanged('');
                      setState(() {});
                    },
                  )
                : null,
          ),
          onChanged: (v) {
            _onNameChanged(v);
            setState(() {}); // для обновления кнопки-очистки
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dupRow = _duplicateRowNumber; // <-- ЛОКАЛЬНАЯ переменная
    // final isDup = _isDuplicateInList;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: _isDuplicateInList
            ? BorderSide(color: Colors.orange, width: 2)
            : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 12.0, right: 12.0, top: 8.0, bottom: 8.0),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: widget.mode == MassInputMode.relink
                      ? _buildRelinkNameField()
                      : TextField(
                          controller: _nameCtrl,
                          autofocus: widget.autoFocus,
                          enabled: widget.canEditName,
                          decoration: InputDecoration(
                            labelText: dupRow != null
                                ? '⚠ Уже есть в списке (строка $dupRow)'
                                : 'Наименование',
                            labelStyle: dupRow != null ? const TextStyle(color: Colors.orange) : null,
                            enabledBorder: dupRow != null
                                ? const OutlineInputBorder(borderSide: BorderSide(color: Colors.orange))
                                : null,
                            focusedBorder: dupRow != null
                                ? const OutlineInputBorder(borderSide: BorderSide(color: Colors.orange, width: 2))
                                : null,
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: _onNameChanged,
                        ),
                ),
                if (widget.onRemove != null)
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.red),
                    onPressed: widget.onRemove,
                  ),
              ],
            ),
            
            if (_suggestions.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 8),
                height: 40,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _suggestions.length,
                  itemBuilder: (ctx, i) {
                    final p = _suggestions[i];
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text(p.name),
                        onPressed: () => _selectSuggestion(p),
                      ),
                    );
                  },
                ),
              ),

                        // --- ПОЛЯ ДЛЯ КАТАЛОГА ---
            if (widget.isCatalogMode && widget.mode == MassInputMode.relink) ...[
              // === РЕЖИМ ПРИВЯЗКИ ===
              const SizedBox(height: 8),
              if (widget.item.matchedProduct != null) ...[
                // Существующий в каталоге — вертикальный блок
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: const [
                          Icon(Icons.check_circle, color: Colors.green, size: 22),
                          SizedBox(width: 8),
                          Text(
                            'Уже в каталоге',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.green,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _buildRelinkRow('Тип', widget.item.matchedProduct!.category),
                      if (widget.item.matchedProduct!.price != null)
                        _buildRelinkRow(
                          'Цена в каталоге',
                          '${widget.item.matchedProduct!.price!.toStringAsFixed(2)} ₽',
                        ),
                      if (widget.item.price != null)
                        _buildRelinkRow(
                          'Цена в заказах',
                          '${widget.item.price!.toStringAsFixed(2)} ₽',
                        ),
                      if (widget.item.matchedProduct!.manufacturer != null &&
                          widget.item.matchedProduct!.manufacturer!.isNotEmpty)
                        _buildRelinkRow('Производитель', widget.item.matchedProduct!.manufacturer!),
                    ],
                  ),
                ),
              ] else ...[
                // Новый препарат — зелёный блок
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.fiber_new, color: Colors.green, size: 20),
                          SizedBox(width: 8),
                          Text('Новый препарат', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: widget.item.type ?? 'Фунгицид',
                        decoration: const InputDecoration(
                          labelText: 'Тип препарата (обяз.)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: ['Гербицид', 'Инсектицид', 'Фунгицид', 'Протравитель', 'Десикант', 'Спецпрепарат', 'Микроудобрение', 'Другое','Родентицид', 'Фумигант', 'Феромон', 'Регулятор роста растений']
                            .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                            .toList(),
                        onChanged: (v) => setState(() => widget.item.type = v),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _priceCtrl,
                        focusNode: _priceFocus, // <-- ДОБАВЛЕНО
                        decoration: const InputDecoration(
                          labelText: 'Цена, руб.',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (v) => widget.item.price = double.tryParse(v.replaceAll(',', '.')),
                      ),
                    ],
                  ),
                ),
              ],
            ]
            else if (widget.isCatalogMode) ...[
              // === РЕЖИМ СОЗДАНИЯ В КАТАЛОГЕ ===
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: widget.item.type ?? 'Фунгицид',
                decoration: const InputDecoration(
                  labelText: 'Тип препарата (обяз.)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: ['Гербицид', 'Инсектицид', 'Фунгицид', 'Протравитель', 'Десикант', 'Спецпрепарат', 'Микроудобрение', 'Другое']
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setState(() => widget.item.type = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _priceCtrl,
                focusNode: _priceFocus, // <-- ДОБАВЛЕНО
                decoration: const InputDecoration(
                  labelText: 'Цена, руб.',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (v) => widget.item.price = double.tryParse(v.replaceAll(',', '.')),
              ),
            ]
            else ...[
              // === РЕЖИМ ПОТРЕБНОСТИ ===
              if (widget.activeFields.isNotEmpty) ...[
                const SizedBox(height: 8),
                // РЯД 1: Цена и Норма
                if (widget.activeFields.contains('price') || widget.activeFields.contains('norm'))
                  Row(
                    children: [
                      if (widget.activeFields.contains('price'))
                        Expanded(
                          child: TextField(
                            key: const ValueKey('price_field'),
                            controller: _priceCtrl,
                            focusNode: _priceFocus,
                            decoration: const InputDecoration(labelText: 'Цена, ₽', isDense: true, border: OutlineInputBorder()),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (v) {
                              final price = v.trim().isEmpty ? null : double.tryParse(v.replaceAll(',', '.'));
                              widget.item.price = price;
                            },
                          ),
                        ),
                      if (widget.activeFields.contains('price') && widget.activeFields.contains('norm'))
                        const SizedBox(width: 8),
                      if (widget.activeFields.contains('norm'))
                        Expanded(
                          child: TextField(
                            key: const ValueKey('norm_field'),
                            controller: _normCtrl,
                            decoration: const InputDecoration(labelText: 'Норма', isDense: true, border: OutlineInputBorder()),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (v) => widget.item.rate = double.tryParse(v.replaceAll(',', '.')),
                          ),
                        ),
                    ],
                  ),
                
                // РЯД 2: Площадь и Кол-во
                if (widget.activeFields.contains('area') || widget.activeFields.contains('qty')) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (widget.activeFields.contains('area'))
                        Expanded(
                          child: TextField(
                            key: const ValueKey('area_field'),
                            controller: _areaCtrl,
                            decoration: const InputDecoration(labelText: 'Площадь (га)', isDense: true, border: OutlineInputBorder()),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (v) => widget.item.area = double.tryParse(v.replaceAll(',', '.')),
                          ),
                        ),
                      if (widget.activeFields.contains('area') && widget.activeFields.contains('qty'))
                        const SizedBox(width: 8),
                      if (widget.activeFields.contains('qty'))
                        Expanded(
                          child: TextField(
                            key: const ValueKey('qty_field'),
                            controller: _qtyCtrl,
                            decoration: const InputDecoration(labelText: 'Кол-во', isDense: true, border: OutlineInputBorder()),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (v) => widget.item.quantity = double.tryParse(v.replaceAll(',', '.')),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ],

            ],
        ),
      ),
    
    );
  }
}