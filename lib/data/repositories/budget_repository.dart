import 'package:sqflite/sqflite.dart';
import '../../core/utils/month_calculator.dart';
import '../database/database_helper.dart';
import '../models/account.dart';
import '../models/budget.dart';

class BudgetRepository {
  final DatabaseHelper _db;
  BudgetRepository(this._db);

  Future<Budget?> getForPeriod(int year, int month, {required int accountId}) async {
    final db = await _db.database;
    final rows = await db.query(
      'budgets',
      where: 'year = ? AND month = ? AND account_id = ?',
      whereArgs: [year, month, accountId],
    );
    return rows.isEmpty ? null : Budget.fromMap(rows.first);
  }

  Future<List<Budget>> getAll() async {
    final db = await _db.database;
    final rows = await db.query('budgets', orderBy: 'year DESC, month DESC');
    return rows.map(Budget.fromMap).toList();
  }

  Future<Budget> upsert(Budget budget) async {
    final db = await _db.database;
    final id = await db.insert(
      'budgets',
      budget.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return Budget(
      id: id,
      accountId: budget.accountId,
      year: budget.year,
      month: budget.month,
      amount: budget.amount,
      currencyCode: budget.currencyCode,
      createdAt: budget.createdAt,
      updatedAt: budget.updatedAt,
    );
  }

  /// Locks in the wallet's current default as the budget of the period holding
  /// [date], unless that period already has one, so changing the default later
  /// doesn't rewrite it. Call before writing the transaction: a failure here
  /// must not make a retry insert that transaction twice.
  Future<void> ensureForDate(Account account, DateTime date,
      {required int globalMonthStartDay}) async {
    final period = MonthCalculator.periodContaining(
        date, account.monthStartDay ?? globalMonthStartDay);
    final now = DateTime.now();
    final db = await _db.database;
    await db.insert(
      'budgets',
      Budget(
        accountId: account.id!,
        year: period.budgetYear,
        month: period.budgetMonth,
        amount: account.defaultMonthlyBudget ?? 0,
        currencyCode: account.currencyCode,
        createdAt: now,
        updatedAt: now,
      ).toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// Replaces a 0 budget with [amount]. A 0 is never typed in by the user: it is
  /// written when the first transaction arrives before the wallet has a default.
  Future<void> fillZero(int year, int month,
      {required int accountId, required double amount}) async {
    final db = await _db.database;
    await db.update(
      'budgets',
      {
        'amount': amount,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'year = ? AND month = ? AND account_id = ? AND amount = 0',
      whereArgs: [year, month, accountId],
    );
  }

  Future<void> delete(int year, int month, {required int accountId}) async {
    final db = await _db.database;
    await db.delete(
      'budgets',
      where: 'year = ? AND month = ? AND account_id = ?',
      whereArgs: [year, month, accountId],
    );
  }
}
