import 'package:uuid/uuid.dart';

import '../core/utils/dev_log.dart';
import '../data/models/account.dart';
import '../data/models/sms_rule.dart';
import '../data/models/transaction.dart';
import '../data/repositories/sms_ledger_repository.dart';
import '../data/repositories/transaction_repository.dart';
import '../domain/services/sms_parser_service.dart';

const _uuid = Uuid();

/// How close (either side of the SMS time) a manually entered transaction with
/// the same amount + category must be for the SMS to be treated as a duplicate
/// of it. See docs/algorithm-decisions.md → "SMS Auto-Transaction Dedup".
const kSmsManualDuplicateWindow = Duration(days: 1);

/// Reads the SMS receive time sent by SmsReceiver.kt (`timestamp`, ms since
/// epoch, as a string because the native persisted queue stores strings).
/// Messages queued by older builds carry no timestamp — callers fall back to
/// now, which was the previous behaviour for every message.
DateTime? smsTimestampFrom(Map args) {
  final raw = args['timestamp'];
  final ms = raw is int ? raw : int.tryParse('${raw ?? ''}');
  if (ms == null || ms <= 0) return null;
  final ts = DateTime.fromMillisecondsSinceEpoch(ms);
  // Guard against a bogus PDU clock far in the future.
  return ts.isAfter(DateTime.now().add(const Duration(hours: 1))) ? null : ts;
}

/// Shared SMS → transaction pipeline for both entry points (the live
/// foreground stream and the headless background engine), so the two can't
/// drift apart. [insert] performs the actual write — the foreground path routes
/// it through the transactions notifier so providers refresh.
///
/// Returns the transactions that were created.
Future<List<Transaction>> processIncomingSms({
  required String logTag,
  required String sender,
  required String body,
  required DateTime? timestamp,
  required List<SmsRule> rules,
  required List<Account> accounts,
  required SmsLedgerRepository ledger,
  required TransactionRepository txRepo,
  required Future<void> Function(Transaction tx) insert,
  required bool smsOptIn,
  bool fromNotification = false,
  String? dedupKey,
}) async {
  // The Settings switch only hides UI; this is where "off" is enforced.
  // Bank-app notifications are gated by the OS "Notification access" grant
  // instead — without it BankNotificationListener never runs.
  if (!fromNotification && !smsOptIn) {
    await DevLog.log(logTag, 'SMS opt-in is off, skipped');
    return const [];
  }

  // Promotional sender IDs never create transactions, even when a rule
  // keyword appears in the ad copy.
  if (SmsParserService.isIgnoredSender(sender)) {
    await DevLog.log(logTag, 'ignored promotional sender "$sender"');
    return const [];
  }

  final activeRules = rules.where((r) => r.isActive).toList();
  final matched = SmsParserService.matchRule(body, activeRules);
  if (matched == null) {
    await DevLog.log(logTag, 'no rule matched');
    return const [];
  }
  if (matched.isIgnore) {
    await DevLog.log(logTag, 'ignored by rule "${matched.keyword}"');
    return const [];
  }

  final money = SmsParserService.extractMoney(
    body,
    customRegex: matched.amountRegex,
  );
  final amount = money?.amount;
  if (money == null || amount == null || amount <= 0) {
    await DevLog.log(logTag, 'rule "${matched.keyword}" matched but no amount');
    return const [];
  }

  // Atomic claim: the other entry point may be processing this same SMS.
  // Whichever path wins the claim creates the transaction; the other returns
  // here, so the message is never double-counted.
  // A notification is re-posted on every update, often with a fresh time, so
  // it hashes on its slot (dedupKey) + text instead of the time.
  final hash = dedupKey == null
      ? SmsLedgerRepository.hashFor(
          sender: sender, body: body, timestamp: timestamp)
      : SmsLedgerRepository.hashFor(sender: sender, body: '$dedupKey\n$body');
  final claimed = await ledger.claim(hash);
  await DevLog.log(logTag,
      'rule="${matched.keyword}" amount=$amount claim=$claimed hash=${hash.substring(0, 8)}');
  if (!claimed || accounts.isEmpty) return const [];

  final fallbackAccountId =
      accounts.firstWhere((a) => a.isFavorite, orElse: () => accounts.first).id ?? 1;

  final resolvedAccountIds = matched.accountIds
      .where((id) => accounts.any((a) => a.id == id))
      .toList();
  if (resolvedAccountIds.isEmpty) {
    resolvedAccountIds.add(fallbackAccountId);
  }

  final now = DateTime.now();
  // Date the transaction when the SMS arrived, not when it was processed —
  // a queued message replayed on next app open would otherwise land on the
  // replay day, possibly in the next budget period.
  final txDate = timestamp ?? now;
  final created = <Transaction>[];
  try {
    for (final accountId in resolvedAccountIds) {
      // 50 USD must not be booked as 50 in an AED wallet.
      final wallet = accounts.firstWhere((a) => a.id == accountId);
      if (SmsParserService.isForeign(money.currencies, wallet.currencyCode)) {
        await DevLog.log(logTag, 'account $accountId: foreign currency, skipped');
        continue;
      }

      // Second layer: skip if the user already entered this manually.
      final isDuplicate = await txRepo.hasSimilarRecent(
        accountId: accountId,
        amount: amount,
        categoryUuid: matched.categoryUuid,
        around: txDate,
        window: kSmsManualDuplicateWindow,
        manualOnly: true,
      );
      if (isDuplicate) {
        await DevLog.log(logTag, 'account $accountId: matches manual entry, skipped');
        continue;
      }

      final tx = Transaction(
        uuid: _uuid.v4(),
        accountId: accountId,
        amount: amount,
        type: matched.transactionType == 'income'
            ? TransactionType.income
            : TransactionType.expense,
        description: matched.transactionDescription,
        categoryUuid: matched.categoryUuid,
        transactionDate: txDate,
        createdAt: now,
        updatedAt: now,
        source: 'sms_rule:${matched.id}',
      );
      await insert(tx);
      created.add(tx);
      await DevLog.log(logTag, 'account $accountId: inserted $amount');
    }
  } catch (_) {
    // Nothing written yet: release the claim so the queued replay can retry.
    // After a partial write keep it, since a retry would duplicate those rows.
    if (created.isEmpty) await ledger.release(hash);
    rethrow;
  }
  return created;
}
