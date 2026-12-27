part of 'home_screen.dart';

enum _DeleteScope { thisOnly, thisAndFuture }

/// Confirms, then deletes [tx]. For a recurring transaction the user can also
/// stop the rule ("this and future").
Future<void> _deleteTransaction(
    BuildContext context, WidgetRef ref, Transaction tx) async {
  final l10n = context.l10n;
  // Read up front: the overlay may be closed while the writes are running.
  final transactions = ref.read(transactionsProvider.notifier);
  final rules = ref.read(recurringRulesProvider.notifier);
  final scope = await showDialog<_DeleteScope>(
    context: context,
    builder: (ctx) {
      final errorStyle = FilledButton.styleFrom(
          backgroundColor: Theme.of(ctx).colorScheme.error);
      return AlertDialog(
        title: Text(tx.isRecurring
            ? l10n.transactionDeleteRecurringTitle
            : l10n.homeDeleteTitle),
        content: Text(tx.isRecurring
            ? l10n.transactionDeleteRecurringQuestion
            : l10n.transactionDeleteMessage(tx.description)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          if (tx.isRecurring) ...[
            TextButton(
              onPressed: () => Navigator.pop(ctx, _DeleteScope.thisOnly),
              child: Text(l10n.transactionDeleteOnlyThis),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, _DeleteScope.thisAndFuture),
              style: errorStyle,
              child: Text(l10n.transactionDeleteThisAndFuture),
            ),
          ] else
            FilledButton(
              onPressed: () => Navigator.pop(ctx, _DeleteScope.thisOnly),
              style: errorStyle,
              child: Text(l10n.delete),
            ),
        ],
      );
    },
  );
  if (scope == null) return;
  if (scope == _DeleteScope.thisAndFuture) {
    await rules.stopFrom(tx.recurringRuleUuid!, tx.transactionDate);
  }
  await transactions.remove(tx.uuid);
}

// ---------------------------------------------------------------------------
// Category timeline — bottom sheet showing one category's transactions by day
// ---------------------------------------------------------------------------

class _CategoryTimeline extends ConsumerStatefulWidget {
  final Category category;
  final List<Category> cats;
  final BudgetSummary summary;

  const _CategoryTimeline({
    required this.category,
    required this.cats,
    required this.summary,
  });

  @override
  ConsumerState<_CategoryTimeline> createState() =>
      _CategoryTimelineState();
}

