import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/utils/battery_optimization.dart';
import '../../app/app_theme.dart';
import '../../core/extensions/localizations_extension.dart';
import '../../data/models/category.dart';
import '../../data/models/sms_rule.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/budget_period_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/sms_rules_provider.dart';
import '../home/home_screen.dart' show smsImportCompletedProvider;
import 'sms_scan_sheet.dart';

class SmsRulesScreen extends ConsumerStatefulWidget {
  const SmsRulesScreen({super.key});

  @override
  ConsumerState<SmsRulesScreen> createState() => _SmsRulesScreenState();
}

class _SmsRulesScreenState extends ConsumerState<SmsRulesScreen> {
  PermissionStatus _smsPermission = PermissionStatus.denied;

  @override
  void initState() {
    super.initState();
    _checkPermission();
  }

  Future<void> _checkPermission() async {
    final status = await Permission.sms.status;
    if (mounted) setState(() => _smsPermission = status);
    if (status.isGranted && mounted) {
      BatteryOptimization.promptIfNeeded(context);
    }
  }

  Future<void> _requestPermission() async {
    final status = await Permission.sms.request();
    if (mounted) setState(() => _smsPermission = status);
    if (status.isPermanentlyDenied && mounted) {
      openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rulesAsync = ref.watch(smsRulesProvider);
    final catsAsync = ref.watch(categoriesProvider);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: Text(context.l10n.smsRulesTitle),
      ),
      body: Column(
        children: [
          if (!_smsPermission.isGranted) _PermissionBanner(onGrant: _requestPermission),
          Expanded(
            child: rulesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text(context.l10n.errorGeneric('$e'))),
              data: (rules) {
                final cats = catsAsync.asData?.value ?? [];
                final accounts = ref.watch(accountsProvider).asData?.value ?? [];
                final dismissed = ref.watch(dismissedSuggestionsProvider).asData?.value ?? [];

                if (rules.isEmpty && dismissed.isEmpty) {
                  return _EmptyState(onAdd: _navigateToAdd);
                }

                return CustomScrollView(
                  slivers: [
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (ctx, i) {
                          final rule = rules[i];
                          final cat = cats.where((c) => c.uuid == rule.categoryUuid).firstOrNull;
                          final names = rule.accountIds
                              .map((id) => accounts.where((a) => a.id == id).firstOrNull?.name)
                              .where((n) => n != null)
                              .join(', ');
                          return _RuleTile(
                            rule: rule,
                            category: cat,
                            walletNames: names,
                            onTap: () => _navigateToEdit(rule),
                            onDelete: () => _confirmDelete(rule),
                            onToggle: () => ref.read(smsRulesProvider.notifier).toggleActive(rule),
                          );
                        },
                        childCount: rules.length,
                      ),
                    ),
                    if (dismissed.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: _SectionHeader(label: context.l10n.smsRulesDismissedSuggestions),
                      ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (ctx, i) => _DismissedTile(
                            entry: dismissed[i],
                            onRestore: () => _restoreSuggestion(dismissed[i].keyword),
                          ),
                          childCount: dismissed.length,
                        ),
                      ),
                    ],
                    // Extra space so FABs don't obscure the last item.
                    const SliverToBoxAdapter(child: SizedBox(height: 88)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.small(
            heroTag: 'scan',
            tooltip: context.l10n.smsRulesScanPast,
            onPressed: _smsPermission.isGranted ? _openScanSheet : null,
            child: const Icon(Icons.manage_search_outlined),
          ),
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: 'add',
            onPressed: _navigateToAdd,
            child: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }

  void _navigateToAdd() => context.push('/sms-rules/edit');
  void _navigateToEdit(SmsRule rule) => context.push('/sms-rules/edit', extra: rule);

  Future<void> _restoreSuggestion(String keyword) async {
    await ref.read(smsSuggestionFeedbackRepositoryProvider).removeRejected(keyword);
    ref.invalidate(dismissedSuggestionsProvider);
  }

  void _openScanSheet() {
    showSmsScanSheet(
      context,
      onCreateRule: (rule) => context.push('/sms-rules/edit', extra: rule),
      onImported: (count, dates) {
      if (!mounted) return;
      if (count > 0) {
        // Reset the home screen: clear any account/period filter so the
        // imported transactions aren't hidden, then signal the home screen
        // to also clear its local filter state and scroll to top.
        ref.read(selectedPeriodOffsetProvider.notifier).reset();
        ref.read(selectedHomeAccountIdProvider.notifier).select(null);
        ref.read(smsImportCompletedProvider.notifier).fire();
      }
      String msg;
      final l10n = context.l10n;
      if (count == 0) {
        msg = l10n.smsRulesNoImports;
      } else {
        final uniqueDays = dates.map(DateUtils.dateOnly).toSet().toList()
          ..sort();
        final dateStr = uniqueDays.length == 1
            ? DateFormat('MMM d').format(uniqueDays.first)
            : '${DateFormat('MMM d').format(uniqueDays.first)} – '
              '${DateFormat('MMM d').format(uniqueDays.last)}';
        msg = l10n.smsRulesImported(count, dateStr);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 5)),
      );
    });
  }

