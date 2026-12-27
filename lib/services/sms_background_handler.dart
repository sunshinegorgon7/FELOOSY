import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app/app_flavor.dart';
import '../core/utils/dev_log.dart';
import '../data/database/database_helper.dart';
import '../data/repositories/account_repository.dart';
import '../data/repositories/budget_repository.dart';
import '../data/repositories/category_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/sms_ledger_repository.dart';
import '../data/repositories/sms_rule_repository.dart';
import '../data/repositories/transaction_repository.dart';
import 'home_widget_sync_service.dart';
import 'sms_auto_processor.dart';

const _channel = MethodChannel('com.feloosy/sms_background');

@pragma('vm:entry-point')
void smsBackgroundHandler() {
  WidgetsFlutterBinding.ensureInitialized();

  _channel.setMethodCallHandler((call) async {
    if (call.method == 'sms') {
      // `processed` must be sent on every path — it is what lets the native
      // side destroy this engine and finish the receiver's pendingResult.
      // An uncaught exception here used to leak both. `ok: false` keeps the
      // message in the native queue so the next app open retries it.
      var ok = false;
      try {
        final args = call.arguments as Map;
        final isDev = args['isDev'] as bool? ?? false;
        await AppFlavor.initialize(isDev ? Flavor.dev : Flavor.prod);

        final body = args['body'] as String? ?? '';
        final sender = args['sender'] as String? ?? '';
        final timestamp = smsTimestampFrom(args);
        await DevLog.log(
            'BG', 'engine started, from="$sender" body="${_preview(body)}"');
        if (body.isNotEmpty) {
          await _processSms(
            sender: sender,
            body: body,
            timestamp: timestamp,
            fromNotification: args['source'] == 'notification',
            dedupKey: args['dedup_key'] as String?,
          );
        }
        ok = true;
      } catch (e) {
        await DevLog.log('BG', 'processing failed: $e');
      } finally {
        _channel.invokeMethod('processed', {'ok': ok});
      }
    }
  });

  _channel.invokeMethod('ready', null);
}

Future<void> _processSms({
  required String sender,
  required String body,
  required DateTime? timestamp,
  required bool fromNotification,
  required String? dedupKey,
}) async {
  final db = DatabaseHelper.instance;
  final txRepo = TransactionRepository(db);
  final budgetRepo = BudgetRepository(db);
  final accounts = await AccountRepository(db).getAll();
  final settings = await SettingsRepository(db).get();

  final created = await processIncomingSms(
    logTag: 'BG',
    sender: sender,
    body: body,
    timestamp: timestamp,
    rules: await SmsRuleRepository(db).getAll(),
    accounts: accounts,
    ledger: SmsLedgerRepository(db),
    txRepo: txRepo,
    insert: (tx) async {
      await budgetRepo.ensureForDate(
        accounts.firstWhere((a) => a.id == tx.accountId),
        tx.transactionDate,
        globalMonthStartDay: settings.monthStartDay,
      );
      await txRepo.insert(tx);
    },
    smsOptIn: settings.smsOptIn,
    fromNotification: fromNotification,
    dedupKey: dedupKey,
  );

  // Refresh the home widget so it reflects the new transaction even though the
  // app process is dead — otherwise the widget stays stale until next open.
  if (created.isNotEmpty) {
    await syncWidgetFromRepos(
      accounts: accounts,
      settingsRepo: SettingsRepository(db),
      txRepo: txRepo,
      budgetRepo: budgetRepo,
      categoryRepo: CategoryRepository(db),
    );
    await DevLog.log('BG', 'widget synced');
  }
}

String _preview(String body) =>
    body.length <= 40 ? body : '${body.substring(0, 40)}…';
