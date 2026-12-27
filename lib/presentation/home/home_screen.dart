import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/utils/backup_reminder.dart';
import '../../core/utils/battery_optimization.dart';
import '../../core/utils/currency_formatter.dart';
import '../../app/app_theme.dart';
import '../../core/extensions/localizations_extension.dart';
import '../../l10n/app_localizations.dart';
import '../../core/widgets/category_icon.dart';
import '../../core/widgets/discreet_amount.dart';
import '../../data/models/category.dart';
import '../../data/models/account.dart';
import '../../data/models/transaction.dart';
import '../../domain/entities/budget_summary.dart';
import '../../providers/access_tier_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/budget_period_provider.dart';
import '../../providers/budget_summary_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/google_auth_provider.dart';
import '../../providers/recurring_rules_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/transactions_provider.dart';
import '../settings/settings_screen.dart';
import '../sms_rules/sms_scan_sheet.dart';
import 'data_sheet.dart';
import '../transactions/widgets/transaction_tile.dart';
import '../tutorial/tutorial_overlay.dart';
import '../../domain/services/insights_service.dart';
import '../../providers/insights_provider.dart';

part 'home_consent_flow.dart';
part 'home_overlays.dart';
part 'home_widgets.dart';

/// Incremented after a batch SMS import. The home screen listens to this and
/// clears all local filter state + scrolls to top so the imported transactions
/// are immediately visible regardless of what view the user was in.
class _ImportSignalNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void fire() => state++;
}

final smsImportCompletedProvider =
    NotifierProvider<_ImportSignalNotifier, int>(_ImportSignalNotifier.new);

// ---------------------------------------------------------------------------

String _dayLabel(DateTime date, {required String todayLabel, required String yesterdayLabel}) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final d = DateTime(date.year, date.month, date.day);
  if (d == today) return todayLabel;
  if (d == DateTime(today.year, today.month, today.day - 1)) return yesterdayLabel;
  return DateFormat('EEEE, MMMM d').format(date);
}

enum _HomeListView { byCategory, byDay }

class _CatGroup {
  final Category category;
  final double net;
  final int count;
  final List<Transaction> txs;
  _CatGroup(this.category, this.net, this.count, this.txs);
}

