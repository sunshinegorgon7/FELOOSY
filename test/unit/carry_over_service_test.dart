import 'package:flutter_test/flutter_test.dart';

import 'package:feloosy/services/carry_over_service.dart';

CarryOverSource src(double budget, double expenses,
        {double income = 0, bool? active}) =>
    CarryOverSource(
      budget: budget,
      expenses: expenses,
      income: income,
      hasActivity: active ?? (expenses > 0 || income > 0),
    );

void main() {
  final chain = CarryOverService.computeChain;

  test('surplus and deficit carry as a running balance', () {
    // 1000 budget, 800 spent → +200; then 1000 budget, 1300 spent → 200-300.
    expect(chain([src(1000, 800), src(1000, 1300)]), [200, -100]);
  });

  test('deficit persists until spending catches up (May/June regression)', () {
    // May ends -1739.11; June is 94.96 better than budget. July must inherit
    // -1644.15, not +94.96.
    final nets = chain([src(1000, 2739.11), src(1000, 905.04)]);
    expect(nets[0], closeTo(-1739.11, 1e-9));
    expect(nets[1], closeTo(-1644.15, 1e-9));
  });

  test('inherited balance rolls through a period with no activity', () {
    expect(chain([src(1000, 900), src(1000, 0)]), [100, 1100]);
  });

  test('nothing carries out of an empty first period', () {
    expect(chain([src(1000, 0), src(1000, 400)]), [0, 600]);
  });

  test('no budget and no inherited balance carries nothing', () {
    expect(chain([src(0, 50)]), [0]);
  });

  test('floating-point residue rounds to exactly zero', () {
    final nets = chain([src(1000, 333.33 + 333.33 + 333.34)]);
    expect(nets.single, 0);
    expect(nets.single.isNegative, isFalse, reason: 'no -0.0');
  });

  test('keeps three-decimal currencies intact', () {
    expect(chain([src(100, 99.125)]), [0.875]);
  });
}
