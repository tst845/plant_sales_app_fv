// lib/main.dart
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'dart:async';
import 'dart:io';      
import 'dart:ui';                    

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'utils/app_logger.dart';
import 'database/database_helper.dart';
import 'models/order.dart';
import 'screens/calculator_manager.dart';
import 'screens/calculator_screen.dart';
import 'screens/catalog_screen.dart';
import 'screens/order_manager.dart';
import 'screens/orders_screen.dart';
import 'screens/settings_screen.dart';

import 'screens/analog_screen.dart';
import 'screens/analog_manager.dart';

import 'services/file_format_detector.dart';
import 'services/order_import_service.dart';
import 'services/share_intent_service.dart';
import 'widgets/import_wizard_dialog.dart';

import 'services/file_format_detector.dart';
import 'screens/need_import_handler.dart'; 

final ValueNotifier<int> mainScreenTabNotifier = ValueNotifier<int>(0);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Инициализируем логгер
  await AppLogger().init();

  // Перехват ошибок Flutter-фреймворка
  FlutterError.onError = (details) {
    AppLogger().e(
      'FlutterError: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
    FlutterError.presentError(details); // Показываем стандартную ошибку
  };

  // Перехват асинхронных ошибок
  PlatformDispatcher.instance.onError = (error, stack) {
    AppLogger().e('PlatformDispatcher Error', error: error, stackTrace: stack);
    return true; // Ошибка обработана
  };

  // Ваш существующий код
  await ShareIntentService.instance.initialize();
  final prefs = await SharedPreferences.getInstance();
  bool isFirstRun = prefs.getBool('isFirstRun') ?? true;
  if (isFirstRun) {
    try {
      await DatabaseHelper.instance.insertSampleData();
      await prefs.setBool('isFirstRun', false);
    } catch (e, st) {
      AppLogger().e('insertSampleData error', error: e, stackTrace: st);
      await prefs.setBool('isFirstRun', false);
    }
  }

  runApp(const MyApp());
}



class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Plant Sales',
      builder: (context, child) {
        return MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.0,
          maxScaleFactor: 1.3,
          child: child!,
        );
      },
      theme: ThemeData(
        primarySwatch: Colors.green,
        useMaterial3: true,
      ),
      home: const MainScreen(),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  StreamSubscription? _fileSubscription;
  int _selectedIndex = 0;
  late final List<Widget> _widgetOptions;

  void _tabListener() {
    if (mounted) {
      setState(() => _selectedIndex = mainScreenTabNotifier.value);
    }
  }

  @override
  void initState() {
    super.initState();
    _tabListener();
    mainScreenTabNotifier.addListener(_tabListener);
    _widgetOptions = <Widget>[
      const CatalogScreen(),
      const CalculatorScreen(),
      const OrdersScreen(),
      const AnalogScreen(), 
      const SettingsScreen(),
    ];

    // 1) ГОРЯЧИЙ СТАРТ: приложение уже было открыто.
    _fileSubscription = ShareIntentService.instance.fileStream.listen(
      (path) {
        if (mounted) _handleIncomingFile(path);
      },
    );

    // 2) ХОЛОДНЫЙ СТАРТ: файл, полученный до старта приложения.
    //    Забираем его после первого кадра, чтобы был готов Navigator.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final initial = ShareIntentService.instance.consumeInitialFile();
      if (initial != null && mounted) {
        _handleIncomingFile(initial);
      }
    });
  }

  @override
  void dispose() {
    mainScreenTabNotifier.removeListener(_tabListener);
    _fileSubscription?.cancel();
    super.dispose();
  }

  Future<void> _handleIncomingFile(String path) async {
    final format = await FileFormatDetector.detectFormat(path);
    if (!mounted) return;

    final fileName = path.split(Platform.pathSeparator).last;
    
    String description = 'Файл «$fileName»';
    if (format == FileFormat.catalog) description += ' похож на каталог препаратов.';
    if (format == FileFormat.orders) description += ' похож на резервную копию заказов.';
    if (format == FileFormat.need) description += ' похож на потребность (список для заказа).';
    if (format == FileFormat.unknown) description += '. Тип файла не распознан автоматически.';

    FileFormat selected = format == FileFormat.unknown ? FileFormat.catalog : format;

    final action = await showDialog<FileFormat>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Импорт файла'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(description, style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 16),
              const Text('Что вы хотите импортировать?', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              RadioListTile<FileFormat>(
                title: const Text('Каталог препаратов'),
                subtitle: format == FileFormat.catalog ? const Text('(Рекомендуется)') : null,
                value: FileFormat.catalog,
                groupValue: selected,
                onChanged: (v) => setModalState(() => selected = v!),
                dense: true,
              ),
              RadioListTile<FileFormat>(
                title: const Text('Потребность (список для заказа)'),
                subtitle: format == FileFormat.need ? const Text('(Рекомендуется)') : null,
                value: FileFormat.need,
                groupValue: selected,
                onChanged: (v) => setModalState(() => selected = v!),
                dense: true,
              ),
              RadioListTile<FileFormat>(
                title: const Text('Восстановление заказов'),
                subtitle: format == FileFormat.orders ? const Text('(Рекомендуется)') : null,
                value: FileFormat.orders,
                groupValue: selected,
                onChanged: (v) => setModalState(() => selected = v!),
                dense: true,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, selected),
              child: const Text('Продолжить'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || action == null) return;

    // Перенаправляем в нужный обработчик
    if (action == FileFormat.catalog) {
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => ImportWizardDialog(initialFilePath: path),
      );
    } else if (action == FileFormat.orders) {
      await OrderImportService.importOrders(context, filePath: path);
    } else if (action == FileFormat.need) {
      await NeedImportHandler.start(context, filePath: path);
    }
  }

  void _onItemTapped(int index) {
    mainScreenTabNotifier.value = index;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: _widgetOptions,
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        items: <BottomNavigationBarItem>[
          const BottomNavigationBarItem(
            icon: Icon(Icons.list_alt),
            label: 'Каталог',
          ),
          BottomNavigationBarItem(
            icon: ValueListenableBuilder<List<CalcItem>>(
              valueListenable: CalculatorManager.instance.items,
              builder: (context, items, child) {
                return Badge(
                  isLabelVisible: items.isNotEmpty,
                  label: Text('${items.length}'),
                  child: const Icon(Icons.calculate),
                );
              },
            ),
            label: 'Расчет',
          ),
          BottomNavigationBarItem(
            icon: ValueListenableBuilder<Order?>(
              valueListenable: OrderManager.instance.activeOrder,
              builder: (context, activeOrder, child) {
                return Badge(
                  isLabelVisible: activeOrder != null,
                  smallSize: 10,
                  backgroundColor: Colors.orange,
                  child: const Icon(Icons.receipt_long),
                );
              },
            ),
            label: 'Заказы',
          ),
          BottomNavigationBarItem(
            icon: ValueListenableBuilder<List<AnalogTarget>>(
              valueListenable: AnalogManager.instance.targets,
              builder: (context, targets, child) {
                return Badge(
                  isLabelVisible: targets.isNotEmpty,
                  label: Text('${targets.length}'),
                  backgroundColor: Colors.purple,
                  child: const Icon(Icons.swap_horiz),
                );
              },
            ),
            label: 'Аналоги',
          ),
          
          const BottomNavigationBarItem(
            icon: Icon(Icons.settings),
            label: 'Настройки',
          ),
        ],
        currentIndex: _selectedIndex,
        selectedItemColor: Colors.green.shade600,
        unselectedItemColor: Colors.grey,
        onTap: _onItemTapped,
      ),
    );
  }
}