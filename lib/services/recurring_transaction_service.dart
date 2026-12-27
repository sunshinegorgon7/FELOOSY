import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart' show DateUtils;
import 'package:uuid/uuid.dart';
import '../data/models/account.dart';
import '../data/models/recurring_rule.dart';
import '../data/models/transaction.dart';
import '../data/repositories/account_repository.dart';
import '../data/repositories/budget_repository.dart';
import '../data/repositories/recurring_rule_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/transaction_repository.dart';

class RecurringTransactionService {
  static const _uuid = Uuid();

  /// The generation pass currently in flight, if any. App start and every
  /// resume both trigger generation; without this guard two overlapping passes
  /// read the same `last_generated_date` and both insert the same occurrences.
  static Future<void>? _inFlight;

  static Future<void> generatePending({
    required TransactionRepository txRepo,
    required RecurringRuleRepository ruleRepo,
    required AccountRepository accountRepo,
    required BudgetRepository budgetRepo,
    required SettingsRepository settingsRepo,
  }) {
    return _inFlight ??= _generateAll(
            txRepo, ruleRepo, accountRepo, budgetRepo, settingsRepo)
        .whenComplete(() => _inFlight = null);
  }

  static Future<void> _generateAll(
    TransactionRepository txRepo,
    RecurringRuleRepository ruleRepo,
    AccountRepository accountRepo,
    BudgetRepository budgetRepo,
    SettingsRepository settingsRepo,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final rules = await ruleRepo.getActive();
    if (rules.isEmpty) return;
    final accounts = {for (final a in await accountRepo.getAll()) a.id: a};
    final monthStartDay = (await settingsRepo.get()).monthStartDay;
    for (final rule in rules) {
      await _generateForRule(rule, today, txRepo, ruleRepo, budgetRepo,
          accounts[rule.accountId], monthStartDay);
    }
  }

  /// Deterministic UUID for one occurrence of a rule. Re-running generation
  /// for the same (rule, date) — e.g. after the app was killed before
  /// `last_generated_date` was saved — produces the same UUID, and the UNIQUE
  /// constraint on transactions.uuid turns the repeat into a no-op.
  @visibleForTesting
  static String occurrenceUuid(String ruleUuid, DateTime date) {
    final d = DateUtils.dateOnly(date);
    return _uuid.v5(
      Namespace.url.value,
      'feloosy:recurring:$ruleUuid:${d.year}-${d.month}-${d.day}',
    );
  }

  static Future<void> _generateForRule(
    RecurringRule rule,
    DateTime today,
    TransactionRepository txRepo,
    RecurringRuleRepository ruleRepo,
    BudgetRepository budgetRepo,
    Account? account,
    int globalMonthStartDay,
  ) async {
    // Seed cursor just before startDate when no occurrences have been generated,
    // so the first call to nextOccurrenceAfter produces startDate itself.
    final start = DateUtils.dateOnly(rule.startDate);
    DateTime cursor = rule.lastGeneratedDate != null
        ? DateUtils.dateOnly(rule.lastGeneratedDate!)
        : DateTime(start.year, start.month, start.day - 1);

    DateTime? lastGenerated;

    while (true) {
      final next = nextOccurrenceAfter(cursor, rule.frequency, rule.startDate);
      if (next.isAfter(today)) break;

      final now = DateTime.now();
      if (account != null) {
        await budgetRepo.ensureForDate(account, next,
            globalMonthStartDay: globalMonthStartDay);
      }
      await txRepo.insertIfAbsent(
        Transaction(
          uuid: occurrenceUuid(rule.uuid, next),
          accountId: rule.accountId,
          amount: rule.amount,
          type: rule.type == 'income'
              ? TransactionType.income
              : TransactionType.expense,
          description: rule.description,
          categoryUuid: rule.categoryUuid,
          transactionDate: next,
          createdAt: now,
          updatedAt: now,
          source: 'recurring:${rule.uuid}',
        ),
      );
      cursor = next;
      lastGenerated = next;
    }

    if (lastGenerated != null) {
      await ruleRepo.updateLastGeneratedDate(rule.uuid, lastGenerated);
    }
  }

  /// Returns the next occurrence date strictly after [cursor], anchored to
  /// [startDate]'s day-of-month for monthly/annual frequencies.
  ///
  /// Day arithmetic uses the DateTime constructor (`day + 1`), never
  /// `add(Duration(days: 1))`: a Duration is exactly 24h, so across a DST
  /// fall-back (a 25h day) midnight + 24h lands at 23:00 the same day and the
  /// cursor never advances — an infinite loop of duplicate inserts.
  @visibleForTesting
  static DateTime nextOccurrenceAfter(
    DateTime cursor,
    RecurringFrequency frequency,
    DateTime startDate,
  ) {
    final c = DateUtils.dateOnly(cursor);
    switch (frequency) {
      case RecurringFrequency.daily:
        return DateTime(c.year, c.month, c.day + 1);

      case RecurringFrequency.weekly:
        return DateTime(c.year, c.month, c.day + 7);

      case RecurringFrequency.monthly:
        // Advance month by month from startDate until we pass cursor.
        DateTime candidate = DateUtils.dateOnly(startDate);
        while (!candidate.isAfter(c)) {
          candidate = _clampToMonth(
              candidate.year, candidate.month + 1, startDate.day);
        }
        return candidate;

      case RecurringFrequency.annually:
        DateTime candidate = DateUtils.dateOnly(startDate);
        while (!candidate.isAfter(c)) {
          candidate = _clampToMonth(
              candidate.year + 1, startDate.month, startDate.day);
        }
        return candidate;
    }
  }

  /// Returns a date clamped to the last day of the given month, so that
  /// day=31 in a 28-day month becomes day=28 rather than overflowing.
  static DateTime _clampToMonth(int year, int month, int day) {
    // Normalise month overflow (e.g. month=13 → year+1, month=1).
    final normalised = DateTime(year, month, 1);
    final lastDay = DateTime(normalised.year, normalised.month + 1, 0).day;
    return DateTime(
        normalised.year, normalised.month, day.clamp(1, lastDay));
  }
}