class _CategoryTimelineState extends ConsumerState<_CategoryTimeline> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final cat = widget.category;
    final catColor = AppTheme.categoryBarColor(
      uuid: cat.uuid,
      colorValue: cat.colorValue,
      colorScheme: cs,
    );

    final allTxsAsync = ref.watch(transactionsProvider);
    final allTxs =
        allTxsAsync.asData?.value ?? const <Transaction>[];
    final catTxs = allTxs
        .where((tx) => tx.categoryUuid == cat.uuid)
        .toList()
      ..sort((a, b) => b.transactionDate.compareTo(a.transactionDate));

    final dayGroups = _groupByDate(catTxs, todayLabel: context.l10n.today, yesterdayLabel: context.l10n.yesterday);

    // Flatten into a mixed list of headers + transactions for the ListView.
    final items = <Object>[];
    for (final g in dayGroups) {
      items.add(g.label);
      items.addAll(g.txs);
    }

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 1.0,
      expand: false,
      builder: (ctx, scrollController) => Container(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 8),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: CategoryIcon(
                      category: cat,
                      size: 15,
                      color: catColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    cat.name,
                    style: tt.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            Expanded(
              child: catTxs.isEmpty
                  ? Center(
                      child: Text(
                        'No transactions.',
                        style: tt.bodyMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      controller: scrollController,
                      itemCount: items.length,
                      itemBuilder: (ctx, i) {
                        final item = items[i];
                        if (item is String) {
                          return Padding(
                            padding:
                                const EdgeInsets.fromLTRB(20, 14, 20, 4),
                            child: Text(
                              item,
                              style: tt.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                              ),
                            ),
                          );
                        }
                        final tx = item as Transaction;
                        final txCat = widget.cats
                            .where((c) => c.uuid == tx.categoryUuid)
                            .firstOrNull;
                        return Slidable(
                          key: ValueKey(tx.uuid),
                          endActionPane: ActionPane(
                            motion: const DrawerMotion(),
                            extentRatio: 0.25,
                            children: [
                              SlidableAction(
                                onPressed: (_) => _deleteTransaction(context, ref, tx),
                                backgroundColor:
                                    Theme.of(ctx).colorScheme.error,
                                foregroundColor:
                                    Theme.of(ctx).colorScheme.onError,
                                icon: Icons.delete_outline,
                                label: context.l10n.delete,
                                borderRadius: const BorderRadius.horizontal(
                                  right: Radius.circular(12),
                                ),
                              ),
                            ],
                          ),
                          child: TransactionTile(
                            transaction: tx,
                            category: txCat,
                            compact: true,
                            onTap: () =>
                                context.push('/transactions/edit', extra: tx),
                          ),
                        );
                      },
                    ),
            ),
            SizedBox(height: MediaQuery.paddingOf(context).bottom),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Full-page overlay shown when tapping a day group
// ---------------------------------------------------------------------------

class _DayOverlay extends ConsumerStatefulWidget {
  final List<DateTime> dayKeys;
  final int initialIndex;
  final List<Category> cats;
  final BudgetSummary summary;
  final List<Transaction>? scopedTxs;

  const _DayOverlay({
    required this.dayKeys,
    required this.initialIndex,
    required this.cats,
    required this.summary,
    this.scopedTxs,
  });

  @override
  ConsumerState<_DayOverlay> createState() => _DayOverlayState();
}

class _DayOverlayState extends ConsumerState<_DayOverlay> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
  }

  @override
  Widget build(BuildContext context) {
    final allTxs =
        widget.scopedTxs ??
        ref.watch(transactionsProvider).asData?.value ??
        const <Transaction>[];
    final visibleDays = widget.dayKeys
        .where((day) => allTxs.any(
              (tx) => DateUtils.dateOnly(tx.transactionDate) == day,
            ))
        .toList();

    if (_currentIndex >= visibleDays.length && visibleDays.isNotEmpty) {
      _currentIndex = visibleDays.length - 1;
    }

    final currentDay = visibleDays.isEmpty ? null : visibleDays[_currentIndex];
    final dayTxs = currentDay == null
        ? <Transaction>[]
        : (allTxs
                .where((tx) =>
                    DateUtils.dateOnly(tx.transactionDate) == currentDay)
                .toList()
              ..sort((a, b) => b.transactionDate.compareTo(a.transactionDate)));

    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 1.0,
      expand: false,
      builder: (ctx, scrollController) => Container(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            // Drag handle
            Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            // Header row
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 8),
              child: Row(
                children: [
                  Text(
                    currentDay == null
                        ? context.l10n.homeNoTransactions.split('\n').first
                        : _dayLabel(currentDay, todayLabel: context.l10n.today, yesterdayLabel: context.l10n.yesterday),
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (visibleDays.length > 1) ...[
                    IconButton(
                      onPressed: _currentIndex > 0
                          ? () => setState(() => _currentIndex--)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                      tooltip: context.l10n.homePreviousDay,
                    ),
                    IconButton(
                      onPressed: _currentIndex < visibleDays.length - 1
                          ? () => setState(() => _currentIndex++)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                      tooltip: context.l10n.homeNextDay,
                    ),
                  ],
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant),
            // Transaction list (reactive)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity > 300 && _currentIndex > 0) {
                    setState(() => _currentIndex--);
                  } else if (velocity < -300 &&
                      _currentIndex < visibleDays.length - 1) {
                    setState(() => _currentIndex++);
                  }
                },
                child: ListView.builder(
                  controller: scrollController,
                  itemCount: dayTxs.length,
                  itemBuilder: (ctx, index) {
                    final tx = dayTxs[index];
                    final cat = widget.cats
                        .where((c) => c.uuid == tx.categoryUuid)
                        .firstOrNull;
                    return Slidable(
                      key: ValueKey(tx.uuid),
                      endActionPane: ActionPane(
                        motion: const DrawerMotion(),
                        extentRatio: 0.25,
                        children: [
                          SlidableAction(
                            onPressed: (_) => _deleteTransaction(context, ref, tx),
                            backgroundColor: Theme.of(context).colorScheme.error,
                            foregroundColor: Theme.of(context).colorScheme.onError,
                            icon: Icons.delete_outline,
                            label: context.l10n.delete,
                            borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(12),
                            ),
                          ),
                        ],
                      ),
                      child: TransactionTile(
                        transaction: tx,
                        category: cat,
                        compact: true,
                        onTap: () =>
                            context.push('/transactions/edit', extra: tx),
                      ),
                    );
                  },
                ),
              ),
            ),
            SizedBox(height: MediaQuery.paddingOf(context).bottom),
          ],
        ),
      ),
    );
  }
}