  Future<void> _confirmDelete(SmsRule rule) async {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.smsRulesDeleteTitle),
        content: Text(l10n.smsRulesDeleteMessage(rule.keyword)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed == true && rule.id != null) {
      await ref.read(smsRulesProvider.notifier).remove(rule.id!);
    }
  }
}


// ---------------------------------------------------------------------------
// Section header
// ---------------------------------------------------------------------------

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader({required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dismissed suggestion tile
// ---------------------------------------------------------------------------

class _DismissedTile extends StatelessWidget {
  final SmsRejectedEntry entry;
  final VoidCallback onRestore;

  const _DismissedTile({required this.entry, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: cs.surfaceContainerHigh,
        child: Icon(Icons.block_outlined, size: 18, color: cs.onSurfaceVariant.withValues(alpha: 0.4)),
      ),
      title: Text(
        entry.keyword,
        style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        'Dismissed ${DateFormat('MMM d, y').format(entry.dismissedAt)}',
        style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
      ),
      trailing: TextButton(
        onPressed: onRestore,
        child: Text(context.l10n.restore),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _PermissionBanner extends StatelessWidget {
  final VoidCallback onGrant;
  const _PermissionBanner({required this.onGrant});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.errorContainer.withValues(alpha: 0.4),
      child: ListTile(
        leading: Icon(Icons.sms_failed_outlined, color: cs.error),
        title: Text(
          l10n.smsRulesPermissionTitle,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.error),
        ),
        subtitle: Text(
          l10n.smsRulesPermissionMessage,
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        trailing: TextButton(
          onPressed: onGrant,
          child: Text(l10n.grant),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptyState({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sms_outlined, size: 56, color: cs.onSurfaceVariant.withValues(alpha: 0.4)),
            const SizedBox(height: 16),
            Text(context.l10n.smsRulesNone, style: tt.titleMedium),
            const SizedBox(height: 8),
            Text(
              context.l10n.smsRulesNoneMessage,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: Text(context.l10n.smsRulesAddFirst),
            ),
          ],
        ),
      ),
    );
  }
}

class _RuleTile extends StatelessWidget {
  final SmsRule rule;
  final Category? category;
  final String walletNames;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onToggle;

  const _RuleTile({
    required this.rule,
    required this.category,
    required this.walletNames,
    required this.onTap,
    required this.onDelete,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final iconColor = category != null
        ? AppTheme.categoryBarColor(
            uuid: category!.uuid,
            colorValue: category!.colorValue,
            colorScheme: cs,
          )
        : cs.onSurfaceVariant;
    final iconData = category != null
        ? IconData(category!.iconCodePoint, fontFamily: category!.iconFontFamily)
        : rule.isIgnore ? Icons.block_outlined : Icons.receipt_outlined;
    final typeLabel = rule.isIgnore
        ? context.l10n.smsRuleTypeIgnore
        : rule.transactionType == 'income' ? 'Income' : 'Expense';
    final typeColor = rule.isIgnore
        ? cs.onSurfaceVariant
        : rule.transactionType == 'income'
            ? AppTheme.incomeText(cs)
            : AppTheme.expenseText(cs);

    return Slidable(
      key: ValueKey(rule.id),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: 0.25,
        children: [
          SlidableAction(
            onPressed: (_) => onDelete(),
            backgroundColor: cs.error,
            foregroundColor: cs.onError,
            icon: Icons.delete_outline,
            label: context.l10n.delete,
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(12)),
          ),
        ],
      ),
      child: ListTile(
        onTap: rule.isActive ? onTap : null,
        leading: CircleAvatar(
          backgroundColor: iconColor.withValues(alpha: rule.isActive ? 0.15 : 0.07),
          child: Icon(iconData, color: iconColor.withValues(alpha: rule.isActive ? 1.0 : 0.4), size: 20),
        ),
        title: Text(
          rule.keyword,
          style: TextStyle(
            fontWeight: FontWeight.w500,
            color: rule.isActive ? null : cs.onSurfaceVariant,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!rule.isIgnore && rule.description != null && rule.description!.isNotEmpty)
              Text(
                rule.description!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: rule.isActive ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            Row(
              children: [
                if (!rule.isIgnore) ...[
                  Flexible(
                    child: Text(
                      category?.name ?? 'Unknown category',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('·', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  const SizedBox(width: 6),
                ],
                Text(
                  typeLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: rule.isActive ? typeColor : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (!rule.isIgnore && walletNames.isNotEmpty)
              Text(
                walletNames,
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(
              value: rule.isActive,
              onChanged: (_) => onToggle(),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            Icon(Icons.chevron_right, size: 14, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
