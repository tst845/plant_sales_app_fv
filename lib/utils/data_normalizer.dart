// lib/utils/data_normalizer.dart
import '../database/database_helper.dart';
import '../constants/units.dart';

class DataNormalizer {
   
  static const Map<String, String> _typeRoots = {
    'герб': 'Гербицид',
    'инсек': 'Инсектицид',
    'фунг': 'Фунгицид',
    'протр': 'Протравитель',
    'десик': 'Десикант',
    'спец': 'Спецпрепарат',
    'роден': 'Родентицид',
    'фумиг': 'Фумигант',
    'микроуд': 'Микроудобрение',
    'фером': 'Феромон',                 // <-- НОВОЕ
    'регулятор': 'Регулятор роста растений', // <-- НОВОЕ
  };

  /// Умное распознавание типа препарата из строки-разделителя
  static String normalizeProductType(String input) {
    final word = input.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]'), '');
    if (word.isEmpty) return 'Другое';

    // Ищем совпадения по корням (гербециды -> герб -> Гербицид)
    for (var entry in _typeRoots.entries) {
      if (word.contains(entry.key)) {
        return entry.value;
      }
    }
    return 'Другое';
  }
  /// Сравнивает два типа с учётом числа, склонений и регистра.
  static bool typesEqual(String a, String b) {
    final normA = normalizeProductType(a);
    final normB = normalizeProductType(b);
    if (normA != 'Другое' && normB != 'Другое') return normA == normB;
    // Fallback для нестандартных типов
    return a.trim().toLowerCase() == b.trim().toLowerCase();
  }
  // Словарь базовых синонимов (для культур и болезней)
  static const Map<String, String> _synonyms = {
    // Культуры
    'ябл': 'Яблоня',
    'груш': 'Груша',
    'вишн': 'Вишня',
    'череш': 'Черешня',
    'пшен': 'Пшеница',
    'ячмен': 'Ячмень',
    'кукуруз': 'Кукуруза',
    'свекл': 'Свекла',
    'картоф': 'Картофель',
    'томат': 'Томаты',
    'огурц': 'Огурцы',
    'виноград': 'Виноград',
    'апельсин': 'Апельсин',
    'мандарин': 'Мандарин',
    'лимон': 'Лимон',
    // Болезни
    'парш': 'Парша',
    'мучнист': 'Мучнистая роса',
    'фитофтор': 'Фитофтороз',
    'монилиоз': 'Монилиоз',
    'альтернариоз': 'Альтернариоз',
    'фузариоз': 'Фузариоз',
    'колорад': 'Колорадский жук',
    'тля': 'Тля',
    'тли': 'Тля',
    'клещ': 'Клещ',
  };

  static const List<String> _blackList = [
    '4-д', '2м-4х', 'мцпа'
  ];

  /// Приводит первую букву к верхнему регистру, а остальные к нижнему.
  static String capitalize(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return '';
    return trimmed[0].toUpperCase() + trimmed.substring(1).toLowerCase();
  }

  /// СИНХРОННАЯ версия нормализации для батч-обработки.
  /// Списки knownCultures и knownDiseases должны быть получены из БД ЗАРАНЕЕ.
  static String normalizeCategoryNameSync(
    String input, {
    required bool isCulture,
    required List<String> knownCultures,
    required List<String> knownDiseases,
  }) {
    String word = input.trim();
    if (word.isEmpty) return '';

    // 1. Отрезаем всё в скобках
    word = word.split('(').first.trim();
    if (word.isEmpty) return '';

    final lowerWord = word.toLowerCase();

    // 2. Черный список
    for (final badWord in _blackList) {
      if (lowerWord.contains(badWord)) return '';
    }

    // 3. Жесткий словарь синонимов
    for (final entry in _synonyms.entries) {
      if (lowerWord.contains(entry.key)) {
        return entry.value;
      }
    }

    // 4. Поиск по уже существующим в БД (в памяти, без запросов!)
    final dbList = isCulture ? knownCultures : knownDiseases;
    for (final dbWord in dbList) {
      final dbLower = dbWord.toLowerCase();

      // Точное совпадение (регистр не важен)
      if (dbLower == lowerWord) return dbWord;

      // Совпадение с учётом склонений: различие только в 1–2 последних символах
      // (Пшеница / Пшеницы / Пшеницу; Тля / Тли)
      if (lowerWord.length >= 4 && dbLower.length >= 4) {
        final rootInput = lowerWord.substring(0, lowerWord.length - 2);
        final rootDb = dbLower.substring(0, dbLower.length - 2);
        if (rootInput == rootDb) return dbWord;
      }
    }

    // 5. Новое слово
    return word[0].toUpperCase() + word.substring(1).toLowerCase();
  }

  /// АСИНХРОННАЯ обертка для одиночного вызова (сама запрашивает списки из БД)
  static Future<String> normalizeCategoryName(String input, {required bool isCulture}) async {
    final data = await DatabaseHelper.instance.getUniqueCulturesAndDiseases();
    return normalizeCategoryNameSync(
      input,
      isCulture: isCulture,
      knownCultures: data['cultures'] ?? [],
      knownDiseases: data['diseases'] ?? [],
    );
  }

  /// Убирает единицы измерения из строки нормы расхода,
  /// оставляя только число или диапазон.
  ///
  /// Заменяет длинные тире на дефис, удаляет всё, кроме
  /// цифр, точек, запятых и дефиса, схлопывает пробелы.
  ///
  /// Примеры:
  ///   "1,0-1,5 л/га"  → "1,0-1,5"
  ///   "0.5 кг/га"     → "0.5"
  ///   "200г"          → "200"
  ///   "0,5–1,0"       → "0,5-1,0"   (en dash → дефис)
  ///   "0,5—1,0 л/т"   → "0,5-1,0"   (em dash → дефис)
  ///   null / ""       → null
  static String? stripUnitsFromRate(String? rate) {
    if (rate == null || rate.trim().isEmpty) return null;
    final cleaned = rate
        .replaceAll('–', '-')   // en dash
        .replaceAll('—', '-')   // em dash
        .replaceAll(RegExp(r'[^\d.,\-]'), '')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }
  /// Является ли строка нормы валидной: число или диапазон вида "0.5" / "0,5-1,0".
  static bool isValidRateString(String? rate) {
    if (rate == null || rate.trim().isEmpty) return false;
    return RegExp(r'^\d+([.,]\d+)?(-\d+([.,]\d+)?)?$').hasMatch(rate.trim());
  }

  /// Является ли единица нормы известной приложению полной единицей ("л/га", "мл/м²").
  static bool isValidRateUnit(String? unit) {
    if (unit == null || unit.isEmpty) return false;
    if (UnitConstants.rateUnits.contains(unit)) return true;
    return UnitConstants.nonStandardUnits.contains(unit.toLowerCase());
  }
  /// Является ли единица состава допустимой. Пустая — допустима (нестандартные случаи вроде бактерий).
  static bool isValidIngredientUnit(String? unit) {
    if (unit == null || unit.isEmpty) return true;
    return UnitConstants.ingredientUnits.contains(unit.toLowerCase());
  }

  /// Есть ли в строке хотя бы одна буква (кириллица/латиница).
  static bool hasLetters(String? s) {
    if (s == null || s.isEmpty) return false;
    return RegExp(r'[а-яёa-z]', caseSensitive: false).hasMatch(s);
  }

  /// Очистка нормы с валидацией: вернёт число/диапазон или null,
  /// если после удаления единиц осталась невалидная строка ("0,3-0,50,5").
  static String? sanitizeRate(String? raw) {
    final cleaned = stripUnitsFromRate(raw);
    if (cleaned == null) return null;
    return isValidRateString(cleaned) ? cleaned : null;
  }
  
  /// Нормализация состава (без изменений)
  static String normalizeComposition(List<Map<String, String>> items) {
    final validItems = items.where((i) {
      final substance = i['substance']?.trim() ?? '';
      final qty = i['qty']?.trim() ?? '';
      return substance.isNotEmpty && qty.isNotEmpty;
    }).toList();

    return validItems.map((i) {
      final substance = i['substance']!.trim();
      final qty = i['qty']!.trim().replaceAll('.', ',');
      final unit = i['unit']?.trim() ?? '';
      return '$substance $qty $unit'.trim();
    }).join('; ');
  }

  /// Парсинг строки состава (без изменений)
    // 1. Словарь для замены похожих кириллических символов на латиницу (для хим. формул)
  static const Map<String, String> _cyrillicToLatin = {
    'А': 'A', 'В': 'B', 'С': 'C', 'Е': 'E', 'Н': 'H', 'К': 'K', 'М': 'M', 
    'О': 'O', 'Р': 'P', 'Т': 'T', 'Х': 'X', 'а': 'a', 'с': 'c', 'е': 'e', 
    'о': 'o', 'р': 'p', 'х': 'x'
  };

  /// Очищает название ДВ: заменяет кириллицу на латиницу (если это формула),
  /// делает первую букву заглавной.
  static String cleanActiveIngredient(String raw) {
    String cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.isEmpty) return cleaned;

    // Если строка короткая и без пробелов (похожа на формулу типа CaO, N, P2O5)
    final looksLikeFormula = cleaned.length <= 5 
        && !cleaned.contains(' ')
        && cleaned.split('').every((c) => 
            RegExp(r'[A-Za-z0-9]').hasMatch(c) || _cyrillicToLatin.containsKey(c));

    if (looksLikeFormula) {
      final buffer = StringBuffer();
      for (int i = 0; i < cleaned.length; i++) {
        buffer.write(_cyrillicToLatin[cleaned[i]] ?? cleaned[i]);
      }
      cleaned = buffer.toString();
    }
    
    // Если начинается с цифры — оставляем как есть (1-Тетрадеканол, 2,4-Д)
    // Иначе — заглавная первая буква, остальное в нижнем регистре
    if (cleaned.isNotEmpty && !RegExp(r'^[0-9]').hasMatch(cleaned)) {
      cleaned = cleaned[0].toUpperCase() + cleaned.substring(1).toLowerCase();
    }
    
    return cleaned;
  }

  /// Расстояние Левенштейна для поиска опечаток
  static int _levenshtein(String a, String b) {
    a = a.toLowerCase();
    b = b.toLowerCase();
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    List<int> v0 = List<int>.generate(b.length + 1, (i) => i);
    List<int> v1 = List<int>.filled(b.length + 1, 0);

    for (int i = 0; i < a.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < b.length; j++) {
        int cost = (a[i] == b[j]) ? 0 : 1;
        v1[j + 1] = [v1[j] + 1, v0[j + 1] + 1, v0[j] + cost].reduce((x, y) => x < y ? x : y);
      }
      v0 = List.from(v1);
    }
    return v1[b.length];
  }

  /// Умная нормализация названия ДВ с учетом существующих в БД
  static String normalizeActiveIngredientName(String input, List<String> knownIngredients) {
    final cleaned = cleanActiveIngredient(input);
    if (cleaned.isEmpty) return '';

    // 1. Точное совпадение
    for (final known in knownIngredients) {
      if (known.toLowerCase() == cleaned.toLowerCase()) return known;
    }

    // 2. Если это короткая формула (<= 4 символов) - строгое совпадение, никаких опечаток
    if (cleaned.length <= 4) {
      return cleaned; // Не нашли точного - возвращаем как новое
    }

    // 3. Для длинных названий ищем с допуском (1 ошибка для <10 символов, 2 для >=10)
    final allowedDistance = cleaned.length < 10 ? 1 : 2;
    for (final known in knownIngredients) {
      if (_levenshtein(known, cleaned) <= allowedDistance) {
        return known;
      }
    }

    return cleaned;
  }

  /// Универсальный парсер состава
  static List<Map<String, String>> parseComposition(String? composition) {
    if (composition == null || composition.isEmpty) return [];
    
    final result = <Map<String, String>>[];
    
    // Готовим текст: убираем переносы строк, приводим к одному пробелу
    String text = composition.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

    // Ищем глобальную единицу измерения в конце, например "(%)"
    String globalUnit = '';
    final globalUnitMatch = RegExp(r'\(([^)]+)\)\s*$').firstMatch(text);
    if (globalUnitMatch != null) {
      final possibleUnit = globalUnitMatch.group(1)!.trim();
      if (['%', 'г/л', 'г/кг', 'мл/л'].contains(possibleUnit)) {
        globalUnit = possibleUnit;
        text = text.substring(0, globalUnitMatch.start).trim(); // Отрезаем "(%)"
      }
    }

    // Разбиваем по + или ; (запятые не трогаем, это десятичные дроби)
    final parts = text.split(RegExp(r'[+;]'));

    // Регулярка для поиска "Число Единица" (например: 62,5 г/л)
    final numberUnitRegex = RegExp(
      r'([\d.,]+)\s*('
      r'миллиграмм(?:ов|ами|ах|а)?(?![а-яёa-z])|'
      r'миллилитр(?:ов|ами|ах|а)?(?![а-яёa-z])|'
      r'килограмм(?:ов|ами|ах|а)?(?![а-яёa-z])|'
      r'грамм(?:ов|ами|ах|а)?(?![а-яёa-z])|'
      r'литр(?:ов|ами|ах|а)?(?![а-яёa-z])|'
      r'мг/л|мг/кг|мг/га|'
      r'гр?/л|гр?/кг|гр?/га|'
      r'кг/га|мл/л|мл/га|л/га|'
      r'кг(?![а-яёa-z])|'
      r'г(?![а-яёa-z/])|'
      r'мг(?![а-яёa-z/])|'
      r'мл(?![а-яёa-z/])|'
      r'л(?![а-яёa-z/])|'
      r'%'
      r')',
      caseSensitive: false,
    );
    // Регулярка для поиска в скобках (например: N (15,0 %) или N (15,0))
    final bracketRegex = RegExp(
      r'([A-Za-zА-Яа-яЁё0-9\-\s₀₁₂₃₄₅₆₇₈₉⁰¹²³⁴⁵⁶⁷⁸⁹]+)\s*\(\s*([\d.,]+)\s*([^)]*)\s*\)',
    );
    for (final part in parts) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;

      // Проверяем формат "Название (Число Единица)"
      final bracketMatch = bracketRegex.firstMatch(trimmed);
      if (bracketMatch != null) {
        final name = bracketMatch.group(1)!.trim();
        final cleanName = name.replaceAll(RegExp(r'\s*\(\s*\)\s*$'), '').trim();
        final qty = bracketMatch.group(2)!.replaceAll(',', '.');
        String unit = bracketMatch.group(3)!.trim();
        unit = normalizeUnit(unit);
        if (unit.isEmpty) unit = globalUnit;
        
        if (cleanName.isNotEmpty) {
          result.add({'substance': cleanName, 'qty': qty, 'unit': unit});
          continue;
        }
      }

      // Проверяем стандартный формат "Название Число Единица" или "Число Единица Название"
      final match = numberUnitRegex.firstMatch(trimmed);
      if (match != null) {
        final qty = match.group(1)!.replaceAll(',', '.');
        final unit = normalizeUnit(match.group(2)!);
        
        // Удаляем найденное число и единицу, чтобы получить название
        String substance = trimmed.replaceAll(match.group(0)!, '').trim();
        // Очищаем от лишних символов по краям (-, :, пробелы)
        substance = substance.replaceAll(RegExp(r'^[-+:\s]+|[-+:\s]+$'), '').trim();

        // Убираем хвостовые пустые скобки: "SO₃ ()" → "SO₃"
        substance = substance.replaceAll(RegExp(r'\s*\(\s*\)\s*$'), '').trim();

        if (substance.isEmpty) substance = 'Неизвестное вещество';

        result.add({'substance': substance, 'qty': qty, 'unit': unit});
      } else {
        // Если числа нет вообще (например, "Антидот")
        result.add({'substance': trimmed, 'qty': '', 'unit': ''});
      }
    }

    return result;
  }

  static String normalizeUnit(String raw) {
    final lower = raw.toLowerCase().trim();
    // Если есть слеш — обрабатываем только числитель
    if (lower.contains('/')) {
      final parts = lower.split('/');
      final numerator = parts[0].trim();
      final denominator = parts.sublist(1).join('/').trim();
      return '${_normalizeUnitSimple(numerator)}/$denominator';
    }
    return _normalizeUnitSimple(lower);
  }

  static String _normalizeUnitSimple(String lower) {
    for (final entry in UnitConstants.numeratorAliases.entries) {
      if (lower.startsWith(entry.key)) return entry.value;
    }
    return lower;
  }

  /// Делит строку по запятым, игнорируя запятые внутри скобок.
  /// Незакрытые скобки не считаются «открывающими» — запятые после них
  /// снова становятся разделителями.
  static List<String> splitRespectingBrackets(String input) {
    final result = <String>[];
    final buffer = StringBuffer();
    int depth = 0;

    for (int i = 0; i < input.length; i++) {
      final ch = input[i];

      if (ch == '(') {
        // Проверяем, есть ли закрывающая скобка впереди
        final closeIdx = input.indexOf(')', i + 1);
        if (closeIdx != -1) {
          depth++;
          buffer.write(ch);
        } else {
          // Одиночная скобка — игнорируем (записываем как обычный символ,
          // но depth не увеличиваем)
          buffer.write(ch);
        }
      } else if (ch == ')') {
        if (depth > 0) depth--;
        buffer.write(ch);
      } else if (ch == ',' && depth == 0) {
        final part = buffer.toString().trim();
        if (part.isNotEmpty) result.add(part);
        buffer.clear();
      } else {
        buffer.write(ch);
      }
    }

    final last = buffer.toString().trim();
    if (last.isNotEmpty) result.add(last);

    return result;
  }

    /// Извлекает и нормализует единицу измерения из строки нормы расхода.
  /// Например: "0,7-1,0 л/га" → "л/га"; "0,5 мг/л" → "мг/л";
  /// "0,5 Миллиграмм/га" → "мг/га"; "0,7-1,0" → "" (нет единицы).
  static String? extractRateUnit(String? rate) {
    if (rate == null || rate.trim().isEmpty) return null;
    
    // Ищем паттерн "буквы/буквы" — стандартная единица с делением
    final slashMatch = RegExp(
      r'([а-яa-z]+)\s*/\s*(м[²³23]|кв\.?\s*м\.?|куб\.?\s*м\.?|[а-яa-z]+)',
      caseSensitive: false,
    ).firstMatch(rate);
    
    if (slashMatch != null) {
      final numerator = _normalizeUnitSimple(slashMatch.group(1)!.toLowerCase());
      var denominator = slashMatch.group(2)!.toLowerCase().replaceAll(' ', '');
      denominator = UnitConstants.denominatorAliases[denominator] ?? denominator;
      return '$numerator/$denominator';
    }
    
    return null;
  }

  /// Нормализует единицу нормы расхода ("Миллиграмм/га" → "мг/га").
  /// Возвращает null, если единица не распознана.
  static String? normalizeRateUnit(String? unit) {
    if (unit == null || unit.trim().isEmpty) return null;
    final u = unit.trim().toLowerCase().replaceAll(' ', '');
    if (u.contains('/')) {
      final parts = u.split('/');
      if (parts.length != 2) return null;
      // Убираем возможные цифры перед единицей: "5л/га" → "л/га"
      final numRaw = parts[0].replaceFirst(RegExp(r'^[\d.,]+'), '');
      if (numRaw.isEmpty) return null;
      final numerator = _normalizeUnitSimple(numRaw);
      var denominator = parts[1].replaceAll(' ', '');
      denominator = UnitConstants.denominatorAliases[denominator] ?? denominator;
      return '$numerator/$denominator';
    }
    final numRaw = u.replaceFirst(RegExp(r'^[\d.,]+'), '');
    if (numRaw.isEmpty) return null;
    return _normalizeUnitSimple(numRaw);
  }

  static String? dedupePackageUnit(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();

    // Разбираем "число" + "единица", допуская отсутствие пробела
    // и опциональный дубль единицы после.
    final match = RegExp(
      r'^([\d.,]+)\s*([а-яёa-z]+\.?)\s*([а-яёa-z]*\.?)?',
      caseSensitive: false,
    ).firstMatch(trimmed);

    if (match != null) {
      final size = match.group(1)!;
      final unit1 = match.group(2) ?? '';
      final unit2 = match.group(3) ?? '';
      if (unit2.isEmpty || unit1.toLowerCase() == unit2.toLowerCase()) {
        return '$size $unit1'.trim();
      }
    }
    return trimmed;
  }

  /// Извлекает препаративную форму (аббревиатуру) из названия препарата.
  /// ПФ должна отделяться от названия символом: запятая, точка или скобка.
  /// Разделителей может быть несколько ("Метеор, СП, 10 кг").
  static String? inferFormulationType(String? name) {
    if (name == null || name.trim().isEmpty) return null;
    final trimmed = name.trim();
    final parts = trimmed.split(RegExp(r'[,\.\(\)]'));
    for (int i = 1; i < parts.length; i++) {
      final part = parts[i].trim();
      if (part.isEmpty) continue;
      final token = part.split(RegExp(r'\s+')).first;
      final abbr = token.toUpperCase();
      if (UnitConstants.allFormulations.contains(abbr)) return abbr;
    }
    return null;
  }

  /// Определяет служебное агрегатное состояние по единице нормы.
  /// Возвращает 'LIQUID' | 'SOLID' | 'TABLET' | null.
  static String? inferAggregateStateFromUnits(String? rateUnit) {
    if (rateUnit == null || rateUnit.isEmpty) return null;
    final numerator = rateUnit.split('/').first.trim().toLowerCase();
    if (numerator == 'л' || numerator == 'мл') return UnitConstants.stateLiquid;
    if (numerator == 'кг' || numerator == 'г' || numerator == 'мг') return UnitConstants.stateSolid;
    if (UnitConstants.nonStandardUnits.contains(numerator)) return UnitConstants.stateTablet;
    return null;
  }

  /// Определяет служебное агрегатное состояние по составу.
  /// 'LIQUID' если все ДВ с /л; 'SOLID' если все с /кг; иначе null.
  static String? inferAggregateStateFromComposition(String? composition) {
    if (composition == null || composition.isEmpty) return null;
    final hasPerVolume = RegExp(r'/[лl]\b', caseSensitive: false).hasMatch(composition);
    final hasPerMass = RegExp(r'/(кг|kg)\b', caseSensitive: false).hasMatch(composition);
    if (hasPerVolume && !hasPerMass) return UnitConstants.stateLiquid;
    if (hasPerMass && !hasPerVolume) return UnitConstants.stateSolid;
    return null;
  }

  /// Возвращает либо распознанную аббревиатуру ПФ, либо служебное состояние.
  /// Приоритет: реальная ПФ из названия → состав → единица нормы.
  static String? inferFormulationOrState({
    String? name,
    String? composition,
    String? rateUnit,
  }) {
    final form = inferFormulationType(name);
    if (form != null) return form;
    final fromComp = inferAggregateStateFromComposition(composition);
    if (fromComp != null) return fromComp;
    return inferAggregateStateFromUnits(rateUnit);
  }

  /// Извлекает единицу измерения из заголовка колонки «Норма».
  /// Примеры:
  ///   "Норма расхода, кг(л)/га" → "кг(л)/га"
  ///   "Норма, л/га" → "л/га"
  ///   "Норма расхода" → null
  static String? parseUnitFromColumnHeader(String? headerLabel) {
    if (headerLabel == null || headerLabel.trim().isEmpty) return null;
    final match = RegExp(
      r'([а-яa-z]+(?:\([а-яa-z]+\))?\s*/\s*[а-яa-z]+)',
      caseSensitive: false,
    ).firstMatch(headerLabel);
    if (match == null) return null;
    return match.group(1)!.replaceAll(RegExp(r'\s+'), '').toLowerCase();
  }

  /// Является ли единица неоднозначной («кг(л)/га», «л(кг)/т» и т.п.).
  static bool isAmbiguousUnit(String? unit) {
    if (unit == null || unit.isEmpty) return false;
    final lower = unit.toLowerCase().replaceAll(' ', '');
    return RegExp(r'[а-яa-z]+\([а-яa-z]+\)').hasMatch(lower);
  }

  /// Пытается разрешить неоднозначную единицу по контексту.
  /// Возвращает нормализованную единицу ('л/га' или 'кг/га') либо null.
  static String? resolveAmbiguousUnit({
    required String unit,
    String? formulationType,
    String? composition,
    String? package,
  }) {
    final lower = unit.toLowerCase().replaceAll(' ', '');
    final match = RegExp(r'([а-яa-z]+)\(([а-яa-z]+)\)(/[а-яa-z]+)?').firstMatch(lower);
    if (match == null) return null;
    final opt1 = match.group(1)!;
    final opt2 = match.group(2)!;
    final denominator = match.group(3) ?? '';

    String? chosen;

    // 1. По препаративной форме
    if (formulationType != null) {
      final f = formulationType.toUpperCase();
      if (UnitConstants.liquidFormulations.contains(f)) {
        chosen = opt1 == 'л' ? opt1 : (opt2 == 'л' ? opt2 : null);
      } else if (UnitConstants.solidFormulations.contains(f)) {
        chosen = opt1 == 'кг' ? opt1 : (opt2 == 'кг' ? opt2 : null);
      }
    }

    // 2. По знаменателю концентрации в составе
    if (chosen == null && composition != null) {
      final hasPerVolume = RegExp(r'/[лl]\b', caseSensitive: false).hasMatch(composition);
      final hasPerMass = RegExp(r'/(кг|kg)\b', caseSensitive: false).hasMatch(composition);
      if (hasPerVolume && !hasPerMass) {
        chosen = opt1 == 'л' ? opt1 : (opt2 == 'л' ? opt2 : null);
      } else if (hasPerMass && !hasPerVolume) {
        chosen = opt1 == 'кг' ? opt1 : (opt2 == 'кг' ? opt2 : null);
      }
    }

    // 3. По единице фасовки (устойчиво к слитной записи "20л", "5кг")
    if (chosen == null && package != null) {
      final pHasL = RegExp(r'(^|[^а-яa-z])л([^а-яa-z]|$)', caseSensitive: false).hasMatch(package);
      final pHasKg = RegExp(r'(^|[^а-яa-z])кг([^а-яa-z]|$)', caseSensitive: false).hasMatch(package);
      if (pHasL && !pHasKg) {
        chosen = opt1 == 'л' ? opt1 : (opt2 == 'л' ? opt2 : null);
      } else if (pHasKg && !pHasL) {
        chosen = opt1 == 'кг' ? opt1 : (opt2 == 'кг' ? opt2 : null);
      }
    }

    if (chosen == null) return null;
    return '$chosen$denominator';
  }

  /// Ключ для сравнения (поиск дублей, сверка с БД): схлопнуть пробелы + нижний регистр.
  static String normalizeProductNameKey(String name) {
    return name.toLowerCase().replaceAll(RegExp(r'[\s,.;:()\[\]{}\-–—]'), '');
  }

  /// Отображаемое имя: схлопнуть пробелы; первая буква заглавная, остальные — как в оригинале.
  static String normalizeProductNameDisplay(String name) {
    var s = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    // Пробелы вокруг пунктуации
    s = s.replaceAll(RegExp(r'\s+,'), ',');
    s = s.replaceAll(RegExp(r',\s+'), ', ');
    s = s.replaceAll(RegExp(r'\s+\.'), '.');
    s = s.replaceAll(RegExp(r'\.\s+'), '. ');
    s = s.replaceAll(RegExp(r'\(\s+'), '(');
    s = s.replaceAll(RegExp(r'\s+\)'), ')');
    // Хвостовая пунктуация
    s = s.replaceAll(RegExp(r'[,.\s]+$'), '');
    // Висячие закрывающие/открывающие скобки
    while (s.endsWith(')') && _countChar(s, ')') > _countChar(s, '(')) {
      s = s.substring(0, s.length - 1).replaceAll(RegExp(r'[,.\s]+$'), '');
    }
    while (s.startsWith('(') && _countChar(s, '(') > _countChar(s, ')')) {
      s = s.substring(1).replaceAll(RegExp(r'^[,.\s]+'), '');
    }
    if (s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }

  static int _countChar(String s, String ch) {
    int count = 0;
    for (int i = 0; i < s.length; i++) {
      if (s[i] == ch) count++;
    }
    return count;
  }
} // DataNormalizer