List<_CatGroup> _groupByCategory(
    List<Transaction> txs, List<Category> cats) {
  final map = <String, List<Transaction>>{};
  for (final tx in txs) {
    map.putIfAbsent(tx.categoryUuid, () => []).add(tx);
  }
  final groups = <_CatGroup>[];
  for (final entry in map.entries) {
    final cat = cats.where((c) => c.uuid == entry.key).firstOrNull;
    if (cat == null) continue;
    final net = entry.value.fold(
      0.0,
      (sum, tx) => tx.type == TransactionType.income
          ? sum + tx.amount
          : sum - tx.amount,
    );
    groups.add(_CatGroup(cat, net, entry.value.length, entry.value));
  }
  groups.sort((a, b) => b.net.abs().compareTo(a.net.abs()));
  return groups;
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _isSearching = false;
  bool _accountInitialized = false;
  bool _launchPromptsChecked = false;
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  List<_DayGroup> _visibleGroups = const [];
  Set<int> _cachedPeriodOffsets = const {};

  String? _selectedCategoryFilter;
  _HomeListView _listView = _HomeListView.byCategory;
  DateTime? _selectedDay;
  final _scrollController = ScrollController();
  bool _tutorialDismissed = false;
  final _addFabKey = GlobalKey();
  final _scanFabKey = GlobalKey();
  final _settingsIconKey = GlobalKey();
  final _budgetHeroKey = GlobalKey();
  final _periodNavKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => ref.read(googleAccountProvider));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _startSearch() => setState(() => _isSearching = true);

  void _stopSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchCtrl.clear();
    });
  }

  int? _olderTransactionPeriodOffset(
    int currentOffset,
    Set<int> availableOffsets,
  ) {
    int? olderOffset;
    for (final offset in availableOffsets) {
      if (offset < currentOffset &&
          (olderOffset == null || offset > olderOffset)) {
        olderOffset = offset;
      }
    }
    return olderOffset;
  }

  int? _newerTransactionPeriodOffset(
    int currentOffset,
    Set<int> availableOffsets,
  ) {
    int? newerOffset;
    for (final offset in availableOffsets) {
      if (offset > currentOffset &&
          (newerOffset == null || offset < newerOffset)) {
        newerOffset = offset;
      }
    }
    return newerOffset;
  }

  void _goToPeriodOffset(int offset) {
    ref.read(selectedPeriodOffsetProvider.notifier).goTo(offset);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(smsImportCompletedProvider, (prev, next) {
      setState(() {
        _selectedCategoryFilter = null;
        _selectedDay = null;
        _listView = _HomeListView.byDay;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      });
    });

    final summaryAsync = ref.watch(budgetSummaryProvider);
    final txAsync = ref.watch(transactionsProvider);
    final catAsync = ref.watch(categoriesProvider);
    final accounts = ref.watch(accountsProvider).value ?? const [];
    final selectedAccountId = ref.watch(selectedHomeAccountIdProvider);
    final settingsAsync = ref.watch(settingsProvider);
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final shouldHideBottomActions = _isSearching || isKeyboardOpen;
    if (!_accountInitialized &&
        accounts.isNotEmpty &&
        selectedAccountId == null) {
      final initial =
          accounts.where((a) => a.isFavorite).firstOrNull ?? accounts.first;
      if (initial.id != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ref.read(selectedHomeAccountIdProvider.notifier).select(initial.id);
          }
        });
      }
      _accountInitialized = true;
    }
    final hasSelectedAccount =
        selectedAccountId != null &&
        accounts.any((a) => a.id == selectedAccountId);
    if (selectedAccountId != null && !hasSelectedAccount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(selectedHomeAccountIdProvider.notifier).select(null);
        }
      });
    }
    // When only one wallet remains and the view is "all wallets", auto-select it.
    if (accounts.length == 1 && selectedAccountId == null) {
      final single = accounts.first;
      if (single.id != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ref.read(selectedHomeAccountIdProvider.notifier).select(single.id);
          }
        });
      }
    }
    final isAllAccounts = selectedAccountId == null || !hasSelectedAccount;
    final selectedAccountName = !isAllAccounts
        ? accounts.where((a) => a.id == selectedAccountId).firstOrNull?.name
        : null;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);

    // When tutorialCompleted is reset to false from settings, clear the local
    // dismissed flag so the tutorial re-shows in this session too.
    ref.listen(settingsProvider, (prev, next) {
      final wasComplete = prev?.value?.tutorialCompleted ?? true;
      final nowIncomplete = !(next.value?.tutorialCompleted ?? true);
      if (wasComplete && nowIncomplete && _tutorialDismissed) {
        setState(() => _tutorialDismissed = false);
      }
    });

    final showTutorial =
        !_tutorialDismissed &&
        settingsAsync.value?.tutorialCompleted == false;

    final showConsent = settingsAsync.value != null &&
        settingsAsync.value!.privacyAcceptedAt == null;
    final smsOptIn = settingsAsync.value?.smsOptIn ?? false;
    final discreetMode = settingsAsync.value?.discreetMode ?? false;

    if (!_launchPromptsChecked && settingsAsync.value != null) {
      _launchPromptsChecked = true;
      final settingsValue = settingsAsync.value!;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        if (Platform.isAndroid && settingsValue.smsOptIn) {
          await BatteryOptimization.promptIfNeeded(context);
        }
        if (!context.mounted) return;
        await BackupReminder.promptIfNeeded(context, settingsValue);
      });
    }

    final scaffold = Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        titleSpacing: 16,
        title: _isSearching
            ? TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (v) => setState(() => _searchQuery = v),
                style: TextStyle(color: cs.onSurface, fontSize: 16),
                decoration: InputDecoration(
                  hintText: context.l10n.homeSearchHint,
                  hintStyle: TextStyle(color: cs.onSurfaceVariant),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  // Bubbles — truly centered in the title area
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ── Wallet switcher bubble ────────────────────────
                      PopupMenuButton<int>(
                        tooltip: accounts.length > 1 ? context.l10n.homeSwitchWallet : '',
                        enabled: accounts.length > 1,
                        initialValue: hasSelectedAccount ? selectedAccountId : -1,
                        onSelected: (value) {
                          ref
                              .read(selectedHomeAccountIdProvider.notifier)
                              .select(value == -1 ? null : value);
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem<int>(
                            value: -1,
                            child: Text(context.l10n.homeAllWallets),
                          ),
                          ...accounts.map(
                            (a) => PopupMenuItem<int>(
                              value: a.id ?? -1,
                              child: Text(a.name),
                            ),
                          ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: cs.primary.withValues(alpha: 0.28),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                LucideIcons.wallet,
                                size: 13,
                                color: accentColor,
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  isAllAccounts
                                      ? 'All wallets'
                                      : selectedAccountName ?? 'Wallet',
                                  style: tt.labelSmall?.copyWith(
                                    color: cs.onSurface,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (accounts.length > 1) ...[
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: cs.onSurfaceVariant,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // ── History ledger bubble ─────────────────────────
                      Opacity(
                        opacity: isAllAccounts ? 0.35 : 1.0,
                        child: GestureDetector(
                          onTap: isAllAccounts
                              ? null
                              : () => context.push(
                                    ref.read(accessTierProvider).hasFullHistory
                                        ? '/budget'
                                        : '/paywall',
                                  ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: cs.primary.withValues(alpha: 0.28),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  LucideIcons.scrollText,
                                  size: 13,
                                  color: accentColor,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  'History',
                                  style: tt.labelSmall?.copyWith(
                                    color: cs.onSurface,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
        actions: _isSearching
            ? [
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _stopSearch,
                ),
              ]
            : [
                IconButton(
                  icon: Icon(
                    discreetMode ? LucideIcons.eyeOff : LucideIcons.eye,
                    size: 22,
                  ),
                  tooltip: discreetMode
                      ? context.l10n.discreetModeShow
                      : context.l10n.discreetModeHide,
                  onPressed: () => ref
                      .read(settingsProvider.notifier)
                      .setDiscreetMode(!discreetMode),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.search, size: 22),
                  tooltip: context.l10n.search,
                  onPressed: _startSearch,
                ),
                IconButton(
                  icon: Icon(
                    ref.watch(googleAccountProvider) != null
                        ? LucideIcons.cloud
                        : LucideIcons.cloudOff,
                    size: 22,
                  ),
                  tooltip: context.l10n.cloudData,
                  onPressed: () => showDataSheet(context),
                ),
                IconButton(
                  key: _settingsIconKey,
                  icon: const Icon(LucideIcons.slidersHorizontal, size: 22),
                  onPressed: () => _openSettings(context),
                ),
              ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(budgetSummaryProvider);
                ref.invalidate(transactionsProvider);
                ref.invalidate(transactionPeriodOffsetsProvider);
              },
              child: summaryAsync.when(
                skipLoadingOnReload: true,
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text(context.l10n.errorGeneric('$e'))),
                data: (summary) => txAsync.when(
                  skipLoadingOnReload: true,
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) =>
                      Center(child: Text(context.l10n.homeErrorTransactions)),
                  data: (txs) => catAsync.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) =>
                        Center(child: Text(context.l10n.homeErrorCategories)),
                    data: (cats) => _buildBody(
                      context,
                      summary,
                      txs,
                      cats,
                      accounts,
                      selectedAccountId,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!shouldHideBottomActions)
            Positioned(
              bottom: 20 + MediaQuery.paddingOf(context).bottom,
              left: 0,
              right: 0,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (Platform.isAndroid && smsOptIn) ...[
                      FloatingActionButton.small(
                        key: _scanFabKey,
                        heroTag: 'scan_fab',
                        tooltip: context.l10n.homeScanSmsInbox,
                        elevation: 0,
                        highlightElevation: 0,
                        onPressed: () => showSmsScanSheet(
                          context,
                          onCreateRule: (rule) =>
                              context.push('/sms-rules/edit', extra: rule),
                        ),
                        child: const Icon(Icons.manage_search_outlined),
                      ),
                      const SizedBox(width: 12),
                    ],
                    FloatingActionButton.small(
                      key: _addFabKey,
                      heroTag: 'add_fab',
                      elevation: 0,
                      highlightElevation: 0,
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      onPressed: () =>
                          context.push('/transactions/add?type=expense'),
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    Widget result = scaffold;
    if (showConsent) {
      result = Stack(
        children: [
          result,
          _ConsentFlow(
            onComplete: (smsEnabled, wantsTour) {
              ref.read(settingsProvider.notifier).acceptPrivacy(
                smsOptIn: smsEnabled,
                skipTutorial: !wantsTour,
              );
            },
            onViewPolicy: () => context.push('/settings/privacy'),
          ),
        ],
      );
    } else if (showTutorial) {
      result = Stack(
        children: [
          result,
          TutorialOverlay(
            steps: _buildTutorialSteps(),
            onComplete: _completeTutorial,
          ),
        ],
      );
    }
    return result;
  }

  Widget _buildBody(
    BuildContext context,
    BudgetSummary summary,
    List<Transaction> txs,
    List<Category> cats,
    List<Account> accounts,
    int? selectedAccountId,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = AppTheme.primaryText(cs);

    final isAllAccounts = selectedAccountId == null;

    final filteredTxs = _searchQuery.isEmpty
        ? txs
        : txs
              .where(
                (tx) => tx.description.toLowerCase().contains(
                  _searchQuery.toLowerCase(),
                ),
              )
              .toList();

    final categoryFilteredTxs = _selectedCategoryFilter == null
        ? filteredTxs
        : filteredTxs
              .where((tx) => tx.categoryUuid == _selectedCategoryFilter)
              .toList();

    final l10n = context.l10n;
    final groups = _groupByDate(categoryFilteredTxs, todayLabel: l10n.today, yesterdayLabel: l10n.yesterday);
    _visibleGroups = groups;
    final txDays = filteredTxs
        .map((tx) => DateUtils.dateOnly(tx.transactionDate))
        .toSet();
    final dayFilteredTxs = _selectedDay != null
        ? filteredTxs
              .where((tx) =>
                  DateUtils.dateOnly(tx.transactionDate) == _selectedDay)
              .toList()
        : filteredTxs;
    final catGroups = _listView == _HomeListView.byCategory
        ? _groupByCategory(dayFilteredTxs, cats)
        : const <_CatGroup>[];

    // Compute all expense categories for the current period, sorted by amount.
    final expenseTotals = <String, double>{};
    for (final tx in txs.where((t) => t.type == TransactionType.expense)) {
      expenseTotals[tx.categoryUuid] =
          (expenseTotals[tx.categoryUuid] ?? 0) + tx.amount;
    }
    final sortedExpenses = expenseTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final allCatStats = sortedExpenses
        .map((e) {
          final cat = cats.where((c) => c.uuid == e.key).firstOrNull;
          return cat != null ? _CatStat(cat, e.value) : null;
        })
        .whereType<_CatStat>()
        .toList();

    // Clear a stale category filter the moment its category has no more
    // transactions (e.g. all transactions moved to another category).
    if (_selectedCategoryFilter != null &&
        allCatStats.every((s) => s.category.uuid != _selectedCategoryFilter)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _selectedCategoryFilter = null);
      });
    }

    final period = ref.watch(selectedBudgetPeriodProvider);
    final periodOffset = ref.watch(selectedPeriodOffsetProvider);
    // Keep the last known offsets across provider reloads so swipe is never
    // briefly disabled during account switches or transaction mutations.
    final freshOffsets =
        ref.watch(transactionPeriodOffsetsProvider).asData?.value;
    if (freshOffsets != null) _cachedPeriodOffsets = freshOffsets;
    final transactionPeriodOffsets = _cachedPeriodOffsets;
    // Free tier: restrict history to the current month only.
    final effectiveOffsets = ref.watch(accessTierProvider).hasFullHistory
        ? transactionPeriodOffsets
        : const {0};
    final olderPeriodOffset = _olderTransactionPeriodOffset(
      periodOffset,
      effectiveOffsets,
    );
    // Always allow navigating toward the current period even if it has no
    // transactions — fall back to offset 0 so the right chevron is never
    // disabled while the user is stuck in a past period.
    final newerPeriodOffset = periodOffset == 0
        ? null
        : (_newerTransactionPeriodOffset(periodOffset, effectiveOffsets) ?? 0);
    final periodLabel = DateFormat(
      'MMMM yyyy',
    ).format(DateTime(period.budgetYear, period.budgetMonth));
    final isCurrentPeriod = periodOffset == 0;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity > 300 && olderPeriodOffset != null) {
          // Swipe right to the nearest older period with transactions.
          _goToPeriodOffset(olderPeriodOffset);
        } else if (velocity < -300 && newerPeriodOffset != null) {
          // Swipe left to the nearest newer period with transactions.
          _goToPeriodOffset(newerPeriodOffset);
        }
      },
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // Period navigation header
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                key: _periodNavKey,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    tooltip: context.l10n.homePreviousMonth,
                    onPressed: olderPeriodOffset == null
                        ? null
                        : () => _goToPeriodOffset(olderPeriodOffset),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: isCurrentPeriod
                          ? null
                          : () => ref
                                .read(selectedPeriodOffsetProvider.notifier)
                                .reset(),
                      child: Column(
                        children: [
                          Text(
                            periodLabel,
                            textAlign: TextAlign.center,
                            style: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (!isCurrentPeriod)
                            Text(
                              'Tap to return to current month',
                              textAlign: TextAlign.center,
                              style: tt.labelSmall?.copyWith(
                                color: accentColor,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: context.l10n.homeNextMonth,
                    onPressed: newerPeriodOffset == null
                        ? null
                        : () => _goToPeriodOffset(newerPeriodOffset),
                  ),
                ],
              ),
            ),
          ),

          if (!isAllAccounts)
            SliverToBoxAdapter(
              child: KeyedSubtree(
                key: _budgetHeroKey,
                child: _BudgetHero(
                  summary: summary,
                  insights: ref.watch(insightsProvider).asData?.value ?? const [],
                ),
              ),
            ),

          const SliverToBoxAdapter(child: SizedBox(height: 8)),

          if (allCatStats.isNotEmpty && _listView == _HomeListView.byDay)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _TopCategoriesChart(
                      stats: allCatStats,
                      summary: summary,
                      selectedCategoryUuid: _selectedCategoryFilter,
                      onTap: (uuid) => setState(() {
                        _selectedCategoryFilter =
                            _selectedCategoryFilter == uuid ? null : uuid;
                      }),
                    ),
                    if (_selectedCategoryFilter != null &&
                        _listView == _HomeListView.byDay) ...[
                      const SizedBox(height: 10),
                      Builder(builder: (ctx) {
                        final selStat = allCatStats
                            .where(
                              (s) => s.category.uuid == _selectedCategoryFilter,
                            )
                            .firstOrNull;
                        final catColor = selStat != null
                            ? AppTheme.categoryBarColor(
                                uuid: selStat.category.uuid,
                                colorValue: selStat.category.colorValue,
                                colorScheme: cs,
                              )
                            : accentColor;
                        return Row(
                          children: [
                            GestureDetector(
                              onTap: () => setState(
                                  () => _selectedCategoryFilter = null),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: catColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: catColor.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      selStat?.category.name ?? '',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: catColor,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Icon(Icons.close,
                                        size: 13, color: catColor),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      }),
                    ],
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),

          if (_listView == _HomeListView.byCategory) ...[
            SliverToBoxAdapter(
              child: _MonthCalendar(
                year: period.budgetYear,
                month: period.budgetMonth,
                txDays: txDays,
                selectedDay: _selectedDay,
                onDayTap: (day) => setState(() {
                  _selectedDay = _selectedDay == day ? null : day;
                }),
              ),
            ),
            _buildViewToggle(cs, accentColor),
            if (catGroups.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      _selectedDay != null
                          ? 'No transactions on this day.'
                          : 'No transactions yet.\nTap + to add one.',
                      textAlign: TextAlign.center,
                      style: tt.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final catGroup = catGroups[index];
                    if (_selectedDay != null) {
                      return _ExpandableCatGroup(
                        key: ValueKey(catGroup.category.uuid),
                        group: catGroup,
                        cats: cats,
                        summary: summary,
                        initiallyExpanded: true,
                      );
                    }
                    final catColor = AppTheme.categoryBarColor(
                      uuid: catGroup.category.uuid,
                      colorValue: catGroup.category.colorValue,
                      colorScheme: cs,
                    );
                    return InkWell(
                      onTap: () => _showCategoryTimeline(
                          context, catGroup, cats, summary),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 13),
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
                                category: catGroup.category,
                                size: 15,
                                color: catColor,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                catGroup.category.name,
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
                                '${catGroup.count}',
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
                                  summary.formatAmount(catGroup.net.abs()),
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
                    );
                  },
                  childCount: catGroups.length,
                ),
              ),
          ] else ...[
            _buildViewToggle(cs, accentColor),
            if (categoryFilteredTxs.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      _selectedCategoryFilter != null
                          ? 'No transactions in this\ncategory for this period.'
                          : 'No transactions yet.\nTap + to add one.',
                      textAlign: TextAlign.center,
                      style: tt.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final group = groups[index];
                  if (_selectedCategoryFilter != null || _isSearching) {
                    return _ExpandableDayGroup(
                      key: ValueKey(group.day),
                      group: group,
                      cats: cats,
                      summary: summary,
                      initiallyExpanded: true,
                    );
                  }
                  return InkWell(
                    onTap: () => _showDayOverlay(
                      context,
                      group,
                      cats,
                      summary,
                      scopedTxs:
                          _searchQuery.isNotEmpty ? filteredTxs : null,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 13),
                      child: Row(
                        children: [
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
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 88,
                            child: DiscreetAmount(
                              child: Text(
                                summary.formatAmount(group.dayNet.abs()),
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
                  );
                }, childCount: groups.length),
              ),
          ],

          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ),
    );
  }

  SliverToBoxAdapter _buildViewToggle(ColorScheme cs, Color accentColor) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Row(
          children: _HomeListView.values.map((v) {
            final selected = v == _listView;
            final label = switch (v) {
              _HomeListView.byDay      => 'By Day',
              _HomeListView.byCategory => 'By Category',
            };
            return Expanded(
              child: GestureDetector(
                onTap: () => setState(() {
                  _listView = v;
                  if (v != _HomeListView.byCategory) _selectedDay = null;
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primary.withValues(alpha: 0.12)
                        : cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: selected
                          ? cs.primary.withValues(alpha: 0.55)
                          : cs.outlineVariant,
                      width: selected ? 1.5 : 1.0,
                    ),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? accentColor : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  void _showDayOverlay(
    BuildContext context,
    _DayGroup group,
    List<Category> cats,
    BudgetSummary summary, {
    List<Transaction>? scopedTxs,
  }) {
    final l10n = context.l10n;
    final overlayGroups = scopedTxs == null
        ? _visibleGroups
        : _groupByDate(scopedTxs, todayLabel: l10n.today, yesterdayLabel: l10n.yesterday);
    final initialIndex = overlayGroups.indexWhere(
      (visible) => visible.day == group.day,
    );
    if (initialIndex < 0) return;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _DayOverlay(
        dayKeys: overlayGroups.map((g) => g.day).toList(),
        initialIndex: initialIndex,
        cats: cats,
        summary: summary,
        scopedTxs: scopedTxs,
      ),
    );
  }

  void _openSettings(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierColor: AppTheme.deepNimbus.withValues(alpha: 0.54),
      builder: (ctx) {
        final topPad = MediaQuery.paddingOf(context).top;
        final botPad = MediaQuery.paddingOf(context).bottom;
        return Dialog(
          insetPadding: EdgeInsets.fromLTRB(20, topPad + 16, 20, botPad + 16),
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    Text(
                      'Settings',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: Theme.of(ctx).colorScheme.outlineVariant,
              ),
              const Expanded(child: SettingsScreen(isModal: true)),
            ],
          ),
        );
      },
    );
  }

  void _completeTutorial() {
    setState(() => _tutorialDismissed = true);
    ref.read(settingsProvider.notifier).markTutorialComplete();
  }

  List<TutorialStep> _buildTutorialSteps() {
    final smsOptIn = ref.read(settingsProvider).value?.smsOptIn ?? false;
    final l10n = context.l10n;
    return [
        TutorialStep(
          title: l10n.tutorialWelcomeTitle,
          body: l10n.tutorialWelcomeMessage,
        ),
        TutorialStep(
          title: l10n.tutorialBudgetTitle,
          body: l10n.tutorialBudgetMessage,
          spotlightKey: _budgetHeroKey,
          padding: 16,
        ),
        TutorialStep(
          title: l10n.tutorialCarryoverTitle,
          body: l10n.tutorialCarryoverMessage,
          spotlightKey: _settingsIconKey,
          padding: 18,
        ),
        TutorialStep(
          title: l10n.tutorialAddTitle,
          body: l10n.tutorialAddMessage,
          spotlightKey: _addFabKey,
        ),
        if (Platform.isAndroid && smsOptIn)
          TutorialStep(
            title: l10n.tutorialScanTitle,
            body: l10n.tutorialScanMessage,
            spotlightKey: _scanFabKey,
          ),
        TutorialStep(
          title: l10n.tutorialBrowseTitle,
          body: l10n.tutorialBrowseMessage,
          spotlightKey: _periodNavKey,
        ),
        TutorialStep(
          title: l10n.tutorialSettingsTitle,
          body: l10n.tutorialSettingsMessage,
          spotlightKey: _settingsIconKey,
          padding: 18,
          onAdvance: () => _openSettings(context),
        ),
        TutorialStep(
          title: l10n.tutorialDoneTitle,
          body: l10n.tutorialDoneMessage,
        ),
      ];
  }

  void _showCategoryTimeline(
    BuildContext context,
    _CatGroup catGroup,
    List<Category> cats,
    BudgetSummary summary,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CategoryTimeline(
        category: catGroup.category,
        cats: cats,
        summary: summary,
      ),
    );
  }
}

class _DayGroup {
  final DateTime day;
  final String label;
  final double dayNet;
  final List<Transaction> txs;
  _DayGroup(this.day, this.label, this.dayNet, this.txs);
}

List<_DayGroup> _groupByDate(List<Transaction> txs, {String todayLabel = 'Today', String yesterdayLabel = 'Yesterday'}) {
  if (txs.isEmpty) return [];
  final groupTxs = <DateTime, List<Transaction>>{};
  final groupOrder = <DateTime>[];
  for (final tx in txs) {
    final day = DateUtils.dateOnly(tx.transactionDate);
    if (!groupTxs.containsKey(day)) {
      groupTxs[day] = [];
      groupOrder.add(day);
    }
    groupTxs[day]!.add(tx);
  }
  return groupOrder.map((day) {
    final dayTxs = groupTxs[day]!;
    final dayNet = dayTxs.fold(
      0.0,
      (sum, tx) => tx.type == TransactionType.income
          ? sum + tx.amount
          : sum - tx.amount,
    );
    return _DayGroup(day, _dayLabel(day, todayLabel: todayLabel, yesterdayLabel: yesterdayLabel), dayNet, dayTxs);
  }).toList();
}
