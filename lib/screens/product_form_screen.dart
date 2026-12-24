// lib/screens/product_form_screen.dart
import 'package:flutter/material.dart';
import '../database/database_helper.dart';
import '../models/product.dart';
import '../utils/data_normalizer.dart';
import '../utils/app_logger.dart';
import '../constants/units.dart';
import '../utils/money.dart';

class ProductFormScreen extends StatefulWidget {
  final Product? product; // Если null - создание, иначе - редактирование

  const ProductFormScreen({super.key, this.product});

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final FocusNode _nameFocus = FocusNode();
  Set<String> _existingNameKeys = {};
  String? _nameError;

  late TextEditingController _nameCtrl;
  late TextEditingController _manufacturerCtrl;
  late TextEditingController _priceCtrl;
  late TextEditingController _descriptionCtrl;
  
  // Поля с единицами
  late TextEditingController _packageValueCtrl;
  String _packageUnit = 'л';
  
  late TextEditingController _rateValueCtrl;
  String? _rateUnit;

  String _selectedCategory = 'Гербициды';
  
  // Списки для составных полей
  List<Map<String, String>> _compositionList = [];
  List<String> _culturesList = [];
  List<String> _diseasesList = [];

  final List<String> _categories = [
    'Гербицид', 'Инсектицид', 'Фунгицид', 'Протравитель',
    'Десикант', 'Спецпрепарат', 'Родентицид', 'Фумигант',
    'Микроудобрение', 'Другое', 'Феромон', 'Регулятор роста растений'
  ];

  final List<String> _packageUnits = UnitConstants.packageUnits;
  final List<String> _rateUnits = UnitConstants.rateUnits;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameFocus.addListener(_onNameFocusChanged);
    _loadExistingNameKeys();
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _manufacturerCtrl = TextEditingController(text: p?.manufacturer ?? '');
    _priceCtrl = TextEditingController(text: Money.formatCents(p?.priceCents));
    _descriptionCtrl = TextEditingController(text: p?.description ?? '');
    
    // Парсим упаковку (например, "10 л")
    _packageValueCtrl = TextEditingController();
    if (p?.package != null) {
      final match = RegExp(r'^([\d.,]+)\s*([а-яёa-z.]+)', caseSensitive: false)
          .firstMatch(p!.package!);
      if (match != null) {
        _packageValueCtrl.text = match.group(1)!;
        final unit = match.group(2)!.toLowerCase();
        if (_packageUnits.contains(unit)) _packageUnit = unit;
      } else {
        _packageValueCtrl.text = p.package!;
      }
    }

    
      // Парсим норму расхода. consumptionRate уже без единицы (после fromMap),
    // единица — в отдельном поле rateUnit.
    _rateValueCtrl = TextEditingController();
    if (p?.consumptionRate != null && p!.consumptionRate!.isNotEmpty) {
      _rateValueCtrl.text = DataNormalizer.stripUnitsFromRate(p.consumptionRate) ?? '';
    }
    // Единица: приоритет у сохранённого p.rateUnit, иначе пытаемся извлечь из legacy consumptionRate
    if (p?.rateUnit != null && _rateUnits.contains(p!.rateUnit)) {
      _rateUnit = p.rateUnit;
    } else if (p?.consumptionRate != null) {
      final extracted = DataNormalizer.extractRateUnit(p!.consumptionRate);
      if (extracted != null && _rateUnits.contains(extracted)) {
        _rateUnit = extracted;
      } else {
        _rateUnit = null;
      }
    } else {
      _rateUnit = null;
    }

    if (p?.category != null && _categories.contains(p!.category)) {
      _selectedCategory = p.category;
    }

    _compositionList = DataNormalizer.parseComposition(p?.composition);
    
