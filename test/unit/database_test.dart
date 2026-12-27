import 'dart:io';

import 'package:feloosy/app/app_flavor.dart';
import 'package:feloosy/data/database/backup_tables.dart';
import 'package:feloosy/data/database/database_helper.dart';
import 'package:feloosy/data/models/recurring_rule.dart';
import 'package:feloosy/providers/accounts_provider.dart';
import 'package:feloosy/providers/database_provider.dart';
import 'package:feloosy/providers/insights_provider.dart';
import 'package:feloosy/providers/recurring_rules_provider.dart';
import 'package:feloosy/providers/settings_provider.dart';
import 'package:feloosy/services/recurring_transaction_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Map<String, Set<String>>> _schema(Database db) async => {
      for (final t in await db.query('sqlite_master',
          where: "type = 'table' AND name NOT LIKE 'sqlite_%'"))
        t['name'] as String: {
          for (final c in await db.rawQuery('PRAGMA table_info(${t['name']})'))
            c['name'] as String,
        },
    };

/// Runs against a real SQLite database created by DatabaseHelper.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Database db;
  late ProviderContainer container;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('feloosy_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppFlavor.initialize(Flavor.dev);
    db = await DatabaseHelper.instance.database;
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await DatabaseHelper.instance.close();
    await dir.delete(recursive: true);
  });

  Map<String, Object?> tx(String uuid, DateTime date, String source) => {
        'uuid': uuid,
        'account_id': 1,
        'amount': 10.0,
        'type': 'expense',
        'description': uuid,
        'category_uuid': 'c',
        'transaction_date': date.millisecondsSinceEpoch,
        'created_at': 0,
        'updated_at': 0,
        'source': source,
      };

  test('restoring a pre-v33 backup anchors carry-over and adds new categories',
      () async {
    final first = DateTime(2026, 2);
    await db.insert('transactions', tx('co1', first, 'carryover'));
    await db.insert(
        'transactions', tx('co2', DateTime(2026, 3), 'carryover'));
    await db.update('accounts', {'carry_over_enabled': 1});
    final categoryCount = (await db.query('categories')).length;

    // The same data as an old version would have written it.
    final dump = await dumpBackupTables(db);
    final old = <String, dynamic>{
      ...dump,
      'accounts': [
        for (final a in dump['accounts']!) {...a}..remove('carry_over_start'),
      ],
      'categories': [
        {...dump['categories']!.first, 'name': 'Renamed', 'created_at': 5},
      ],
    };
    await db.transaction((txn) => restoreBackupTables(txn, old));

    final account = (await db.query('accounts')).single;
    expect(account['carry_over_start'], first.millisecondsSinceEpoch);
    final categories = await db.query('categories');
    expect(categories, hasLength(categoryCount));
    expect(categories.where((c) => c['name'] == 'Renamed'), hasLength(1));
    // Restored data keeps its age, so auto-backup is allowed again.
    expect(await databaseCreatedAt(db), 5);
  });

  test('a version 1 database upgrades to the current schema', () async {
    final columns = await _schema(db);
    await DatabaseHelper.instance.close();
    final path = '${dir.path}/${AppFlavor.databaseName}';
    await databaseFactory.deleteDatabase(path);

    // Layout of the first release (commit 0a74d8b).
    final v1 = await openDatabase(path, version: 1, onCreate: (d, _) async {
      await d.execute('CREATE TABLE budgets (id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'year INTEGER NOT NULL, month INTEGER NOT NULL, amount REAL NOT NULL, '
          'currency_code TEXT NOT NULL, created_at INTEGER NOT NULL, '
          'updated_at INTEGER NOT NULL, UNIQUE(year, month))');
      await d.execute('CREATE TABLE transactions (id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'uuid TEXT NOT NULL UNIQUE, amount REAL NOT NULL, type TEXT NOT NULL, '
          'description TEXT NOT NULL, category_uuid TEXT NOT NULL, '
          'transaction_date INTEGER NOT NULL, created_at INTEGER NOT NULL, '
          'updated_at INTEGER NOT NULL)');
      await d.execute('CREATE TABLE categories (id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'uuid TEXT NOT NULL UNIQUE, name TEXT NOT NULL, color_value INTEGER NOT NULL, '
          'icon_code_point INTEGER NOT NULL, icon_font_family TEXT NOT NULL, '
          'is_custom INTEGER NOT NULL DEFAULT 0, is_active INTEGER NOT NULL DEFAULT 1, '
          'sort_order INTEGER NOT NULL, created_at INTEGER NOT NULL)');
      await d.execute('CREATE TABLE app_settings (id INTEGER PRIMARY KEY, '
          "currency_code TEXT NOT NULL DEFAULT 'AED', currency_symbol TEXT NOT NULL DEFAULT 'AED', "
          'currency_symbol_leading INTEGER NOT NULL DEFAULT 0, month_start_day INTEGER NOT NULL DEFAULT 1, '
          "theme_mode TEXT NOT NULL DEFAULT 'system', google_backup_enabled INTEGER NOT NULL DEFAULT 0, "
          'last_backup_at INTEGER, updated_at INTEGER NOT NULL)');
      await d.insert('app_settings', {'id': 1, 'currency_code': 'KWD', 'updated_at': 0});
      await d.insert('categories', {
        'uuid': 'random-old-uuid', 'name': 'Groceries', 'color_value': 1,
        'icon_code_point': 1, 'icon_font_family': 'MaterialIcons',
        'sort_order': 0, 'created_at': 0,
      });
      await d.insert('transactions', {
        ...tx('t1', DateTime(2026, 4, 20), 'manual')
          ..remove('account_id')
          ..remove('source'),
        'category_uuid': 'random-old-uuid',
      });
    });
    await v1.close();

    final upgraded = await DatabaseHelper.instance.database;

    // Every column a fresh install has must exist after upgrading.
    final after = await _schema(upgraded);
    for (final table in columns.keys) {
      expect(after[table], containsAll(columns[table]!), reason: table);
    }
    final t = (await upgraded.query('transactions')).single;
    expect(t['amount'], 10.0);
    expect(t['category_uuid'], '00000000-0000-0000-0000-000000000001');
    final account = (await upgraded.query('accounts')).single;
    expect(account['id'], t['account_id']);
    expect(account['currency_code'], 'KWD');
  });

  test('recurring entries lock the budget, so a new default keeps old months',
      () async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month - 2, 1);
    await db.update('accounts', {'default_monthly_budget': 1000.0});
    await container.read(recurringRulesProvider.notifier).add(RecurringRule(
          uuid: 'r',
          accountId: 1,
          amount: 10,
          type: 'expense',
          description: 'Rent',
          categoryUuid: 'c',
          frequency: RecurringFrequency.monthly,
          startDate: start,
          isActive: true,
          createdAt: start,
          updatedAt: start,
        ));
    Future<void> generate() => RecurringTransactionService.generatePending(
          txRepo: container.read(transactionRepositoryProvider),
          ruleRepo: container.read(recurringRuleRepositoryProvider),
          accountRepo: container.read(accountRepositoryProvider),
          budgetRepo: container.read(budgetRepositoryProvider),
          settingsRepo: container.read(settingsRepositoryProvider),
        );
    await generate();
    await db.update('accounts', {'default_monthly_budget': 2000.0});
    await generate();

    expect(await db.query('transactions'), hasLength(3));
    expect((await db.query('budgets')).map((b) => b['amount']),
        [1000.0, 1000.0, 1000.0]);
  });

  test('saving settings keeps last_backup_at', () async {
    await container.read(settingsProvider.future);
    await db.update('app_settings', {'last_backup_at': 42}); // backup service
    await container
        .read(settingsProvider.notifier)
        .setGoogleBackupEnabled(true);
    final row = (await db.query('app_settings')).single;
    expect(row['last_backup_at'], 42);
    expect(row['google_backup_enabled'], 1);
  });

  test('insights ignore carry-over', () async {
    final today = DateTime.now();
    await db.insert('budgets', {
      'account_id': 1, 'year': today.year, 'month': today.month,
      'amount': 5.0, 'currency_code': 'AED', 'created_at': 0, 'updated_at': 0,
    });
    await db.insert('transactions', tx('co', today, 'carryover'));
    await container.read(accountsProvider.future);
    container.read(selectedHomeAccountIdProvider.notifier).select(1);
    final sub = container.listen(insightsProvider, (_, _) {});
    final texts = (await container.read(insightsProvider.future))
        .map((i) => i.text);
    sub.close();
    expect(texts, isNot(contains('Budget exceeded')));
  });

  test('stopFrom ends the rule and keeps earlier transactions', () async {
    final jan = DateTime(2026, 1, 5);
    final notifier = container.read(recurringRulesProvider.notifier);
    await notifier.add(RecurringRule(
      uuid: 'r',
      accountId: 1,
      amount: 10,
      type: 'expense',
      description: 'Rent',
      categoryUuid: 'c',
      frequency: RecurringFrequency.monthly,
      startDate: jan,
      isActive: true,
      createdAt: jan,
      updatedAt: jan,
    ));
    for (var m = 1; m <= 3; m++) {
      await db.insert(
          'transactions', tx('t$m', DateTime(2026, m, 5), 'recurring:r'));
    }

    await notifier.stopFrom('r', DateTime(2026, 2, 5));

    expect((await db.query('transactions')).map((t) => t['uuid']), ['t1']);
    expect((await container.read(recurringRulesProvider.future)).single.isActive,
        isFalse);
  });

  test('a new wallet default replaces only the current period\'s 0 budget',
      () async {
    final now = DateTime.now();
    final last = DateTime(now.year, now.month - 1);
    for (final d in [now, last]) {
      await db.insert('budgets', {
        'account_id': 1,
        'year': d.year,
        'month': d.month,
        'amount': 0.0,
        'currency_code': 'AED',
        'created_at': 0,
        'updated_at': 0,
      });
    }
    final account = (await container.read(accountsProvider.future)).single;

    await container
        .read(accountsProvider.notifier)
        .save(account.copyWith(defaultMonthlyBudget: 5000));

    final budgets = await db.query('budgets', orderBy: 'year, month');
    expect(budgets.map((b) => b['amount']), [0.0, 5000.0]);
  });
}
