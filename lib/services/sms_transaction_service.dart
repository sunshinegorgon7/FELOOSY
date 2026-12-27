import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/dev_log.dart';
import '../data/models/transaction.dart';
import '../providers/accounts_provider.dart';
import '../providers/database_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/sms_rules_provider.dart';
import '../providers/transactions_provider.dart';
import 'sms_auto_processor.dart';

class SmsTransactionService {
  static const _channel = EventChannel('com.feloosy/sms');
  static const _queue = MethodChannel('com.feloosy/sms_inbox');

  StreamSubscription<dynamic>? _sub;

  void start(WidgetRef ref, {void Function(Transaction)? onCreated}) {
    if (!Platform.isAndroid) return;
    _sub?.cancel();
    _sub = _channel.receiveBroadcastStream().listen(
      (event) async {
        try {
          await _onSms(ref, event as Map, onCreated: onCreated);
          // Until this arrives the message stays queued natively and is sent
          // again on the next resume; the claim ledger stops double inserts.
          await _queue.invokeMethod('processed', event);
        } catch (e) {
          await DevLog.log('FG', 'failed, left in queue: $e');
        }
      },
      onError: (_) {},
    );
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
  }

  Future<void> _onSms(
    WidgetRef ref,
    Map event, {
    void Function(Transaction)? onCreated,
  }) async {
    final body = event['body'] as String? ?? '';
    final sender = event['sender'] as String? ?? '';
    if (body.isEmpty) return;

    await DevLog.log('FG', 'received from="$sender" body="${_preview(body)}"');

    final created = await processIncomingSms(
      logTag: 'FG',
      sender: sender,
      body: body,
      timestamp: smsTimestampFrom(event),
      rules: await ref.read(smsRulesProvider.future),
      accounts: await ref.read(accountsProvider.future),
      ledger: ref.read(smsLedgerRepositoryProvider),
      txRepo: ref.read(transactionRepositoryProvider),
      insert: (tx) => ref.read(transactionsProvider.notifier).add(tx),
      smsOptIn: (await ref.read(settingsProvider.future)).smsOptIn,
      fromNotification: event['source'] == 'notification',
      dedupKey: event['dedup_key'] as String?,
    );
    if (onCreated != null) created.forEach(onCreated);
  }

  static String _preview(String body) =>
      body.length <= 40 ? body : '${body.substring(0, 40)}…';
}