    if (p?.cultures != null) {
      _culturesList = List<String>.from(p!.cultures);
    }
    if (p?.diseases != null) {
      _diseasesList = List<String>.from(p!.diseases);
    }
  }

  @override
  void dispose() {
    _nameFocus.removeListener(_onNameFocusChanged);
    _nameFocus.dispose();
    _nameCtrl.dispose();
    _manufacturerCtrl.dispose();
    _priceCtrl.dispose();
    _descriptionCtrl.dispose();
    _packageValueCtrl.dispose();
    _rateValueCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExistingNameKeys() async {
    try {
      final products = await DatabaseHelper.instance.getAllProducts();
      final keys = <String>{};
      for (final p in products) {
        if (p.id != widget.product?.id) {
          keys.add(DataNormalizer.normalizeProductNameKey(p.name));
        }
      }
      if (mounted) setState(() => _existingNameKeys = keys);
    } catch (e, st) {
      AppLogger().e('Не удалось загрузить имена каталога', error: e, stackTrace: st);
    }
  }

  void _onNameFocusChanged() {
    if (!_nameFocus.hasFocus) {
      _normalizeNameField();
    }
  }

  void _normalizeNameField() {
    final normalized = DataNormalizer.normalizeProductNameDisplay(_nameCtrl.text);
    if (normalized != _nameCtrl.text) {
      _nameCtrl.text = normalized;
      _nameCtrl.selection = TextSelection.collapsed(offset: normalized.length);
    }
    _checkNameDuplicate();
  }

  String? _duplicateMessageFor(String rawName) {
    final key = DataNormalizer.normalizeProductNameKey(rawName);
    if (key.isEmpty) return null;
    if (_existingNameKeys.contains(key)) {
      return 'Препарат с таким именем уже есть в каталоге';
    }
    return null;
  }

  void _checkNameDuplicate() {
    final err = _duplicateMessageFor(_nameCtrl.text);
    if (err != _nameError) {
      setState(() => _nameError = err);
    }
  }

  Future<void> _save() async {
    if (!mounted) return;

    // Мягкая проверка формы
    if (_formKey.currentState != null) {
      if (!_formKey.currentState!.validate()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Заполните обязательные поля'), backgroundColor: Colors.orange),
        );
        return;
      }
    } else {
      // Если форма не успела инициализироваться, проверяем хотя бы Название вручную
      debugPrint('[_save] WARNING: _formKey.currentState is null');
      if (_nameCtrl.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Введите название препарата'), backgroundColor: Colors.orange),
        );
        return;
      }
    }

    final displayName = DataNormalizer.normalizeProductNameDisplay(_nameCtrl.text);
    final dupErr = _duplicateMessageFor(displayName);
    if (dupErr != null) {
      setState(() => _nameError = dupErr);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(dupErr), backgroundColor: Colors.red),
      );
      return;
    }

    final compositionStr = DataNormalizer.normalizeComposition(_compositionList);
    final packageStr = '${_packageValueCtrl.text.trim()} $_packageUnit'.trim();
    final rateValue = DataNormalizer.stripUnitsFromRate(_rateValueCtrl.text);

    final product = Product(
      id: widget.product?.id,
      name: displayName,
      formulationType: DataNormalizer.inferFormulationOrState(
        name: _nameCtrl.text.trim(),
        composition: compositionStr.isEmpty ? null : compositionStr,
        rateUnit: _rateValueCtrl.text.trim().isEmpty ? null : _rateUnit,
      ),
      category: _selectedCategory,
      composition: compositionStr.isEmpty ? null : compositionStr,
      manufacturer: _manufacturerCtrl.text.trim().isEmpty
          ? null
          : _manufacturerCtrl.text.trim(),
      package: _packageValueCtrl.text.trim().isEmpty ? null : packageStr,
      consumptionRate: rateValue,
      rateUnit: rateValue == null ? null : _rateUnit,
      priceCents: Money.parseCents(_priceCtrl.text),
      description:
          _descriptionCtrl.text.trim().isEmpty ? null : _descriptionCtrl.text.trim(),
      cultures: _culturesList,
      diseases: _diseasesList,
    );

    debugPrint('[_save] calling DB. isNew=${widget.product == null}');

    try {
      if (widget.product?.id == null) {
        final newId = await DatabaseHelper.instance.insertProduct(product);
        if (mounted) Navigator.pop(context, newId); // <-- Возвращаем ID
      } else {
        await DatabaseHelper.instance.updateProduct(product);
        if (mounted) Navigator.pop(context, product.id); // <-- Возвращаем существующий ID
      }
    } catch (e, st) {
      final msg = e.toString();
      if (msg.contains('UNIQUE constraint') && msg.contains('products.name')) {
        final dup = 'Препарат с таким именем уже есть в каталоге';
        if (mounted) {
          setState(() => _nameError = dup);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(dup), backgroundColor: Colors.red),
          );
        }
        return;
      }
      AppLogger().e('Ошибка сохранения препарата "${product.name}"', error: e, stackTrace: st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка сохранения: $e')),
        );
      }
    }

  }

  String? _nameHelperText() {
    final name = _nameCtrl.text;
    if (name.trim().isEmpty) return null;
    final form = DataNormalizer.inferFormulationType(name);
    if (form != null) return 'Распознана ПФ: $form';
    final state = DataNormalizer.inferAggregateStateFromComposition(
        _compositionList.isNotEmpty
            ? DataNormalizer.normalizeComposition(_compositionList)
            : null);
    if (state != null) return 'По составу определён: ${_stateLabel(state)}';
    final fromUnits = DataNormalizer.inferAggregateStateFromUnits(_rateUnit);
    if (fromUnits != null) return 'По единицам определён: ${_stateLabel(fromUnits)}';
    return null;
  }

