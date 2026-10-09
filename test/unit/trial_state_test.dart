import 'package:flutter_test/flutter_test.dart';

import 'package:feloosy/providers/trial_provider.dart';

void main() {
  test('active within 14 days', () {
    final s = TrialState(startDate: DateTime.now().subtract(const Duration(days: 3)));
    expect(s.isActive, isTrue);
    expect(s.daysRemaining, 11);
  });

  test('expired after 14 days', () {
    final s = TrialState(startDate: DateTime.now().subtract(const Duration(days: 15)));
    expect(s.isActive, isFalse);
    expect(s.hasExpired, isTrue);
  });

  test('clock set before the trial start does not extend the trial', () {
    final s = TrialState(startDate: DateTime.now().add(const Duration(days: 30)));
    expect(s.isActive, isFalse);
    expect(s.daysRemaining, 0);
  });

  test('opted out is never active', () {
    final s = TrialState(startDate: DateTime.now(), isOptedOut: true);
    expect(s.isActive, isFalse);
  });
}
