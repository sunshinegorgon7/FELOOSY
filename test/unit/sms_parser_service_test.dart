import 'package:flutter_test/flutter_test.dart';

import 'package:feloosy/data/models/sms_rule.dart';
import 'package:feloosy/domain/services/sms_parser_service.dart';

void main() {
  group('isIgnoredSender', () {
    test('ignores the AD- promotional prefix', () {
      expect(SmsParserService.isIgnoredSender('AD-CIB'), isTrue);
      expect(SmsParserService.isIgnoredSender('AD-EmiratesNBD'), isTrue);
    });

    test('is case-insensitive', () {
      expect(SmsParserService.isIgnoredSender('ad-cib'), isTrue);
      expect(SmsParserService.isIgnoredSender('Ad-Cib'), isTrue);
    });

    test('tolerates surrounding whitespace', () {
      expect(SmsParserService.isIgnoredSender('  AD-CIB '), isTrue);
    });

    test('matches non-ASCII dash variants used by some aggregators', () {
      expect(SmsParserService.isIgnoredSender('AD‑CIB'), isTrue);
      expect(SmsParserService.isIgnoredSender('AD–CIB'), isTrue);
    });

    test('does not ignore legitimate bank senders', () {
      for (final sender in [
        'CIB',
        'ADCB', // Abu Dhabi Commercial Bank — starts with "AD" but no dash
        'ADIB',
        'ADIB-Alerts',
        'BankAD-Promo', // prefix only, never mid-string
        'HSBC',
        '+201234567890',
        '',
      ]) {
        expect(
          SmsParserService.isIgnoredSender(sender),
          isFalse,
          reason: 'sender "$sender" should not be treated as promotional',
        );
      }
    });
  });

  group('extractAmount', () {
    test('reads CURRENCY AMOUNT form', () {
      expect(SmsParserService.extractAmount('Purchase of EGP 150.00 at X'), 150.0);
      expect(SmsParserService.extractAmount('AED 16,000.00 debited'), 16000.0);
      expect(SmsParserService.extractAmount('KD 25.000 spent'), 25.0);
    });

    test('reads AMOUNT CURRENCY form', () {
      expect(SmsParserService.extractAmount('150.00 EGP paid'), 150.0);
      expect(SmsParserService.extractAmount('250AED charged'), 250.0);
    });

    test('requireCurrencyCode skips the bare-decimal fallback', () {
      const body = 'Your code expires at 9.30 PM';
      expect(SmsParserService.extractAmount(body), 9.30);
      expect(
        SmsParserService.extractAmount(body, requireCurrencyCode: true),
        isNull,
      );
    });
  });

  group('extractAmount hardening', () {
    test('does not read a currency code out of the tail of a word', () {
      // "SALE" must not be read as "LE 50"; the real amount comes later.
      expect(
        SmsParserService.extractAmount('FLASH SALE 50% at STORE. EGP 120.00 debited'),
        120.0,
      );
    });

    test('parses Arabic-Indic digits and separators', () {
      expect(SmsParserService.extractAmount('تم خصم ١٬٢٥٠٫٥٠ ج.م من بطاقتك'), 1250.5);
    });

    test('recognises Arabic currency names', () {
      expect(SmsParserService.extractAmount('شراء بمبلغ 75.25 جنيه'), 75.25);
      expect(SmsParserService.extractAmount('درهم 40 عند المتجر'), 40.0);
    });

    test('a stray comma after a currency code is not an amount', () {
      expect(SmsParserService.extractAmount('Dhs, total 55.00 AED'), 55.0);
    });

    test('a reference ID that starts with a shorthand is not an amount', () {
      expect(SmsParserService.extractAmount('Ref TL4471: AED 50.00 spent at Carrefour'), 50.0);
      expect(SmsParserService.extractAmount('Card x1234 used. Txn ID RM20391. Amount EGP 150.00'), 150.0);
      expect(SmsParserService.extractAmount('Auth code: BD9921 for KWD 12.500 at Talabat'), 12.5);
    });

    test('shorthands still read with a space or their own dot/dollar', () {
      expect(SmsParserService.extractAmount('Rs 500 debited'), 500.0);
      expect(SmsParserService.extractAmount('Rs.500 debited'), 500.0);
      expect(SmsParserService.extractAmount(r'R$50.00 compra'), 50.0);
      expect(SmsParserService.extractAmount('SR 1,250 paid'), 1250.0);
    });
  });

  group('matchRule', () {
    SmsRule rule(int id, String keyword) => SmsRule(
          id: id,
          keyword: keyword,
          categoryUuid: 'c',
          transactionType: 'expense',
          accountIds: const [1],
          createdAt: DateTime(2025),
        );

    test('longest matching keyword wins regardless of order', () {
      final rules = [rule(1, 'Uber'), rule(2, 'Uber Eats')];
      expect(SmsParserService.matchRule('Paid EGP 90 to UBER EATS', rules)?.id, 2);
      expect(SmsParserService.matchRule('Paid EGP 60 to UBER trip', rules)?.id, 1);
    });

    test('ignores empty keywords', () {
      expect(SmsParserService.matchRule('anything', [rule(1, '  ')]), isNull);
    });
  });
}
