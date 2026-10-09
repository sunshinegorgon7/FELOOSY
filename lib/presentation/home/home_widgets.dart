part of 'home_screen.dart';

// ---------------------------------------------------------------------------
// Budget hero — remaining amount + thin progress line, no card surround
// ---------------------------------------------------------------------------

class _BudgetHero extends StatelessWidget {
  final BudgetSummary summary;
  final List<Insight> insights;

  const _BudgetHero({required this.summary, this.insights = const []});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);

    if (summary.budgetAmount == 0) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        child: Row(
          children: [
            Text(
              context.l10n.homeNoBudget,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: () => context.push('/budget/set'),
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              child: Text(context.l10n.setBudget),
            ),
          ],
        ),
      );
    }

    final isOver = summary.isOverBudget;
    final heroColor = isOver ? cs.error : accentColor;
    final pct = summary.spentPercentage.clamp(0.0, 1.0);

    final numberStr =
        (isOver ? '−' : '') +
        CurrencyFormatter.formatNumber(summary.remaining,
            currencyCode: summary.currencyCode);

    final amountWidget = DiscreetAmount(
      child: RichText(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        text: TextSpan(
          style: TextStyle(
            fontFamily: 'DM Mono',
            color: heroColor,
            height: 1.0,
          ),
          children: summary.currencySymbolLeading
              ? [
                  TextSpan(
                    text: '${summary.currencySymbol} ',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    text: numberStr,
                    style: const TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 44 * -0.02,
                    ),
                  ),
                ]
              : [
                  TextSpan(
                    text: numberStr,
                    style: const TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 44 * -0.02,
                    ),
                  ),
                  TextSpan(
                    text: ' ${summary.currencySymbol}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
        ),
      ),
    );

    final leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        amountWidget,
        const SizedBox(height: 4),
        Text(
          isOver
              ? 'over budget · ${(pct * 100).round()}% spent'
              : 'remaining this month · ${(pct * 100).round()}% spent',
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        if (summary.carryOverAmount != 0) ...[
          const SizedBox(height: 2),
          DiscreetAmount(
            child: Text(
              summary.carryOverAmount > 0
                  ? '+ ${summary.formatAmount(summary.carryOverAmount)} carried from last month'
                  : '- ${summary.formatAmount(summary.carryOverAmount.abs())} deficit from last month',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (insights.isEmpty)
            leftColumn
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: leftColumn),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int i = 0; i < insights.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _InsightRow(insight: insights[i]),
                    ],
                  ],
                ),
              ],
            ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 4,
              backgroundColor: cs.outlineVariant,
              valueColor: AlwaysStoppedAnimation<Color>(heroColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _InsightRow extends StatelessWidget {
  final Insight insight;
  const _InsightRow({required this.insight});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = switch (insight.severity) {
      InsightSeverity.warning  => AppTheme.warningText(cs),
      InsightSeverity.positive => AppTheme.incomeText(cs),
      InsightSeverity.info     => cs.onSurfaceVariant,
    };
    final icon = switch (insight.type) {
      InsightType.pace    => insight.severity == InsightSeverity.positive
                                ? LucideIcons.checkCircle
                                : LucideIcons.alertTriangle,
      InsightType.trend   => insight.severity == InsightSeverity.positive
                                ? LucideIcons.trendingDown
                                : LucideIcons.trendingUp,
      InsightType.anomaly => LucideIcons.alertTriangle,
      InsightType.pattern => LucideIcons.sparkles,
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          insight.text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Top spending categories bar chart (shared with budget screen)
// ---------------------------------------------------------------------------

class _CatStat {
  final Category category;
  final double amount;
  const _CatStat(this.category, this.amount);
}

class _TopCategoriesChart extends StatefulWidget {
  final List<_CatStat> stats;
  final BudgetSummary summary;
  final String? selectedCategoryUuid;
  final void Function(String categoryUuid)? onTap;

  const _TopCategoriesChart({
    required this.stats,
    required this.summary,
    this.selectedCategoryUuid,
    this.onTap,
  });

  @override
  State<_TopCategoriesChart> createState() => _TopCategoriesChartState();
}

class _TopCategoriesChartState extends State<_TopCategoriesChart> {
  bool _entered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _entered = true);
    });
  }

  Widget _barColumn(
    _CatStat stat,
    double maxAmount,
    double barAreaHeight,
    ColorScheme cs,
  ) {
    const barWidth = 64.0;
    final color = AppTheme.categoryBarColor(
      uuid: stat.category.uuid,
      colorValue: stat.category.colorValue,
      colorScheme: cs,
    );
    final targetH =
        (barAreaHeight * (stat.amount / maxAmount)).clamp(4.0, barAreaHeight);
    final barH = _entered ? targetH : 0.0;
    final hasSelection = widget.selectedCategoryUuid != null;
    final isSelected = stat.category.uuid == widget.selectedCategoryUuid;
    final isDeselected = hasSelection && !isSelected;

    return SizedBox(
      width: barWidth,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTap?.call(stat.category.uuid),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          opacity: isDeselected ? 0.3 : 1.0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: barAreaHeight + 26,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 500),
                      bottom: barH + 4,
                      left: 0,
                      right: 0,
                      child: DiscreetAmount(
                        child: Text(
                          widget.summary.formatAmount(stat.amount),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                            fontFamily: 'DM Mono',
                            color: cs.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 500),
                      bottom: 0,
                      left: 10,
                      right: 10,
                      height: barH,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(6)),
                          border: isSelected
                              ? Border.all(
                                  color: color.withValues(alpha: 0.55),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                stat.category.name,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? color : cs.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stats.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    const barAreaHeight = 100.0;
    final maxAmount = widget.stats.first.amount;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // First bar is always visible — acts as the fixed reference.
        _barColumn(widget.stats.first, maxAmount, barAreaHeight, cs),
        if (widget.stats.length > 1)
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: widget.stats
                    .skip(1)
                    .map((s) => _barColumn(s, maxAmount, barAreaHeight, cs))
                    .toList(),
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Month calendar — shown in By Category mode
// ---------------------------------------------------------------------------

class _MonthCalendar extends StatelessWidget {
  final int year;
  final int month;
  final Set<DateTime> txDays;
  final DateTime? selectedDay;
  final void Function(DateTime) onDayTap;

  const _MonthCalendar({
    required this.year,
    required this.month,
    required this.txDays,
    required this.selectedDay,
    required this.onDayTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);

    final firstDay = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    // weekday: 1=Mon…7=Sun → column index 0–6
    final startOffset = firstDay.weekday - 1;
    final rows = ((startOffset + daysInMonth) / 7).ceil();

    final today = DateUtils.dateOnly(DateTime.now());

    const headers = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: headers
                .map((h) => Expanded(
                      child: Text(
                        h,
                        textAlign: TextAlign.center,
                        style: tt.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 4),
          for (int row = 0; row < rows; row++)
            Row(
              children: List.generate(7, (col) {
                final day = row * 7 + col - startOffset + 1;
                if (day < 1 || day > daysInMonth) {
                  return const Expanded(child: SizedBox(height: 36));
                }
                final date = DateTime(year, month, day);
                final hasTx = txDays.contains(date);
                final isSelected = selectedDay == date;
                final isToday = date == today;

                return Expanded(
                  child: GestureDetector(
                    onTap: (hasTx || isToday) ? () => onDayTap(date) : null,
                    child: SizedBox(
                      height: 36,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isSelected
                                ? cs.primary.withValues(alpha: 0.85)
                                : null,
                            border: isToday && !isSelected
                                ? Border.all(
                                    color: cs.primary.withValues(alpha: 0.4),
                                  )
                                : null,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '$day',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: hasTx
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: isSelected
                                      ? cs.onPrimary
                                      : hasTx
                                          ? accentColor
                                          : cs.onSurface
                                              .withValues(alpha: 0.3),
                                ),
                              ),
                              if (hasTx && !isSelected)
                                Container(
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: accentColor.withValues(alpha: 0.6),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Expandable day group — shown when a category filter is active
// ---------------------------------------------------------------------------

class _ExpandableDayGroup extends StatefulWidget {
  final _DayGroup group;
  final List<Category> cats;
  final BudgetSummary summary;
  final bool initiallyExpanded;

  const _ExpandableDayGroup({
    super.key,
    required this.group,
    required this.cats,
    required this.summary,
    this.initiallyExpanded = false,
  });

  @override
  State<_ExpandableDayGroup> createState() => _ExpandableDayGroupState();
}

class _ExpandableDayGroupState extends State<_ExpandableDayGroup> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);
    final group = widget.group;
    final firstCat = group.txs.isNotEmpty
        ? widget.cats
            .where((c) => c.uuid == group.txs.first.categoryUuid)
            .firstOrNull
        : null;
    final lineColor = firstCat != null
        ? AppTheme.categoryBarColor(
            uuid: firstCat.uuid,
            colorValue: firstCat.colorValue,
            colorScheme: cs,
          ).withValues(alpha: 0.45)
        : cs.primary.withValues(alpha: 0.3);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: _expanded ? 0.25 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    group.label,
                    style: tt.bodyMedium?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${group.txs.length}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accentColor,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DiscreetAmount(
                  child: Text(
                    widget.summary.formatAmount(group.dayNet.abs()),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      fontFamily: 'DM Mono',
                      color: accentColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          child: _expanded
              ? Padding(
                  padding:
                      const EdgeInsets.only(left: 32, right: 16, bottom: 8),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: lineColor, width: 2),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: group.txs
                          .map(
                            (tx) => _InlineTransactionRow(
                              tx: tx,
                              cat: widget.cats
                                  .where((c) => c.uuid == tx.categoryUuid)
                                  .firstOrNull,
                              summary: widget.summary,
                            ),
                          )
                          .toList(),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Expandable category group — shown in By Category mode when a day is selected
// ---------------------------------------------------------------------------

class _ExpandableCatGroup extends StatefulWidget {
  final _CatGroup group;
  final List<Category> cats;
  final BudgetSummary summary;
  final bool initiallyExpanded;

  const _ExpandableCatGroup({
    super.key,
    required this.group,
    required this.cats,
    required this.summary,
    this.initiallyExpanded = false,
  });

  @override
  State<_ExpandableCatGroup> createState() => _ExpandableCatGroupState();
}

class _ExpandableCatGroupState extends State<_ExpandableCatGroup> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);
    final group = widget.group;
    final catColor = AppTheme.categoryBarColor(
      uuid: group.category.uuid,
      colorValue: group.category.colorValue,
      colorScheme: cs,
    );
    final lineColor = catColor.withValues(alpha: 0.45);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: _expanded ? 0.25 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: catColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  alignment: Alignment.center,
                  child: CategoryIcon(
                    category: group.category,
                    size: 13,
                    color: catColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    group.category.name,
                    style: tt.bodyMedium?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${group.count}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accentColor,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 88,
                  child: DiscreetAmount(
                    child: Text(
                      widget.summary.formatAmount(group.net.abs()),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        fontFamily: 'DM Mono',
                        color: accentColor,
                      ),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          child: _expanded
              ? Padding(
                  padding:
                      const EdgeInsets.only(left: 32, right: 16, bottom: 8),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: lineColor, width: 2),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: group.txs
                          .map(
                            (tx) => _InlineTransactionRow(
                              tx: tx,
                              cat: widget.cats
                                  .where((c) => c.uuid == tx.categoryUuid)
                                  .firstOrNull,
                              summary: widget.summary,
                            ),
                          )
                          .toList(),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Single inline transaction row (YAML-indented, shown inside expanded day)
// ---------------------------------------------------------------------------

class _InlineTransactionRow extends StatelessWidget {
  final Transaction tx;
  final Category? cat;
  final BudgetSummary summary;

  const _InlineTransactionRow({
    required this.tx,
    required this.cat,
    required this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isExpense = tx.type == TransactionType.expense;
    final catColor = cat != null
        ? AppTheme.categoryBarColor(
            uuid: cat!.uuid,
            colorValue: cat!.colorValue,
            colorScheme: cs,
          )
        : cs.onSurfaceVariant;
    final amountPrefix = isExpense ? '-' : '+';
    final amountColor = isExpense
        ? AppTheme.expenseText(cs)
        : AppTheme.incomeText(cs);

    final label =
        tx.description.isEmpty ? (cat?.name ?? 'Transaction') : tx.description;
    final sublabel = tx.description.isNotEmpty ? cat?.name : null;

    return InkWell(
      onTap: () => context.push('/transactions/edit', extra: tx),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: catColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: cat != null
                  ? CategoryIcon(category: cat!, size: 15, color: catColor)
                  : Icon(
                      const IconData(0xe25a, fontFamily: 'MaterialIcons'),
                      size: 15,
                      color: catColor,
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sublabel != null)
                    Text(
                      sublabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            DiscreetAmount(
              child: Text(
                '$amountPrefix${summary.formatAmount(tx.amount)}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'DM Mono',
                  color: amountColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
