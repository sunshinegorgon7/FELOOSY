import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/models/recurring_rule.dart';
import 'database_provider.dart';

final recurringRulesProvider =
    AsyncNotifierProvider<RecurringRulesNotifier, List<RecurringRule>>(
        RecurringRulesNotifier.new);

class RecurringRulesNotifier extends AsyncNotifier<List<RecurringRule>> {
  @override
  Future<List<RecurringRule>> build() =>
      ref.read(recurringRuleRepositoryProvider).getAll();

  Future<void> add(RecurringRule rule) async {
    await ref.read(recurringRuleRepositoryProvider).insert(rule);
    ref.invalidateSelf();
  }

  Future<void> save(RecurringRule rule) async {
    await ref.read(recurringRuleRepositoryProvider).update(rule);
    ref.invalidateSelf();
  }

  Future<void> remove(String uuid) async {
    await ref.read(recurringRuleRepositoryProvider).delete(uuid);
    ref.invalidateSelf();
  }

  /// Stops the rule and deletes its transactions dated [from] or later.
  Future<void> stopFrom(String uuid, DateTime from) async {
    final repo = ref.read(recurringRuleRepositoryProvider);
    final rule = await repo.getByUuid(uuid);
    // Stop first: a failure in between must not leave the rule running.
    if (rule != null) await repo.update(rule.copyWith(isActive: false));
    await repo.deleteFromOccurrences(uuid, from);
    ref.invalidateSelf();
  }

  Future<void> toggleActive(RecurringRule rule) async {
    await ref
        .read(recurringRuleRepositoryProvider)
        .update(rule.copyWith(isActive: !rule.isActive));
    ref.invalidateSelf();
  }
}
