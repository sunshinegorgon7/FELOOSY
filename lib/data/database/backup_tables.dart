import 'package:sqflite/sqflite.dart';
import 'database_helper.dart';

/// Single source of truth for what a backup contains — used by both the Google
/// Drive backup and the local export, so a new table only has to be added here.
///
/// Listed parent-first: restore inserts in this order and deletes in reverse.
/// Deliberately excluded: `processed_sms` (device-local dedup ledger) and
/// `ai_analysis_cache` (derived, rebuilt on demand).
const kBackupTables = <String>[
  'app_settings',
  'accounts',
  'categories',
  'budgets',
  'transactions',
  'recurring_rules',
  'sms_rules',
  'sms_rule_accounts',
  'sms_suggestion_feedback',
];

/// Reads every backup table, each ordered by a stable key so the result can
/// also be hashed deterministically.
Future<Map<String, List<Map<String, Object?>>>> dumpBackupTables(
    DatabaseExecutor db) async {
  const orderBy = {
    'transactions': 'uuid',
    'categories': 'uuid',
    'recurring_rules': 'uuid',
  };
  return {
    for (final table in kBackupTables)
      table: await db.query(table, orderBy: orderBy[table] ?? 'id'),
  };
}

/// Replaces local data with [tables] inside [txn].
///
/// Only tables present in [tables] are replaced — an older backup that predates
/// e.g. `recurring_rules` leaves the local rules alone rather than wiping them.
/// Row keys that don't exist as columns in this schema are dropped, so a backup
/// taken on a database with a since-removed column (e.g. the legacy
/// `sms_rules.account_id` on upgraded installs) still restores cleanly.
Future<void> restoreBackupTables(
  Transaction txn,
  Map<String, dynamic> tables,
) async {
  final present = kBackupTables.where(tables.containsKey).toList();
  for (final table in present.reversed) {
    await txn.delete(table);
  }
  for (final table in present) {
    final columns = await _columnsOf(txn, table);
    for (final row in (tables[table] as List<dynamic>? ?? const [])) {
      final filtered = <String, Object?>{
        for (final e in (row as Map).entries)
          if (columns.contains(e.key)) e.key as String: e.value,
      };
      await txn.insert(table, filtered,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
  // Backups made by older versions lack data that later upgrades added.
  await DatabaseHelper.insertMissingBuiltInCategories(txn);
  await DatabaseHelper.backfillCarryOverStart(txn);
  await repairOrphanedAccountRefs(txn);
}

/// When this data set began: built-in categories are created with the database
/// and come back with their original dates on restore.
Future<int> databaseCreatedAt(DatabaseExecutor db) async =>
    Sqflite.firstIntValue(
        await db.rawQuery('SELECT MIN(created_at) FROM categories')) ??
    0;

/// Makes sure every account id referenced by data rows exists.
///
/// Old local exports carried no `accounts` table, so importing one on a fresh
/// device left transactions pointing at wallets that don't exist — invisible in
/// every screen. For each missing id this creates a placeholder wallet (in the
/// app's default currency) that the user can rename, instead of merging
/// separate wallets together. Orphaned SMS-rule links are simply dropped: the
/// rule then falls back to the favorite wallet, which is its existing behaviour.
Future<int> repairOrphanedAccountRefs(DatabaseExecutor db) async {
  final missing = await db.rawQuery('''
    SELECT DISTINCT account_id AS id FROM (
      SELECT account_id FROM transactions
      UNION SELECT account_id FROM budgets
      UNION SELECT account_id FROM recurring_rules
    ) WHERE account_id NOT IN (SELECT id FROM accounts)
    ORDER BY account_id
  ''');

  if (missing.isNotEmpty) {
    final settings = (await db.query('app_settings', limit: 1)).firstOrNull;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final row in missing) {
      final id = row['id'] as int;
      await db.insert('accounts', {
        'id': id,
        'name': 'Wallet $id',
        'currency_code': settings?['currency_code'] ?? 'AED',
        'currency_symbol': settings?['currency_symbol'] ?? 'AED',
        'currency_symbol_leading': settings?['currency_symbol_leading'] ?? 0,
        'default_monthly_budget': null,
        'is_favorite': 0,
        'created_at': now,
        'updated_at': now,
      });
    }
  }

  await db.delete(
    'sms_rule_accounts',
    where: 'account_id NOT IN (SELECT id FROM accounts) '
        'OR sms_rule_id NOT IN (SELECT id FROM sms_rules)',
  );
  return missing.length;
}

Future<Set<String>> _columnsOf(DatabaseExecutor db, String table) async {
  final info = await db.rawQuery('PRAGMA table_info($table)');
  return {for (final c in info) c['name'] as String};
}
