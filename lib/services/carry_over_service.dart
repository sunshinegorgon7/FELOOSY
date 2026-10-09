import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uuid/uuid.dart';
import '../core/constants/default_categories.dart';
import '../core/utils/month_calculator.dart';
import '../data/models/account.dart';
import '../data/models/transaction.dart';
import '../data/repositories/account_repository.dart';
import '../data/repositories/budget_repository.dart';
import '../data/repositories/transaction_repository.dart';
import '../domain/entities/budget_period.dart';

/// One completed period's figures, as input to the carry-over chain.
class CarryOverSource {
  final double budget;
  final double expenses;
  final double income;

  /// True when the period has any non-carry-over transaction.
  final bool hasActivity;

  const CarryOverSource({
    required this.budget,
    required this.expenses,
    required this.income,
    required this.hasActivity,
  });
}

class CarryOverService {
  static const _uuid = Uuid();

  /// Pure chain computation. `result[i]` is the signed carry-over INTO the
  /// period that follows `sources[i]`; the first source is the period before
  /// the anchor, which has no carried-in balance of its own.
  ///
  /// Running balance, not a per-period delta: each step adds the balance it
  /// inherited, so a deficit persists until spending actually catches up.
  /// The two guards preserve the original rules — nothing is carried out of a
  /// period with no activity and no inherited balance, nor out of one with no
  /// budget and no inherited balance.
  ///
  /// Each value is rounded to 3 decimals (the finest ISO 4217 minor unit), so
  /// floating-point residue like 1e-13 never becomes a phantom "0.00" row.
  @visibleForTesting
  static List<double> computeChain(List<CarryOverSource> sources) {
    final out = <double>[];
    var carried = 0.0;
    for (final s in sources) {
      var net = 0.0;
      final hasBalance = carried != 0;
      if ((s.hasActivity || hasBalance) && (s.budget > 0 || hasBalance)) {
        net = carried + s.budget - s.expenses + s.income;
      }
      net = (net * 1000).roundToDouble() / 1000;
      if (net == 0) net = 0; // normalise -0.0
      out.add(net);
      carried = net;
    }
    return out;
  }

  /// Brings every carry-over row for [account] up to date, from the account's
  /// anchor period through the period containing today. Walking the whole
  /// chain on every call means an edit in any past period propagates forward
  /// immediately, and no rows are ever created before the anchor — browsing
  /// history no longer extends the chain backwards.
  ///
  /// Returns true when the DB was actually changed.
  static Future<bool> generateIfNeeded({
    required Account account,
    required int monthStartDay,
    required TransactionRepository txRepo,
    required BudgetRepository budgetRepo,
    required AccountRepository accountRepo,
    DateTime? now,
  }) async {
    final accountId = account.id;
    if (!account.carryOverEnabled || accountId == null) return false;

    final current =
        MonthCalculator.periodContaining(now ?? DateTime.now(), monthStartDay);

    // Read the anchor from the DB, not [account]: the in-memory Account may
    // predate a lazily-set anchor, and re-anchoring to "now" would silently
    // drop the history of the chain.
    var anchorDate = await accountRepo.getCarryOverStart(accountId);
    if (anchorDate == null || anchorDate.isAfter(current.end)) {
      anchorDate = current.start;
      await accountRepo.setCarryOverStart(accountId, anchorDate);
    }
    final anchor = MonthCalculator.periodContaining(anchorDate, monthStartDay);

    // Periods that receive a carry-over: anchor … current.
    final targets = <BudgetPeriod>[anchor];
    while (targets.last.start.isBefore(current.start)) {
      targets.add(MonthCalculator.nextPeriod(targets.last, monthStartDay));
    }
    // Periods the carry-overs are computed from: the one before each target.
    final sourcesPeriods = [
      MonthCalculator.previousPeriod(anchor, monthStartDay),
      ...targets.take(targets.length - 1),
    ];

    final txs = await txRepo.getForPeriod(
      sourcesPeriods.first.start,
      current.end,
      accountId: accountId,
    );
    final sources = <CarryOverSource>[];
    for (final p in sourcesPeriods) {
      final inPeriod = txs.where((t) =>
          !t.isCarryOver &&
          !t.transactionDate.isBefore(p.start) &&
          !t.transactionDate.isAfter(p.end));
      final budget = await budgetRepo.getForPeriod(
        p.budgetYear,
        p.budgetMonth,
        accountId: accountId,
      );
      sources.add(CarryOverSource(
        budget: budget?.amount ?? account.defaultMonthlyBudget ?? 0,
        expenses: inPeriod
            .where((t) => t.type == TransactionType.expense)
            .fold(0.0, (s, t) => s + t.amount),
        income: inPeriod
            .where((t) => t.type == TransactionType.income)
            .fold(0.0, (s, t) => s + t.amount),
        hasActivity: inPeriod.isNotEmpty,
      ));
    }

    final nets = computeChain(sources);
    final ts = DateTime.now();
    return txRepo.syncCarryOverChain(
      accountId: accountId,
      anchorStart: anchor.start,
      entries: [
        for (var i = 0; i < targets.length; i++)
          (
            period: targets[i],
            tx: Transaction(
              uuid: _uuid.v4(),
              accountId: accountId,
              amount: nets[i].abs(),
              type: nets[i] > 0
                  ? TransactionType.income
                  : TransactionType.expense,
              description: 'Budget carry-over',
              categoryUuid: kCarryOverCategoryUuid,
              transactionDate: targets[i].start,
              createdAt: ts,
              updatedAt: ts,
              source: 'carryover',
            ),
          ),
      ],
    );
  }
}
