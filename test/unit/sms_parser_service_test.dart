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

  group('extractMoney', () {
    test('takes the purchase, not the balance', () {
      expect(
        SmsParserService.extractAmount(
            'Purchase of 150.00 EGP at Carrefour. Available balance EGP 3,000.00'),
        150.0,
      );
    });

    test('a number before "AED 50" is not the amount', () {
      expect(SmsParserService.extractAmount('Card 1234 AED 50.00 at Uber'), 50.0);
      expect(SmsParserService.extractAmount('Card 1234 Rs. 500 at Uber'), 500.0);
    });

    test('knows which wallets an amount can belong to', () {
      bool foreign(String body, String wallet) => SmsParserService.isForeign(
          SmsParserService.extractMoney(body)!.currencies, wallet);
      expect(foreign('USD 50.00 at Amazon', 'AED'), isTrue);
      expect(foreign('USD 50.00 at Amazon', 'USD'), isFalse);
      expect(foreign('Dhs 50 at Carrefour', 'AED'), isFalse);
      expect(foreign('Rs.500 debited', 'PKR'), isFalse);
      expect(foreign('75.25 ج.م', 'EGP'), isFalse);
      expect(foreign('75.25 ريال', 'QAR'), isFalse);
      expect(foreign('75.25 ريال', 'AED'), isTrue);
      expect(foreign('Paid 50.00 at X', 'AED'), isFalse); // unknown
    });
  });

  group('Arabic suggestions', () {
    test('recognises purchases, not codes, transfers or salary', () {
      bool looks(String s) => SmsParserService.looksLikeTransaction(s);
      expect(looks('تم خصم مبلغ 150.00 جنيه من بطاقتك عند كارفور'), isTrue);
      expect(looks('تمت عملية شراء بمبلغ 150.00 جنيه'), isTrue);
      expect(looks('رمز التحقق 1234 لعملية شراء بمبلغ 150.00 جنيه'), isFalse);
      expect(looks('تم تحويل مبلغ 150.00 جنيه'), isFalse);
      expect(looks('تم ايداع راتب بمبلغ 5000 جنيه'), isFalse);
    });

    test('reads the shop name', () {
      expect(SmsParserService.extractVendor('تم خصم 150 جنيه عند كارفور مصر بتاريخ 12/05'), 'كارفور مصر');
      expect(SmsParserService.extractVendor('شراء بمبلغ 75 درهم لدى CAREEM QUIK، الرصيد 900'), 'CAREEM QUIK');
    });
  });

  group('matchRule', () {
    SmsRule rule(int id, String keyword, [String type = 'expense']) => SmsRule(
          id: id,
          keyword: keyword,
          categoryUuid: 'c',
          transactionType: type,
          accountIds: const [1],
          createdAt: DateTime(2025),
        );

    test('longest matching keyword wins regardless of order', () {
      final rules = [rule(1, 'Uber'), rule(2, 'Uber Eats')];
      expect(SmsParserService.matchRule('Paid EGP 90 to UBER EATS', rules)?.id, 2);
      expect(SmsParserService.matchRule('Paid EGP 60 to UBER trip', rules)?.id, 1);
    });

    test('an ignore rule beats a longer keyword, only when it matches', () {
      final rules = [rule(1, 'Carrefour Market'), rule(2, 'card 1234', 'ignore')];
      expect(SmsParserService.matchRule('Carrefour Market, CARD  1234', rules)?.id, 2);
      expect(SmsParserService.matchRule('Carrefour Market, card 5678', rules)?.id, 1);
    });

    test('ignores empty keywords', () {
      expect(SmsParserService.matchRule('anything', [rule(1, '  ')]), isNull);
    });
  });
}
