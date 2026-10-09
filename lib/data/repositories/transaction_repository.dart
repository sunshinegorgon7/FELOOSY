import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;
import '../../domain/entities/budget_period.dart';
import '../database/database_helper.dart';
import '../models/transaction.dart' as model;

class DescriptionSuggestion {
  final String description;
  final String categoryUuid;
  const DescriptionSuggestion(
      {required this.description, required this.categoryUuid});
}

class TransactionRepository {
  final DatabaseHelper _db;
  TransactionRepository(this._db);

  Future<List<model.Transaction>> getForPeriod(
      DateTime start, DateTime end, {int? accountId}) async {
    final db = await _db.database;
    final rows = await db.query(
      'transactions',
      where: accountId == null
          ? 'transaction_date >= ? AND transaction_date <= ?'
          : 'transaction_date >= ? AND transaction_date <= ? AND account_id = ?',
      whereArgs: accountId == null
          ? [
              start.millisecondsSinceEpoch,
              end.millisecondsSinceEpoch,
            ]
          : [
              start.millisecondsSinceEpoch,
              end.millisecondsSinceEpoch,
              accountId,
            ],
      orderBy: 'transaction_date DESC',
    );
    return rows.map(model.Transaction.fromMap).toList();
  }

  Future<model.Transaction?> getByUuid(String uuid) async {
    final db = await _db.database;
    final rows =
        await db.query('transactions', where: 'uuid = ?', whereArgs: [uuid]);
    return rows.isEmpty ? null : model.Transaction.fromMap(rows.first);
  }

