// lib/database/database_helper.dart
import 'package:sqflite_sqlcipher/sqflite.dart'; 
import '../utils/db_key_manager.dart';
import 'package:path/path.dart';
import 'package:flutter/foundation.dart'; 
import '../models/product.dart';
import '../models/order.dart';
import '../models/editable_dict_item.dart';
import '../utils/data_normalizer.dart';


class DatabaseHelper {
  DatabaseHelper._privateConstructor();
  static final DatabaseHelper instance = DatabaseHelper._privateConstructor();

  static Database? _database;

  // Триггер обновления базы данных (для обновления UI)
  static final ValueNotifier<int> dbUpdateTrigger = ValueNotifier<int>(0);

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final dbPath = join(await getDatabasesPath(), 'plant_sales.db');
    
    // Получаем или генерируем пароль для шифрования
    final password = await DbKeyManager.obtainOrCreateKey();

    // Открываем базу как ПЕРВУЮ версию (version: 1)
    return openDatabase(
      dbPath,
      password: password,
      version: 3, // <-- БЫЛО 1, СТАЛО 2
      onCreate: _onCreate,
      onUpgrade: _onUpgrade, // <-- ДОБАВИТЬ ЭТО
      onConfigure: _onConfigure,
    );
  }

  // ВКЛЮЧАЕМ ПОДДЕРЖКУ ВНЕШНИХ КЛЮЧЕЙ (КРИТИЧНО ДЛЯ ЦЕЛОСТНОСТИ)
  Future _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  // СОЗДАНИЕ ТАБЛИЦ С НУЛЯ
  Future _onCreate(Database db, int version) async {
    await db.execute('CREATE TABLE categories (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)');
    await db.execute('CREATE TABLE manufacturers (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)');
    await db.execute('CREATE TABLE cultures (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)');
    await db.execute('CREATE TABLE diseases (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)');

    await db.execute('''
      CREATE TABLE products(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        category_id INTEGER,
        manufacturer_id INTEGER,
        composition TEXT,
        rate_unit TEXT, 
        description TEXT,
        package TEXT,
        consumption_rate TEXT,
        price REAL,
        FOREIGN KEY (category_id) REFERENCES categories (id),
        FOREIGN KEY (manufacturer_id) REFERENCES manufacturers (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE product_cultures(
        product_id INTEGER,
        culture_id INTEGER,
        PRIMARY KEY (product_id, culture_id),
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE,
        FOREIGN KEY (culture_id) REFERENCES cultures (id) ON DELETE CASCADE
      )
    ''');
    
    await db.execute('''
      CREATE TABLE product_diseases(
        product_id INTEGER,
        disease_id INTEGER,
        PRIMARY KEY (product_id, disease_id),
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE,
        FOREIGN KEY (disease_id) REFERENCES diseases (id) ON DELETE CASCADE
      )
    ''');

    // Таблица заказов (шапка)
    await db.execute('''
      CREATE TABLE orders(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        client_name TEXT NOT NULL,
        order_date TEXT NOT NULL,
        status TEXT NOT NULL,
        total_amount REAL NOT NULL,
        notes TEXT 
      )
    ''');

    // Таблица позиций заказа (тело)
    await db.execute('''
      CREATE TABLE order_items(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id INTEGER NOT NULL,
        product_id INTEGER,
        product_name TEXT NOT NULL,
        base_price REAL NOT NULL,
        discount_percent REAL NOT NULL,
        rate REAL NOT NULL,
        area REAL NOT NULL,
        package_unit TEXT NOT NULL,
        FOREIGN KEY (order_id) REFERENCES orders (id) ON DELETE CASCADE,
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE SET NULL
      )
    ''');

    // НОВОЕ:
    await db.execute('CREATE TABLE active_ingredients (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)');
    await db.execute('''
      CREATE TABLE product_active_ingredients(
        product_id INTEGER,
        active_ingredient_id INTEGER,
        concentration REAL,
        unit TEXT,
        PRIMARY KEY (product_id, active_ingredient_id),
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE,
        FOREIGN KEY (active_ingredient_id) REFERENCES active_ingredients (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('CREATE INDEX idx_prod_ai_product ON product_active_ingredients(product_id)');
    await db.execute('CREATE INDEX idx_prod_ai_ai ON product_active_ingredients(active_ingredient_id)');
  
    // Индексы для ускорения связей и поиска
    await db.execute('CREATE INDEX idx_products_category ON products(category_id)');
    await db.execute('CREATE INDEX idx_products_manufacturer ON products(manufacturer_id)');
    await db.execute('CREATE INDEX idx_order_items_order ON order_items(order_id)');
    await db.execute('CREATE INDEX idx_order_items_product ON order_items(product_id)');
    await db.execute('CREATE INDEX idx_product_cultures_product ON product_cultures(product_id)');
    await db.execute('CREATE INDEX idx_product_diseases_product ON product_diseases(product_id)');
    
  }

  Future _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // Создаем таблицы для действующих веществ
      await db.execute('CREATE TABLE IF NOT EXISTS active_ingredients (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)');
      
      await db.execute('''
        CREATE TABLE IF NOT EXISTS product_active_ingredients(
          product_id INTEGER,
          active_ingredient_id INTEGER,
          concentration REAL,
          unit TEXT,
          PRIMARY KEY (product_id, active_ingredient_id),
          FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE,
          FOREIGN KEY (active_ingredient_id) REFERENCES active_ingredients (id) ON DELETE CASCADE
        )
      ''');
      
      await db.execute('CREATE INDEX IF NOT EXISTS idx_prod_ai_product ON product_active_ingredients(product_id)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_prod_ai_ai ON product_active_ingredients(active_ingredient_id)');
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE products ADD COLUMN rate_unit TEXT');
      
      // Backfill: парсим существующие consumption_rate и заполняем rate_unit
      final rows = await db.query('products', columns: ['id', 'consumption_rate']);
      for (var row in rows) {
        final id = row['id'] as int;
        final rate = row['consumption_rate'] as String?;
        final unit = DataNormalizer.extractRateUnit(rate);
        if (unit != null && unit.isNotEmpty) {
          await db.update('products', {'rate_unit': unit}, where: 'id = ?', whereArgs: [id]);
        }
      }
    }
  }

  // ВАЖНО: Используем DatabaseExecutor, чтобы принимать и Database, и Transaction
  Future<int> _getOrCreateId(DatabaseExecutor db, String table, String? name) async {
    if (name == null || name.trim().isEmpty) return 0; 
    final cleanName = name.trim();
    final res = await db.query(table, columns: ['id'], where: 'name = ?', whereArgs: [cleanName]);
    if (res.isNotEmpty) {
      return res.first['id'] as int;
    } else {
      return await db.insert(table, {'name': cleanName});
    }
  }

 // Метод для сохранения связей ДВ
  Future<void> _saveProductActiveIngredients(DatabaseExecutor db, int productId, List<ProductActiveIngredient> ingredients) async {
    // Если список пуст, НЕ удаляем старые связи (чтобы не стереть данные при обновлении цен)
    if (ingredients.isEmpty) return;
    
    await db.delete('product_active_ingredients', where: 'product_id = ?', whereArgs: [productId]);

    for (var ing in ingredients) {
      if (ing.name.trim().isEmpty) continue;
      int aiId = await _getOrCreateActiveIngredientId(db, ing.name);
      await db.insert('product_active_ingredients', {
        'product_id': productId,
        'active_ingredient_id': aiId,
        'concentration': ing.concentration,
        'unit': ing.unit,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<int> _insertSingleProduct(DatabaseExecutor db, Product product) async {
    int catId = await _getOrCreateId(db, 'categories', product.category);
    int manId = await _getOrCreateId(db, 'manufacturers', product.manufacturer);
    final rateUnit = product.rateUnit ?? DataNormalizer.extractRateUnit(product.consumptionRate);
    
    final Map<String, dynamic> productMap = {
      'name': product.name,
      'category_id': catId,
      'manufacturer_id': manId > 0 ? manId : null,
      'composition': product.composition,
      'description': product.description,
      'package': product.package,
      'consumption_rate': product.consumptionRate,
      'rate_unit': (rateUnit != null && rateUnit.isNotEmpty) ? rateUnit : null,
      'price': product.price,
    };

    int productId = await db.insert('products', productMap, conflictAlgorithm: ConflictAlgorithm.replace);

    for (var culture in product.cultures) {
      int cultId = await _getOrCreateId(db, 'cultures', culture);
      await db.insert('product_cultures', {'product_id': productId, 'culture_id': cultId}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    for (var disease in product.diseases) {
      int disId = await _getOrCreateId(db, 'diseases', disease);
      await db.insert('product_diseases', {'product_id': productId, 'disease_id': disId}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await _saveProductActiveIngredients(db, productId, product.activeIngredients);
    return productId;
  }

  Future<int> _updateSingleProduct(DatabaseExecutor db, Product product) async {
    int catId = await _getOrCreateId(db, 'categories', product.category);
    int manId = await _getOrCreateId(db, 'manufacturers', product.manufacturer);
    final rateUnit = product.rateUnit ?? DataNormalizer.extractRateUnit(product.consumptionRate);

    final Map<String, dynamic> productMap = {
      'name': product.name,
      'category_id': catId,
      'manufacturer_id': manId > 0 ? manId : null,
      'composition': product.composition,
      'description': product.description,
      'package': product.package,
      'consumption_rate': product.consumptionRate,
      'rate_unit': (rateUnit != null && rateUnit.isNotEmpty) ? rateUnit : null,
      'price': product.price,
    };

    int res = await db.update('products', productMap, where: 'id = ?', whereArgs: [product.id]);

    await db.delete('product_cultures', where: 'product_id = ?', whereArgs: [product.id]);
    await db.delete('product_diseases', where: 'product_id = ?', whereArgs: [product.id]);

    for (var culture in product.cultures) {
      int cultId = await _getOrCreateId(db, 'cultures', culture);
      await db.insert('product_cultures', {'product_id': product.id, 'culture_id': cultId}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (var disease in product.diseases) {
      int disId = await _getOrCreateId(db, 'diseases', disease);
      await db.insert('product_diseases', {'product_id': product.id, 'disease_id': disId}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (product.id != null) {
      await _saveProductActiveIngredients(db, product.id!, product.activeIngredients);
    }
    return res;
  }

  Future<void> insertProducts(List<Product> products) async {
    Database db = await database;
    await db.transaction((txn) async {
      for (var product in products) {
        await _insertSingleProduct(txn, product);
      }
    });
  }

  Future<List<Product>> getAllProducts() async {
    Database db = await database;
    
    final productMaps = await db.rawQuery('''
      SELECT p.*, c.name as category, m.name as manufacturer 
      FROM products p
      LEFT JOIN categories c ON p.category_id = c.id
      LEFT JOIN manufacturers m ON p.manufacturer_id = m.id
    ''');

    final culturesData = await db.rawQuery('''
      SELECT pc.product_id, c.name 
      FROM product_cultures pc
      JOIN cultures c ON pc.culture_id = c.id
    ''');
    final Map<int, List<String>> culturesMap = {};
    for (var row in culturesData) {
      final pId = row['product_id'] as int;
      culturesMap.putIfAbsent(pId, () => []).add(row['name'] as String);
    }

    final diseasesData = await db.rawQuery('''
      SELECT pd.product_id, d.name 
      FROM product_diseases pd
      JOIN diseases d ON pd.disease_id = d.id
    ''');
    final Map<int, List<String>> diseasesMap = {};
    for (var row in diseasesData) {
      final pId = row['product_id'] as int;
      diseasesMap.putIfAbsent(pId, () => []).add(row['name'] as String);
    }

       // После блока diseasesMap:
    final aiData = await db.rawQuery('''
      SELECT pai.product_id, pai.concentration, pai.unit, ai.name
      FROM product_active_ingredients pai
      JOIN active_ingredients ai ON pai.active_ingredient_id = ai.id
    ''');
    final Map<int, List<ProductActiveIngredient>> aiMap = {};
    for (var row in aiData) {
      final pId = row['product_id'] as int;
      aiMap.putIfAbsent(pId, () => []).add(ProductActiveIngredient(
        name: row['name'] as String,
        concentration: (row['concentration'] as num?)?.toDouble(),
        unit: row['unit'] as String? ?? '',
      ));
    }

    List<Product> products = [];
    for (var map in productMaps) {
      int productId = map['id'] as int;
      products.add(Product.fromMap(
        map,
        cultures: culturesMap[productId] ?? [],
        diseases: diseasesMap[productId] ?? [],
        activeIngredients: aiMap[productId] ?? [], // <-- добавить
      ));
    }


    return products;
  }

  Future<int> deleteProduct(int id) async {
    Database db = await database;
    return await db.delete('products', where: 'id = ?', whereArgs: [id]);
  }

    /// Удаляет список препаратов по их ID.
  /// Благодаря ON DELETE CASCADE, связи с культурами/болезнями удалятся автоматически,
  /// а в заказах (order_items) product_id станет NULL (история сохранится).
  Future<void> deleteProducts(List<int> ids) async {
    if (ids.isEmpty) return;
    Database db = await database;
    
    // Формируем запрос вида: DELETE FROM products WHERE id IN (?, ?, ?)
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.delete(
      'products',
      where: 'id IN ($placeholders)',
      whereArgs: ids,
    );
  }

  Future<void> deleteAllProducts() async {
    Database db = await database;
    await db.delete('products'); 
  }

  Future<Map<String, List<String>>> getUniqueCulturesAndDiseases() async {
    final db = await database;
    final cultures = (await db.query('cultures', orderBy: 'name')).map((e) => e['name'] as String).toList();
    final diseases = (await db.query('diseases', orderBy: 'name')).map((e) => e['name'] as String).toList();
    return {'cultures': cultures, 'diseases': diseases};
  }

  Future<Set<String>> getExistingProductNames() async {
    final db = await database;
    final rows = await db.query('products', columns: ['name']);
    // Добавлено .replaceAll(RegExp(r'\s+'), ' ') для борьбы с двойными пробелами
    return rows.map((r) => (r['name'] as String).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase()).toSet();
  }

  Future<void> updateProducts(List<Product> products) async {
    Database db = await database;
    await db.transaction((txn) async {
      for (var product in products) {
        final res = await txn.query('products', columns: ['id'], where: 'name = ?', whereArgs: [product.name]);
        if (res.isNotEmpty) {
          int id = res.first['id'] as int;
          product = Product(
            id: id,
            name: product.name,
            category: product.category,
            composition: product.composition,
            manufacturer: product.manufacturer,
            package: product.package,
            consumptionRate: product.consumptionRate,
            price: product.price,
            description: product.description,
            cultures: product.cultures,
            diseases: product.diseases,
          );
          await _updateSingleProduct(txn, product);
        }
      }
    });
  }

  Future<void> batchUpdateProductsByField(Map<String, Map<String, dynamic>> updates) async {
    Database db = await database;
    await db.transaction((txn) async {
      for (var entry in updates.entries) {
        String name = entry.key;
        Map<String, dynamic> fields = entry.value;
        
        List<String>? newCultures;
        if (fields.containsKey('cultures')) {
          final cultStr = fields.remove('cultures') as String?;
          if (cultStr != null) {
            newCultures = cultStr.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
          }
        }
        
        List<String>? newDiseases;
        if (fields.containsKey('diseases')) {
          final disStr = fields.remove('diseases') as String?;
          if (disStr != null) {
            newDiseases = disStr.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
          }
        }

        if (fields.containsKey('category')) {
           fields['category_id'] = await _getOrCreateId(txn, 'categories', fields['category']);
           fields.remove('category');
        }
        if (fields.containsKey('manufacturer')) {
           fields['manufacturer_id'] = await _getOrCreateId(txn, 'manufacturers', fields['manufacturer']);
           fields.remove('manufacturer');
        }
        
        await txn.update('products', fields, where: 'name = ?', whereArgs: [name]);

        final res = await txn.query('products', columns: ['id'], where: 'name = ?', whereArgs: [name]);
        if (res.isNotEmpty) {
          int productId = res.first['id'] as int;

          if (newCultures != null) {
            await txn.delete('product_cultures', where: 'product_id = ?', whereArgs: [productId]);
            for (var culture in newCultures) {
              int cultId = await _getOrCreateId(txn, 'cultures', culture);
              await txn.insert('product_cultures', {'product_id': productId, 'culture_id': cultId}, conflictAlgorithm: ConflictAlgorithm.ignore);
            }
          }

          if (newDiseases != null) {
            await txn.delete('product_diseases', where: 'product_id = ?', whereArgs: [productId]);
            for (var disease in newDiseases) {
              int disId = await _getOrCreateId(txn, 'diseases', disease);
              await txn.insert('product_diseases', {'product_id': productId, 'disease_id': disId}, conflictAlgorithm: ConflictAlgorithm.ignore);
            }
          }
        }
      }
    });
  }

  // ==========================================
  // CRUD ДЛЯ ЗАКАЗОВ
  // ==========================================

  Future<int> insertOrder(Order order) async {
    Database db = await database;
    return await db.transaction((txn) async {
      // 1. Получаем актуальный список ID
      final existingProducts = await txn.query('products', columns: ['id']);
      final validProductIds = existingProducts.map((row) => row['id'] as int).toSet();

      final orderId = await txn.insert('orders', {
        'client_name': order.clientName,
        'order_date': order.orderDate.toIso8601String(),
        'status': order.status,
        'notes': order.notes,
        'total_amount': order.totalAmount,
      });
      
      for (var item in order.items) {
        int? validProductId = item.productId;
        // 2. Проверяем, существует ли он
        if (validProductId != null && !validProductIds.contains(validProductId)) {
          validProductId = null; // Превращаем в текст
        }

        await txn.insert('order_items', {
          'order_id': orderId,
          'product_id': validProductId,
          'product_name': item.productName,
          'base_price': item.basePrice,
          'discount_percent': item.discountPercent,
          'rate': item.rate,
          'area': item.area,
          'package_unit': item.packageUnit,
        });
      }
      return orderId;
    });
  }

  Future<void> updateOrder(Order order, {DatabaseExecutor? executor}) async {
    if (executor == null) {
      await (await database).transaction((txn) async {
        await _executeUpdateOrder(txn, order);
      });
    } else {
      await _executeUpdateOrder(executor, order);
    }
  }

  Future<void> _executeInsertOrderWithId(DatabaseExecutor db, Order order) async {
    await db.insert('orders', {
      'id': order.id,
      'client_name': order.clientName,
      'order_date': order.orderDate.toIso8601String(),
      'status': order.status,
      'notes': order.notes,
      'total_amount': order.totalAmount,
    });

    // ОПТИМИЗАЦИЯ: получаем все существующие ID препаратов ОДИН раз
    final existingProducts = await db.query('products', columns: ['id']);
    final validProductIds = existingProducts.map((row) => row['id'] as int).toSet();
    
    for (var item in order.items) {
      // Проверяем наличие в уже загруженном Set
      int? validProductId = item.productId;
      if (validProductId != null && !validProductIds.contains(validProductId)) {
        validProductId = null; // Если препарата нет, сохраняем как текстовую позицию
      }

      await db.insert('order_items', {
        'order_id': order.id,
        'product_id': validProductId,
        'product_name': item.productName,
        'base_price': item.basePrice,
        'discount_percent': item.discountPercent,
        'rate': item.rate,
        'area': item.area,
        'package_unit': item.packageUnit,
      });
    }
  }

  Future<void> _executeUpdateOrder(DatabaseExecutor db, Order order) async {
    await db.update('orders', {
      'client_name': order.clientName,
      'order_date': order.orderDate.toIso8601String(),
      'status': order.status,
      'notes': order.notes,
      'total_amount': order.totalAmount,
    }, where: 'id = ?', whereArgs: [order.id]);

    await db.delete('order_items', where: 'order_id = ?', whereArgs: [order.id]);

    // ОПТИМИЗАЦИЯ: получаем все существующие ID препаратов ОДИН раз
    final existingProducts = await db.query('products', columns: ['id']);
    final validProductIds = existingProducts.map((row) => row['id'] as int).toSet();

    for (var item in order.items) {
      int? validProductId = item.productId;
      if (validProductId != null && !validProductIds.contains(validProductId)) {
        validProductId = null;
      }

      await db.insert('order_items', {
        'order_id': order.id,
        'product_id': validProductId,
        'product_name': item.productName,
        'base_price': item.basePrice,
        'discount_percent': item.discountPercent,
        'rate': item.rate,
        'area': item.area,
        'package_unit': item.packageUnit,
      });
    }
  }

  Future<int> deleteOrder(int id) async {
    Database db = await database;
    return await db.delete('orders', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Order>> getAllOrders() async {
    final db = await database;
    final orderMaps = await db.query('orders', orderBy: 'order_date DESC, id DESC'); 

    final itemMaps = await db.query('order_items');
    final Map<int, List<OrderItem>> itemsByOrder = {};
    for (var item in itemMaps) {
      final orderId = item['order_id'] as int;
      itemsByOrder.putIfAbsent(orderId, () => []).add(OrderItem.fromMap(item));
    }

    List<Order> orders = [];
    for (var map in orderMaps) {
      final orderId = map['id'] as int;
      orders.add(Order.fromMap(map, itemsByOrder[orderId] ?? []));
    }
    return orders;
  }

  Future<List<OrderItem>> getOrderItems(int orderId) async {
    final db = await database;
    final itemMaps = await db.query(
      'order_items',
      where: 'order_id = ?',
      whereArgs: [orderId],
    );
    return itemMaps.map((e) => OrderItem.fromMap(e)).toList();
  }

  // ==========================================
  // МЕТОДЫ ДЛЯ ИМПОРТА/ЭКСПОРТА ЗАКАЗОВ (BACKUP)
  // ==========================================

  Future<void> deleteAllOrders() async {
    Database db = await database;
    await db.delete('order_items');
    await db.delete('orders');
  }

  Future<Set<int>> getAllOrderIds() async {
    final db = await database;
    final rows = await db.query('orders', columns: ['id']);
    return rows.map((r) => r['id'] as int).toSet();
  }

  Future<void> insertOrderWithId(Order order, {DatabaseExecutor? executor}) async {
    DatabaseExecutor db = executor ?? await database;
    
    if (executor == null) {
      await (await database).transaction((txn) async {
        await _executeInsertOrderWithId(txn, order);
      });
    } else {
      await _executeInsertOrderWithId(db, order);
    }
  }

  
  Future<Map<int, Product>> getProductsIdMap() async {
    final products = await getAllProducts();
    return {for (var p in products) p.id!: p};
  }

  Future<int> createStubProduct(String name, {DatabaseExecutor? executor}) async {
    DatabaseExecutor db = executor ?? await database; 

    int catId = await _getOrCreateId(db, 'categories', 'Импортированные (без категории)');
    
    final res = await db.query('products', columns: ['id'], where: 'name = ?', whereArgs: [name]);
    if (res.isNotEmpty) return res.first['id'] as int;

    return await db.insert('products', {
      'name': name,
      'category_id': catId,
    });
  }

  Future<void> clearOrdersOnly() async {
    Database db = await database;
    await db.transaction((txn) async {
      await txn.delete('order_items');
      await txn.delete('orders');
    });
  }

  Future<void> clearProductsOnly() async {
    Database db = await database;
    await db.transaction((txn) async {
      await txn.delete('product_active_ingredients'); // <-- Очищаем связи ДВ
      await txn.delete('products'); 
      await txn.delete('categories', where: 'id NOT IN (SELECT DISTINCT category_id FROM products WHERE category_id IS NOT NULL)');
      await txn.delete('manufacturers', where: 'id NOT IN (SELECT DISTINCT manufacturer_id FROM products WHERE manufacturer_id IS NOT NULL)');
      await txn.delete('cultures', where: 'id NOT IN (SELECT DISTINCT culture_id FROM product_cultures)');
      await txn.delete('diseases', where: 'id NOT IN (SELECT DISTINCT disease_id FROM product_diseases)');
      // Очищаем сами ДВ, которые больше нигде не используются
      await txn.delete('active_ingredients', where: 'id NOT IN (SELECT DISTINCT active_ingredient_id FROM product_active_ingredients)');
    });
  }

  Future<void> clearEverything() async {
    Database db = await database;
    await db.transaction((txn) async {
      await txn.delete('order_items');
      await txn.delete('orders');
      await txn.delete('product_cultures');
      await txn.delete('product_diseases');
      await txn.delete('product_active_ingredients'); // <-- НОВОЕ
      await txn.delete('products');
      await txn.delete('categories');
      await txn.delete('manufacturers');
      await txn.delete('cultures');
      await txn.delete('diseases');
      await txn.delete('active_ingredients'); // <-- НОВОЕ
      await txn.delete('sqlite_sequence'); 
    });
  }

  Future<void> insertSampleData() async {
    Database db = await database;
    
    // Безопасное получение количества (без зависимости от класса Sqflite)
    final countMap = await db.rawQuery('SELECT COUNT(*) as cnt FROM products');
    final count = countMap.first['cnt'] as int;
    
    if (count > 0) return;

    Product sampleProduct = Product(
      name: 'Абакус Ультра, СЭ',
      category: 'Фунгициды',
      composition: 'Пираклостробин 62,5 г/л + Эпоксиконазол 62,5 г/л',
      manufacturer: 'БАСФ',
      package: '10 л',
      consumptionRate: '1,0-1,5',
      price: 3081.72,
      description: 'Демонстрационный препарат для знакомства с приложением.',
      cultures: ['Пшеница', 'Ячмень'],
      diseases: ['Ржавчина', 'Септориоз'],
    );
    // 1. Вставляем препарат и сохраняем его реальный ID
    final productId = await insertProduct(sampleProduct);
    
    Order sampleOrder = Order(
      id: 1,
      clientName: 'Иван Иванов (Пример)',
      orderDate: DateTime.now(),
      status: 'Новый',
      notes: 'Этот заказ создан автоматически для демонстрации.',
      items: [
        OrderItem(
          productId: productId,
          productName: 'Абакус Ультра, СЭ',
          basePrice: 3081.72,
          discountPercent: 5.0,
          rate: 1.5,
          area: 10.0,
          packageUnit: 'л',
        )
      ]
    );
    // 2. Теперь заказ вставляется корректно
    await insertOrderWithId(sampleOrder);
  }

  Future<int> insertProduct(Product product) async {
    final db = await database;
    return await _insertSingleProduct(db, product);
  }

  Future<int> insertProductWithExecutor(
    Product product,
    DatabaseExecutor executor,
  ) async {
    return await _insertSingleProduct(executor, product);
  }

  Future<int> updateProduct(Product product) async {
    final db = await database;
    return await _updateSingleProduct(db, product);
  }

  Future<int> updateProductWithExecutor(
    Product product,
    DatabaseExecutor executor,
  ) async {
    return await _updateSingleProduct(executor, product);
  }

  Future<List<String>> getUniqueActiveIngredients() async {
    final db = await database;
    final rows = await db.query('active_ingredients', orderBy: 'name');
    return rows.map((r) => r['name'] as String).toList();
  }

  Future<int> _getOrCreateActiveIngredientId(DatabaseExecutor db, String name) async {
    final cleanName = name.trim();
    final res = await db.query('active_ingredients', columns: ['id'], where: 'name = ?', whereArgs: [cleanName]);
    if (res.isNotEmpty) {
      return res.first['id'] as int;
    } else {
      return await db.insert('active_ingredients', {'name': cleanName});
    }
  }
    // ==========================================
  // УПРАВЛЕНИЕ СЛОВАРЯМИ
  // ==========================================

  /// Считает, в скольких препаратах используется запись из словаря.
  /// [dictType] должен быть 'categories', 'cultures' или 'diseases'
  Future<int> getDictItemUsage(String dictType, int id) async {
    final db = await database;
    int count = 0;
    
    if (dictType == 'categories') {
      final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM products WHERE category_id = ?', [id]);
      count = res.first['cnt'] as int;
    } else if (dictType == 'cultures') {
      final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM product_cultures WHERE culture_id = ?', [id]);
      count = res.first['cnt'] as int;
    } else if (dictType == 'diseases') {
      final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM product_diseases WHERE disease_id = ?', [id]);
      count = res.first['cnt'] as int;
    } else if (dictType == 'active_ingredients') { // <-- НОВОЕ
      final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM product_active_ingredients WHERE active_ingredient_id = ?', [id]);
      count = res.first['cnt'] as int;
    }
    return count;
  }

  /// Сохраняет изменения словаря в БД.
  /// Возвращает список ошибок (если были).
  Future<List<String>> saveDictChanges(
    String dictType,
    List<EditableDictItem> items,
  ) async {
    Database db = await database;
    List<String> errors = [];

    await db.transaction((txn) async {
      for (var item in items) {
        if (item.id == null) continue;

        // 1. УДАЛЕНИЕ
        if (item.isDeleted) {
          if (dictType == 'categories') {
            await txn.update('products', {'category_id': null}, where: 'category_id = ?', whereArgs: [item.id]);
            await txn.delete('categories', where: 'id = ?', whereArgs: [item.id]);
          } else if (dictType == 'cultures') {
            await txn.delete('cultures', where: 'id = ?', whereArgs: [item.id]);
          } else if (dictType == 'diseases') {
            await txn.delete('diseases', where: 'id = ?', whereArgs: [item.id]);
          } else if (dictType == 'active_ingredients') { // <-- НОВОЕ
            await txn.delete('active_ingredients', where: 'id = ?', whereArgs: [item.id]);
          }
        }
        // 2. ПЕРЕИМЕНОВАНИЕ / СЛИЯНИЕ
        else if (item.isModified) {
          // Нормализуем новое имя, если это словарь категорий
          String newName = item.newName.trim();
          if (dictType == 'categories') {
            newName = DataNormalizer.normalizeProductType(newName);
            if (newName.isEmpty) newName = item.newName.trim();
          }
          
          final existing = await txn.query(dictType, columns: ['id'], where: 'name = ?', whereArgs: [newName]);
          
          if (existing.isNotEmpty) {
            // СЛИЯНИЕ
            final targetId = existing.first['id'] as int;
            
            if (dictType == 'categories') {
              await txn.update('products', {'category_id': targetId}, where: 'category_id = ?', whereArgs: [item.id]);
              await txn.delete('categories', where: 'id = ?', whereArgs: [item.id]);
            } else if (dictType == 'cultures') {
              await txn.rawUpdate('UPDATE OR IGNORE product_cultures SET culture_id = ? WHERE culture_id = ?', [targetId, item.id]);
              await txn.delete('cultures', where: 'id = ?', whereArgs: [item.id]);
            } else if (dictType == 'diseases') {
              await txn.rawUpdate('UPDATE OR IGNORE product_diseases SET disease_id = ? WHERE disease_id = ?', [targetId, item.id]);
              await txn.delete('diseases', where: 'id = ?', whereArgs: [item.id]);
            } else if (dictType == 'active_ingredients') { // <-- НОВОЕ
              // Перепривязываем связи (OR IGNORE защитит от дублей, если у препарата уже есть это вещество)
              await txn.rawUpdate('UPDATE OR IGNORE product_active_ingredients SET active_ingredient_id = ? WHERE active_ingredient_id = ?', [targetId, item.id]);
              await txn.delete('active_ingredients', where: 'id = ?', whereArgs: [item.id]);
            }
          } else {
            // ПРОСТОЕ ПЕРЕИМЕНОВАНИЕ
            await txn.update(dictType, {'name': newName}, where: 'id = ?', whereArgs: [item.id]);
          }
        }
      }
    });

    return errors;
  }

  // ==========================================
  // МЕТОДЫ ДЛЯ РАБОТЫ С НЕПРИВЯЗАННЫМИ ПРЕПАРАТАМИ
  // ==========================================

  /// 2. Возвращает общее количество позиций в заказах, не привязанных к каталогу.
  /// Нужно для отображения красного бейджа на "Сигнальной кнопке".
  Future<int> getUnlinkedCount() async {
    final db = await database;
    final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM order_items WHERE product_id IS NULL');
    return res.first['cnt'] as int;
  }

  /// 3. Перепривязывает позиции в заказах к новому ID препарата.
  /// Ищет по старому названию (которое было до редактирования) и обновляет ID.
  /// Если [newName] передан, обновляет и текстовое название в заказе.
  Future<void> relinkOrderItems(String oldName, int newProductId, {String? newName}) async {
    final db = await database;
    await db.transaction((txn) async {
      final Map<String, dynamic> updateData = {'product_id': newProductId};
      if (newName != null && newName.trim().isNotEmpty) {
        updateData['product_name'] = newName;
      }
      
      await txn.update(
        'order_items', 
        updateData, 
        where: 'product_name = ? AND product_id IS NULL', 
        whereArgs: [oldName]
      );
    });
  }

  /// 4. Массовое добавление новых препаратов в каталог.
  /// Использует существующий метод _insertSingleProduct в рамках одной транзакции.
  Future<void> insertProductsBatch(List<Product> products) async {
    if (products.isEmpty) return;
    Database db = await database;
    await db.transaction((txn) async {
      for (var product in products) {
        await _insertSingleProduct(txn, product);
      }
    });
  }

  Future<List<Map<String, dynamic>>> getUnattachedProductsWithOrders() async {
    final db = await database;
    // Получаем названия непривязанных препаратов и список заказов (через GROUP_CONCAT)
    final rows = await db.rawQuery('''
      SELECT oi.product_name, 
             GROUP_CONCAT(o.client_name, '||') as clients
      FROM order_items oi
      JOIN orders o ON oi.order_id = o.id
      WHERE oi.product_id IS NULL
      GROUP BY oi.product_name
    ''');
    return rows;
  }

  Future<List<Map<String, dynamic>>> getUnlinkedProductsWithDetails() async {
    final db = await database;
    return await db.rawQuery('''
      SELECT 
        oi.product_name,
        MAX(oi.base_price) as max_price,
        COUNT(DISTINCT oi.order_id) as order_count
      FROM order_items oi
      WHERE oi.product_id IS NULL AND oi.base_price > 0
      GROUP BY oi.product_name
    ''');
  }

  /// Возвращает список клиентов, в чьих заказах есть позиция с указанным
  /// названием и ещё не привязанным product_id.
  /// Вызывать ДО relinkOrderItems (пока product_id IS NULL).
  Future<List<String>> getOrdersByProductName(String productName) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT DISTINCT o.client_name 
      FROM order_items oi
      JOIN orders o ON oi.order_id = o.id
      WHERE oi.product_name = ? AND oi.product_id IS NULL
    ''', [productName]);
    return rows.map((r) => r['client_name'] as String).toList();
}

/// Возвращает карту «имя препарата → список клиентов», одним запросом.
Future<Map<String, List<String>>> getAllUnlinkedOrdersByProduct() async {
  final db = await database;
  final rows = await db.rawQuery('''
    SELECT oi.product_name, o.client_name
    FROM order_items oi
    JOIN orders o ON oi.order_id = o.id
    WHERE oi.product_id IS NULL
  ''');
  final result = <String, List<String>>{};
  for (var r in rows) {
    final name = r['product_name'] as String;
    result.putIfAbsent(name, () => []).add(r['client_name'] as String);
  }
  return result;
}


}// class DatabaseHelper