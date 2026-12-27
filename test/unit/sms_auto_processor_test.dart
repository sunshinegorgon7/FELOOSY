import 'package:feloosy/app/app_flavor.dart';
import 'package:feloosy/data/models/account.dart';
import 'package:feloosy/data/models/sms_rule.dart';
import 'package:feloosy/data/models/transaction.dart';
import 'package:feloosy/data/repositories/sms_ledger_repository.dart';
import 'package:feloosy/data/repositories/transaction_repository.dart';
import 'package:feloosy/services/sms_auto_processor.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for the processed_sms claim table.
class _FakeLedger implements SmsLedgerRepository {
  final claimed = <String>{};
  @override
  Future<bool> claim(String hash) async => claimed.add(hash);
  @override
  Future<void> release(String hash) async => claimed.remove(hash);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Only the duplicate check is used by the pipeline.
class _FakeTxRepo implements TransactionRepository {
  bool hasManualMatch = false;
  @override
  Future<bool> hasSimilarRecent({
    required int accountId,
    required double amount,
    required String categoryUuid,
    required DateTime around,
    Duration window = const Duration(days: 3),
    bool manualOnly = false,
  }) async =>
      hasManualMatch;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(() => AppFlavor.initialize(Flavor.prod)); // DevLog no-op

  final now = DateTime(2026, 3, 10, 12);
  final account = Account(
    id: 1,
    name: 'Main',
    currencyCode: 'AED',
    currencySymbol: 'AED',
    currencySymbolLeading: false,
    defaultMonthlyBudget: null,
    isFavorite: true,
    createdAt: now,
    updatedAt: now,
  );
  final rule = SmsRule(
    id: 7,
    keyword: 'Carrefour',
    categoryUuid: 'cat',
    transactionType: 'expense',
    accountIds: const [1],
    createdAt: now,
  );
  const body = 'AED 50.00 spent at Carrefour';

  late _FakeLedger ledger;
  late _FakeTxRepo txRepo;
  late List<Transaction> inserted;

  setUp(() {
    ledger = _FakeLedger();
    txRepo = _FakeTxRepo();
    inserted = [];
  });

  Future<List<Transaction>> run({
    String sender = 'BANK',
    String? text,
    bool optedIn = true,
    Future<void> Function(Transaction)? insert,
    DateTime? timestamp,
    bool fromNotification = false,
    String? dedupKey,
    List<SmsRule>? rules,
  }) =>
      processIncomingSms(
        logTag: 'TEST',
        sender: sender,
        body: text ?? body,
        timestamp: timestamp ?? now,
        rules: rules ?? [rule],
        accounts: [account],
        ledger: ledger,
        txRepo: txRepo,
        insert: insert ?? (tx) async => inserted.add(tx),
        smsOptIn: optedIn,
        fromNotification: fromNotification,
        dedupKey: dedupKey,
      );

  test('the same SMS delivered twice creates one transaction', () async {
    await run();
    await run();
    expect(inserted, hasLength(1));
    expect(inserted.single.amount, 50.0);
    expect(inserted.single.transactionDate, now);
    expect(inserted.single.source, 'sms_rule:7');
  });

  for (final fromNotification in [false, true]) {
    test('ignore rule blocks its card only (notification: $fromNotification)',
        () async {
      final rules = [
        rule,
        SmsRule(
          id: 8,
          keyword: 'Wio Personal card 1234',
          categoryUuid: '',
          transactionType: 'ignore',
          accountIds: const [1],
          createdAt: now,
        ),
      ];
      Future<void> alert(String card) => run(
            text: '$body with Wio Personal card $card',
            rules: rules,
            fromNotification: fromNotification,
            dedupKey: fromNotification ? card : null,
          );
      await alert('1234');
      expect(inserted, isEmpty);
      expect(ledger.claimed, isEmpty);
      await alert('5678');
      expect(inserted, hasLength(1));
    });
  }

  test('skips when the user already entered it manually', () async {
    txRepo.hasManualMatch = true;
    await run();
    expect(inserted, isEmpty);
  });

  test('does nothing when SMS opt-in is off', () async {
    await run(optedIn: false);
    expect(inserted, isEmpty);
    expect(ledger.claimed, isEmpty);
  });

  test('bank notifications run even with SMS opt-in off', () async {
    await run(optedIn: false, fromNotification: true, dedupKey: 'k1');
    expect(inserted, hasLength(1));
  });

  test('a re-posted notification with a new time creates one transaction',
      () async {
    await run(fromNotification: true, dedupKey: 'k1', timestamp: now);
    await run(
      fromNotification: true,
      dedupKey: 'k1',
      timestamp: now.add(const Duration(minutes: 2)),
    );
    expect(inserted, hasLength(1));
  });

  test('skips an amount in another currency than the wallet', () async {
    await run(text: 'USD 50.00 spent at Carrefour');
    expect(inserted, isEmpty);
  });

  test('ignores AD- promotional senders', () async {
    await run(sender: 'AD-BANK');
    expect(inserted, isEmpty);
  });

  test('a failed insert releases the claim so a retry succeeds', () async {
    await expectLater(
      run(insert: (_) async => throw StateError('db locked')),
      throwsStateError,
    );
    expect(ledger.claimed, isEmpty);
    await run();
    expect(inserted, hasLength(1));
  });
}
