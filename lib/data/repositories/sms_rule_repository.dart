import '../database/database_helper.dart';
import '../models/sms_rule.dart';

class SmsRuleRepository {
  final DatabaseHelper _db;
  SmsRuleRepository(this._db);

  Future<List<SmsRule>> getAll() async {
    final db = await _db.database;
    final rows = await db.query('sms_rules', orderBy: 'created_at ASC');
    // One query for all links instead of one per rule — runs on every SMS.
    final accountIdsByRule = <int, List<int>>{};
    for (final link in await db.query('sms_rule_accounts',
        columns: ['sms_rule_id', 'account_id'], orderBy: 'id')) {
      (accountIdsByRule[link['sms_rule_id'] as int] ??= [])
          .add(link['account_id'] as int);
    }
    return [
      for (final row in rows)
        SmsRule.fromMap(row,
            accountIds: accountIdsByRule[row['id'] as int] ?? []),
    ];
  }

  Future<SmsRule?> getById(int id) async {
    final db = await _db.database;
    final rows = await db.query('sms_rules', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    final accountRows = await db.query(
      'sms_rule_accounts',
      columns: ['account_id'],
      where: 'sms_rule_id = ?',
      whereArgs: [id],
    );
    final accountIds = accountRows.map((r) => r['account_id'] as int).toList();
    return SmsRule.fromMap(rows.first, accountIds: accountIds);
  }

  Future<SmsRule> insert(SmsRule rule) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final id = await txn.insert('sms_rules', rule.toMap());
      for (final accountId in rule.accountIds) {
        await txn.insert('sms_rule_accounts', {
          'sms_rule_id': id,
          'account_id': accountId,
        });
      }
      return SmsRule.fromMap(
        {...rule.toMap(), 'id': id},
        accountIds: rule.accountIds,
      );
    });
  }

  Future<void> update(SmsRule rule) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.update(
        'sms_rules',
        rule.toMap(),
        where: 'id = ?',
        whereArgs: [rule.id],
      );
      await txn.delete(
        'sms_rule_accounts',
        where: 'sms_rule_id = ?',
        whereArgs: [rule.id],
      );
      for (final accountId in rule.accountIds) {
        await txn.insert('sms_rule_accounts', {
          'sms_rule_id': rule.id,
          'account_id': accountId,
        });
      }
    });
  }

  Future<void> delete(int id) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.delete('sms_rule_accounts', where: 'sms_rule_id = ?', whereArgs: [id]);
      await txn.delete('sms_rules', where: 'id = ?', whereArgs: [id]);
    });
  }
}
