import '../../data/models/account.dart';
import '../../data/models/app_settings.dart';
import '../../data/models/transaction.dart';
import '../entities/budget_period.dart';
import '../entities/budget_summary.dart';

class BudgetService {
  static BudgetSummary computeSummary({
    required double budgetAmount,
    required List<Transaction> transactions,
    required AppSettings settings,
    required BudgetPeriod period,
    double carryOverAmount = 0.0,
    Account? account,
  }) {
    double totalExpenses = 0;
    double totalIncome = 0;

    for (final tx in transactions) {
      if (tx.type == TransactionType.expense) {
        totalExpenses += tx.amount;
      } else {
        totalIncome += tx.amount;
      }
    }

    return BudgetSummary(
      budgetAmount: budgetAmount,
      carryOverAmount: carryOverAmount,
      totalExpenses: totalExpenses,
      totalIncome: totalIncome,
      // The wallet's own currency when summarising one wallet; the app-level
      // default otherwise.
      currencyCode: account?.currencyCode ?? settings.currencyCode,
      currencySymbol: account?.currencySymbol ?? settings.currencySymbol,
      currencySymbolLeading:
          account?.currencySymbolLeading ?? settings.currencySymbolLeading,
      period: period,
      transactionCount: transactions.length,
    );
  }
}