  /// True when a transaction with the same account, amount and category already
  /// exists within ±[window] of [around]. With [manualOnly], only rows the user
  /// typed in count — used by live SMS auto-creation so a second real purchase
  /// of the same amount isn't mistaken for a duplicate of an earlier SMS one.
  Future<bool> hasSimilarRecent({
    required int accountId,
    required double amount,
    required String categoryUuid,
    required DateTime around,
    Duration window = const Duration(days: 3),
    bool manualOnly = false,
  }) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) as c FROM transactions '
      'WHERE account_id = ? AND amount = ? AND category_uuid = ? '
      'AND transaction_date >= ? AND transaction_date <= ?'
      "${manualOnly ? " AND source = 'manual'" : ''}",
      [
        accountId,
        amount,
        categoryUuid,
        around.subtract(window).millisecondsSinceEpoch,
        around.add(window).millisecondsSinceEpoch,
      ],
    );
    return (rows.first['c'] as int? ?? 0) > 0;
  }

  Future<model.Transaction> insert(model.Transaction tx) async {
    final db = await _db.database;
    final id = await db.insert('transactions', tx.toMap());
    return model.Transaction(
      id: id,
      uuid: tx.uuid,
      accountId: tx.accountId,
      amount: tx.amount,
      type: tx.type,
      description: tx.description,
      categoryUuid: tx.categoryUuid,
      transactionDate: tx.transactionDate,
      createdAt: tx.createdAt,
      updatedAt: tx.updatedAt,
      source: tx.source,
    );
  }

  /// Inserts [tx] unless a row with the same uuid already exists.
  /// Returns true when a row was actually inserted.
  Future<bool> insertIfAbsent(model.Transaction tx) async {
    final db = await _db.database;
    final id = await db.insert(
      'transactions',
      tx.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return id > 0;
  }

  Future<void> save(model.Transaction tx) async {
    final db = await _db.database;
    await db.update(
      'transactions',
      tx.toMap(),
      where: 'uuid = ?',
      whereArgs: [tx.uuid],
    );
  }

  Future<void> delete(String uuid) async {
    final db = await _db.database;
    await db.delete('transactions', where: 'uuid = ?', whereArgs: [uuid]);
  }

  Future<List<model.Transaction>> getAll({int? accountId}) async {
    final db = await _db.database;
    final rows = await db.query(
      'transactions',
      where: accountId == null ? null : 'account_id = ?',
      whereArgs: accountId == null ? null : [accountId],
      orderBy: 'transaction_date DESC',
    );
    return rows.map(model.Transaction.fromMap).toList();
  }

  /// Distinct transaction dates only — enough to tell which periods have data,
  /// without loading and parsing every row.
  Future<List<DateTime>> getDistinctDates({int? accountId}) async {
    final db = await _db.database;
    final rows = await db.query(
      'transactions',
      columns: ['transaction_date'],
      distinct: true,
      where: accountId == null ? null : 'account_id = ?',
      whereArgs: accountId == null ? null : [accountId],
    );
    return [
      for (final r in rows)
        DateTime.fromMillisecondsSinceEpoch(r['transaction_date'] as int),
    ];
  }

  /// Returns up to 8 distinct descriptions containing [query] (case-insensitive).
  ///
  /// Each suggestion is paired with the category from the latest transaction
  /// for that normalized description (ordered by `created_at DESC, id DESC`).
  Future<List<DescriptionSuggestion>> getDescriptionSuggestions(
      String query) async {
    if (query.trim().isEmpty) return [];
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      WITH ranked AS (
        SELECT
          id,
          description,
          category_uuid,
          created_at,
          LOWER(description) AS normalized_description,
          ROW_NUMBER() OVER (
            PARTITION BY LOWER(description)
            ORDER BY created_at DESC, id DESC
          ) AS row_num
        FROM transactions
        WHERE LOWER(description) LIKE LOWER(?) AND source != 'carryover'
      )
      SELECT description, category_uuid
      FROM ranked
      WHERE row_num = 1
      ORDER BY created_at DESC, id DESC
      LIMIT 8
      ''',
      ['%${query.trim()}%'],
    );
    return rows
        .map((r) => DescriptionSuggestion(
              description: r['description'] as String,
              categoryUuid: r['category_uuid'] as String,
            ))
        .toList();
  }

  /// Atomically brings the stored carry-over rows for [accountId] in line with
  /// a fresh chain calculation, one entry per period from the anchor onwards.
  ///
  /// Per period: inserts the row if absent, corrects amount/type/date in place
  /// if drifted, deletes it if the entry's amount is zero, and removes any
  /// extra rows (e.g. left behind when month_start_day changed and two old
  /// period starts now fall inside one period). Rows dated before
  /// [anchorStart] are removed. One DB transaction for the whole chain, so
  /// concurrent provider builds can't interleave writes.
  /// Returns true when the DB was actually changed.
  Future<bool> syncCarryOverChain({
    required int accountId,
    required DateTime anchorStart,
    required List<({BudgetPeriod period, model.Transaction tx})> entries,
  }) async {
    final db = await _db.database;
    var changed = false;
    await db.transaction((txn) async {
      final stale = await txn.delete(
        'transactions',
        where: "account_id = ? AND source = 'carryover' AND transaction_date < ?",
        whereArgs: [accountId, anchorStart.millisecondsSinceEpoch],
      );
      if (stale > 0) changed = true;

      for (final (:period, :tx) in entries) {
        final rows = await txn.query(
          'transactions',
          where: "account_id = ? AND source = 'carryover' "
              'AND transaction_date >= ? AND transaction_date <= ?',
          whereArgs: [
            accountId,
            period.start.millisecondsSinceEpoch,
            period.end.millisecondsSinceEpoch,
          ],
          orderBy: 'id',
        );
        final keep = tx.amount == 0 ? 0 : 1;
        for (final extra in rows.skip(keep)) {
          await txn.delete('transactions',
              where: 'id = ?', whereArgs: [extra['id']]);
          changed = true;
        }
        if (keep == 0) continue;

        if (rows.isEmpty) {
          await txn.insert('transactions', tx.toMap());
          changed = true;
          continue;
        }
        final existing = model.Transaction.fromMap(rows.first);
        final upToDate = existing.amount == tx.amount &&
            existing.type == tx.type &&
            existing.transactionDate == tx.transactionDate;
        if (!upToDate) {
          await txn.update(
            'transactions',
            {
              'amount': tx.amount,
              'type': tx.type.name,
              'transaction_date': tx.transactionDate.millisecondsSinceEpoch,
              'updated_at': tx.updatedAt.millisecondsSinceEpoch,
            },
            where: 'id = ?',
            whereArgs: [existing.id],
          );
          changed = true;
        }
      }
    });
    return changed;
  }

  Future<int> deleteCarryOversForAccount(int accountId) async {
    final db = await _db.database;
    return db.delete(
      'transactions',
      where: "account_id = ? AND source = 'carryover'",
      whereArgs: [accountId],
    );
  }

  Future<int> count() async {
    final db = await _db.database;
    final rows = await db.rawQuery('SELECT COUNT(*) as c FROM transactions');
    return rows.first['c'] as int? ?? 0;
  }

  /// Transactions in [start]..[end] for the free-tier monthly limit.
  /// System carry-over rows are not the user's entries and don't count.
  Future<int> countUserEnteredForPeriod(
      DateTime start, DateTime end, int accountId) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) as c FROM transactions '
      "WHERE account_id = ? AND source != 'carryover' "
      'AND transaction_date >= ? AND transaction_date <= ?',
      [accountId, start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return rows.first['c'] as int? ?? 0;
  }

  /// Returns category UUIDs ordered by transaction frequency (most used first).
  Future<List<String>> getMostUsedCategoryUuids({int limit = 4, int? accountId}) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''
      SELECT category_uuid, COUNT(*) as cnt
      FROM transactions
      WHERE source != 'carryover'${accountId == null ? '' : ' AND account_id = ?'}
      GROUP BY category_uuid
      ORDER BY cnt DESC
      LIMIT ?
      ''',
      accountId == null ? [limit] : [accountId, limit],
    );
    return rows.map((r) => r['category_uuid'] as String).toList();
  }
}
