import '../../core/utils/currency_formatter.dart';
import 'budget_period.dart';

class BudgetSummary {
  final double budgetAmount;
  final double carryOverAmount;
  final double totalExpenses;
  final double totalIncome;
  final String currencyCode;
  final String currencySymbol;
  final bool currencySymbolLeading;
  final BudgetPeriod period;
  final int transactionCount;

  const BudgetSummary({
    required this.budgetAmount,
    this.carryOverAmount = 0.0,
    required this.totalExpenses,
    required this.totalIncome,
    required this.currencyCode,
    required this.currencySymbol,
    required this.currencySymbolLeading,
    required this.period,
    required this.transactionCount,
  });

  double get remaining => budgetAmount + carryOverAmount - totalExpenses + totalIncome;

  double get spentPercentage {
    final effective = budgetAmount + carryOverAmount;
    return effective == 0 ? 0 : (totalExpenses - totalIncome) / effective;
  }

  bool get isOverBudget => remaining < 0;

  String formatAmount(double amount) {
    return CurrencyFormatter.formatWith(
      amount: amount,
      symbol: currencySymbol,
      symbolLeading: currencySymbolLeading,
      currencyCode: currencyCode,
    );
  }
}