String _stateLabel(String state) {
  switch (state) {
    case 'LIQUID': return 'жидкий препарат';
    case 'SOLID': return 'твёрдый препарат';
    case 'TABLET': return 'таблетки';
    default: return state;
  }
}

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.product?.id == null ? 'Новый препарат' : 'Редактирование'),
        actions: [
          IconButton(icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: Form( 
        key: _formKey, 
        child: SafeArea(
          child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _nameCtrl,
              focusNode: _nameFocus,
              decoration: InputDecoration(
                labelText: 'Название *',
                helperText: _nameHelperText(),
                errorText: _nameError,
                border: const OutlineInputBorder(),
              ),
              validator: (v) => v == null || v.trim().isEmpty ? 'Обязательное поле' : null,
              onChanged: (_) {
                _checkNameDuplicate();
                setState(() {});
              },
            ),
            const SizedBox(height: 16),
            
            DropdownButtonFormField<String>(
              initialValue: _selectedCategory,
              decoration: const InputDecoration(labelText: 'Категория *', border: OutlineInputBorder()),
              items: _categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
              onChanged: (v) => setState(() => _selectedCategory = v!),
            ),
            const SizedBox(height: 16),

            TextFormField(
              controller: _manufacturerCtrl,
              decoration: const InputDecoration(labelText: 'Производитель', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),

            // Упаковка (Число + Единица)
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _packageValueCtrl,
                    decoration: const InputDecoration(labelText: 'Упаковка', border: OutlineInputBorder()),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 1,
                  child: DropdownButtonFormField<String>(
                    initialValue: _packageUnit,
                    decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 8)),
                    items: _packageUnits.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
                    onChanged: (v) => setState(() => _packageUnit = v!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Норма расхода (Число + Единица)
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _rateValueCtrl,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return null; // поле необязательное
                      final cleaned = DataNormalizer.stripUnitsFromRate(v);
                      if (cleaned == null || !DataNormalizer.isValidRateString(cleaned)) {
                        return 'Норма должна быть числом или диапазоном';
                      }
                      return null;
                    },
                    decoration: const InputDecoration(labelText: 'Норма расхода', border: OutlineInputBorder(), hintText: '0,5-1,0'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 1,
                  child: DropdownButtonFormField<String?>(
                    initialValue: _rateUnit,
                    decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 8)),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('—')),
                      ..._rateUnits.map((u) => DropdownMenuItem<String?>(value: u, child: Text(u))),
                    ],
                    onChanged: (v) => setState(() => _rateUnit = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            TextFormField(
              controller: _priceCtrl,
              decoration: const InputDecoration(labelText: 'Цена, руб.', border: OutlineInputBorder()),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 16),

            TextFormField(
              controller: _descriptionCtrl,
              decoration: const InputDecoration(labelText: 'Описание', border: OutlineInputBorder()),
              maxLines: 3,
            ),
            const SizedBox(height: 16),

            // Кнопки открытия модальных окон
            _buildModalButton(
              label: 'Состав (${_compositionList.length})',
              icon: Icons.science,
              onTap: () async {
                final res = await _showCompositionDialog(context, _compositionList);
                if (res != null) setState(() => _compositionList = res);
              },
            ),
            const SizedBox(height: 8),
            _buildModalButton(
              label: 'Культуры (${_culturesList.length})',
              icon: Icons.grass,
              onTap: () async {
                final res = await _showTagsDialog(context, _culturesList, isCulture: true);
                if (res != null) setState(() => _culturesList = res);
              },
            ),
            const SizedBox(height: 8),
            _buildModalButton(
              label: 'Болезни (${_diseasesList.length})',
              icon: Icons.bug_report,
              onTap: () async {
                final res = await _showTagsDialog(context, _diseasesList, isCulture: false);
                if (res != null) setState(() => _diseasesList = res);
              },
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildModalButton({required String label, required IconData icon, required VoidCallback onTap}) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.centerLeft,
      ),
    );
  }

  // ==========================================
  // ДИАЛОГ 1: СОСТАВ
  // ==========================================
  Future<List<Map<String, String>>?> _showCompositionDialog(BuildContext context, List<Map<String, String>> current) async {
    final List<Map<String, String>> tempList = current.map((e) => Map<String, String>.from(e)).toList();
    
    return showDialog<List<Map<String, String>>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          return AlertDialog(
            title: const Text('Состав препарата'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: tempList.length,
                itemBuilder: (ctx, i) {
                  final item = tempList[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Column(
                        children: [
                          // 1-я строка: Вещество и кнопка удаления
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TextFormField(
                                  initialValue: item['substance'],
                                  decoration: const InputDecoration(
                                    labelText: 'Действующее вещество',
                                    isDense: true,
                                  ),
                                  onChanged: (v) => item['substance'] = v,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.remove_circle, color: Colors.red),
                                onPressed: () => setState(() => tempList.removeAt(i)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          // 2-я строка: Количество и Единица
                          Row(
                            children: [
                              Expanded(
                                flex: 1,
                                child: TextFormField(
                                  initialValue: item['qty'],
                                  decoration: const InputDecoration(
                                    labelText: 'Кол-во',
                                    isDense: true,
                                  ),
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  onChanged: (v) => item['qty'] = v,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 1,
                                child: TextFormField(
                                  initialValue: item['unit'],
                                  decoration: const InputDecoration(
                                    labelText: 'Ед. изм.',
                                    hintText: 'г/л, г/кг...',
                                    isDense: true,
                                  ),
                                  onChanged: (v) => item['unit'] = v,
                                ),
                              ),
                              const SizedBox(width: 48), // Отступ, чтобы выровнять с верхней строкой
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => setState(() {
                  tempList.add({'substance': '', 'qty': '', 'unit': 'г/л'}); // Дефолтная единица
                }),
                child: const Text('+ Добавить строку'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, tempList),
                child: const Text('Сохранить'),
              ),
            ],
          );
        },
      ),
    );
  }

  // ==========================================
  // ДИАЛОГ 2: ТЕГИ (Культуры и Болезни) с автодополнением
  // ==========================================
  Future<List<String>?> _showTagsDialog(
    BuildContext context,
    List<String> current, {
    required bool isCulture,
  }) async {
    final List<String> tempList = List.from(current);
    final TextEditingController inputCtrl = TextEditingController();

    // Загружаем справочники ОДИН РАЗ до показа диалога.
    final dbData = await DatabaseHelper.instance.getUniqueCulturesAndDiseases();
    final knownCultures = dbData['cultures'] ?? [];
    final knownDiseases = dbData['diseases'] ?? [];
    final suggestions = isCulture ? knownCultures : knownDiseases;

    if (!context.mounted) return null;

    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          String? feedback;   // текст-подсказка под полем ввода

          void addTag() {
            final text = inputCtrl.text.trim();
            if (text.isEmpty) {
              setState(() => feedback = 'Введите название');
              return;
            }

            final norm = DataNormalizer.normalizeCategoryNameSync(
              text,
              isCulture: isCulture,
              knownCultures: knownCultures,
              knownDiseases: knownDiseases,
            );

            if (norm.isEmpty) {
              setState(() =>
                  feedback = '«$text» не распознано как '
                      '${isCulture ? "культура" : "болезнь"}');
              return;
            }
            if (tempList.contains(norm)) {
              setState(() => feedback = '«$norm» уже есть в списке');
              return;
            }

            setState(() {
              tempList.add(norm);
              feedback = null;
            });
            inputCtrl.clear();
          }

          return AlertDialog(
            title: Text(isCulture ? 'Культуры' : 'Болезни'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: inputCtrl,
                          decoration: const InputDecoration(
                            hintText: 'Введите название...',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => addTag(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        icon: const Icon(Icons.add),
                        onPressed: addTag,
                      ),
                    ],
                  ),
                  if (feedback != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        feedback!,
                        style: const TextStyle(
                          color: Colors.orange,
                          fontSize: 12,
                        ),
                      ),
                    ),

                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Подсказки из базы:',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 36,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: suggestions.length,
                        itemBuilder: (_, i) {
                          final s = suggestions[i];
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ActionChip(
                              label: Text(s, style: const TextStyle(fontSize: 12)),
                              onPressed: () {
                                inputCtrl.text = s;
                                addTag();
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 8),
                  const Text('Добавленные:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),

                  if (tempList.isEmpty)
                    const Text('Пока ничего не добавлено',
                        style: TextStyle(color: Colors.grey))
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: tempList
                          .map((tag) => Chip(
                                label: Text(tag),
                                onDeleted: () =>
                                    setState(() => tempList.remove(tag)),
                              ))
                          .toList(),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, tempList),
                child: const Text('Готово'),
              ),
            ],
          );
        },
      ),
    );
  }

}