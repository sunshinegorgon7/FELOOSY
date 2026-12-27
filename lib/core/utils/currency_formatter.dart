import 'package:intl/intl.dart';
import '../../data/models/account.dart';
import '../../data/models/app_settings.dart';

class CurrencyFormatter {
  // ISO 4217 minor units that differ from the usual 2.
  static const _threeDecimal = {'BHD', 'IQD', 'JOD', 'KWD', 'LYD', 'OMR', 'TND'};
  static const _zeroDecimal = {
    'CLP', 'ISK', 'JPY', 'KRW', 'PYG', 'RWF', 'UGX', 'VND', 'XAF', 'XOF',
  };

  static final _formats = <int, NumberFormat>{
    0: NumberFormat('#,##0'),
    2: NumberFormat('#,##0.00'),
    3: NumberFormat('#,##0.000'),
  };

  /// Number of minor-unit decimals for [currencyCode] (2 when unknown/null).
  static int decimalsFor(String? currencyCode) {
    final code = currencyCode?.toUpperCase();
    if (_threeDecimal.contains(code)) return 3;
    if (_zeroDecimal.contains(code)) return 0;
    return 2;
  }

  /// [amount] as plain text for an edit field: the currency's decimals, or more
  /// when rounding to them would change the stored value on save.
  static String formatForEdit(double amount, {String? currencyCode}) {
    final text = amount.toStringAsFixed(decimalsFor(currencyCode));
    return double.parse(text) == amount ? text : amount.toString();
  }

  /// The absolute value of [amount] with grouping and the currency's decimals,
  /// no symbol.
  static String formatNumber(double amount, {String? currencyCode}) =>
      _formats[decimalsFor(currencyCode)]!.format(amount.abs());

  static String format(double amount, AppSettings settings) {
    return formatWith(
      amount: amount,
      symbol: settings.currencySymbol,
      symbolLeading: settings.currencySymbolLeading,
      currencyCode: settings.currencyCode,
    );
  }

  /// Formats in the wallet's own currency. Prefer this over [format] whenever
  /// the amount belongs to a specific account — wallets can differ from the
  /// app-level default currency.
  static String formatForAccount(double amount, Account account) {
    return formatWith(
      amount: amount,
      symbol: account.currencySymbol,
      symbolLeading: account.currencySymbolLeading,
      currencyCode: account.currencyCode,
    );
  }

  static String formatWith({
    required double amount,
    required String symbol,
    required bool symbolLeading,
    String? currencyCode,
  }) {
    final formatted = formatNumber(amount, currencyCode: currencyCode);
    return symbolLeading ? '$symbol $formatted' : '$formatted $symbol';
  }

  static String formatSigned(double amount, AppSettings settings) {
    final prefix = amount >= 0 ? '+' : '-';
    final formatted =
        formatNumber(amount, currencyCode: settings.currencyCode);
    return settings.currencySymbolLeading
        ? '$prefix${settings.currencySymbol} $formatted'
        : '$prefix$formatted ${settings.currencySymbol}';
  }
}
