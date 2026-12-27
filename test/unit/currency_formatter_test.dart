import 'package:flutter_test/flutter_test.dart';

import 'package:feloosy/core/utils/currency_formatter.dart';

void main() {
  test('uses ISO 4217 minor units', () {
    expect(CurrencyFormatter.formatNumber(1234.5, currencyCode: 'EGP'), '1,234.50');
    expect(CurrencyFormatter.formatNumber(1234.5, currencyCode: 'KWD'), '1,234.500');
    expect(CurrencyFormatter.formatNumber(1234.5, currencyCode: 'JPY'), '1,235');
    expect(CurrencyFormatter.formatNumber(1234.5), '1,234.50');
  });

  test('formatWith places the symbol and drops the sign', () {
    expect(
      CurrencyFormatter.formatWith(
          amount: -12.3, symbol: 'BD', symbolLeading: true, currencyCode: 'BHD'),
      'BD 12.300',
    );
    expect(
      CurrencyFormatter.formatWith(amount: 5, symbol: 'AED', symbolLeading: false),
      '5.00 AED',
    );
  });

  test('formatForEdit never changes the stored value', () {
    expect(CurrencyFormatter.formatForEdit(1.255, currencyCode: 'KWD'), '1.255');
    expect(CurrencyFormatter.formatForEdit(5, currencyCode: 'AED'), '5.00');
    expect(CurrencyFormatter.formatForEdit(100.5, currencyCode: 'JPY'), '100.5');
  });
}
