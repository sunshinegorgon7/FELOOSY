import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/constants/currencies.dart';
import '../core/utils/month_calculator.dart';
import '../data/models/account.dart';
import 'database_provider.dart';
import 'settings_provider.dart';

class AccountsNotifier extends AsyncNotifier<List<Account>> {
  @override
  Future<List<Account>> build() async {
    return ref.watch(accountRepositoryProvider).getAll();
  }

  Future<void> add({
    required String name,
    required CurrencyOption currency,
    double? defaultMonthlyBudget,
    int? monthStartDay,
    bool carryOverEnabled = false,
  }) async {
    final now = DateTime.now();
    final account = Account(
      name: name,
      currencyCode: currency.code,
      currencySymbol: currency.symbol,
      currencySymbolLeading: currency.symbolLeading,
      defaultMonthlyBudget: defaultMonthlyBudget,
      isFavorite: false,
      monthStartDay: monthStartDay,
      carryOverEnabled: carryOverEnabled,
      createdAt: now,
      updatedAt: now,
    );
    await ref.read(accountRepositoryProvider).create(account);
    ref.invalidateSelf();
  }

  Future<void> save(Account account) async {
    if (account.id != null && !account.carryOverEnabled) {
      final prev = state.asData?.value.firstWhere(
        (a) => a.id == account.id,
        orElse: () => account,
      );
      if (prev?.carryOverEnabled == true) {
        await ref
            .read(transactionRepositoryProvider)
            .deleteCarryOversForAccount(account.id!);
        // Re-enabling later starts a fresh chain from that period.
        await ref
            .read(accountRepositoryProvider)
            .setCarryOverStart(account.id!, null);
      }
    }
    await ref.read(accountRepositoryProvider).save(account);
    // Apply a newly set default to the current period too. Past periods keep
    // their 0 so carry-over history doesn't change.
    final defaultBudget = account.defaultMonthlyBudget ?? 0;
    if (account.id != null && defaultBudget > 0) {
      final settings = await ref.read(settingsProvider.future);
      final period = MonthCalculator.periodContaining(
          DateTime.now(), account.monthStartDay ?? settings.monthStartDay);
      await ref.read(budgetRepositoryProvider).fillZero(
          period.budgetYear, period.budgetMonth,
          accountId: account.id!, amount: defaultBudget);
    }
    ref.invalidateSelf();
  }

  Future<void> setFavorite(int accountId) async {
    await ref.read(accountRepositoryProvider).setFavorite(accountId);
    ref.invalidateSelf();
  }

  Future<void> delete(int accountId) async {
    await ref.read(accountRepositoryProvider).delete(accountId);
    // Don't leave Home filtering on a wallet that no longer exists.
    if (ref.read(selectedHomeAccountIdProvider) == accountId) {
      ref.read(selectedHomeAccountIdProvider.notifier).select(null);
    }
    ref.invalidateSelf();
  }
}

final accountsProvider =
    AsyncNotifierProvider<AccountsNotifier, List<Account>>(AccountsNotifier.new);

class SelectedHomeAccountIdNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int? accountId) {
    state = accountId;
  }
}

/// Home filter. null => all wallets.
final selectedHomeAccountIdProvider =
    NotifierProvider<SelectedHomeAccountIdNotifier, int?>(
        SelectedHomeAccountIdNotifier.new);

final activeAccountProvider = Provider<Account?>((ref) {
  final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
  if (accounts.isEmpty) return null;
  final selected = ref.watch(selectedHomeAccountIdProvider);
  if (selected != null) {
    return accounts.where((a) => a.id == selected).firstOrNull ?? accounts.first;
  }
  return accounts.where((a) => a.isFavorite).firstOrNull ?? accounts.first;
});
