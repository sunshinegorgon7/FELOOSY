import 'package:flutter_test/flutter_test.dart';

import 'package:feloosy/data/models/recurring_rule.dart';
import 'package:feloosy/services/recurring_transaction_service.dart';

void main() {
  DateTime next(DateTime cursor, RecurringFrequency f, DateTime start) =>
      RecurringTransactionService.nextOccurrenceAfter(cursor, f, start);

  group('nextOccurrenceAfter', () {
    // Every step must be a calendar day, whatever the local timezone's DST
    // rules: the old `add(Duration(days: 1))` stalled on a 25h fall-back day
    // and inserted the same occurrence forever. Walking a full year covers
    // any DST transition the test machine's timezone has.
    test('daily advances exactly one calendar day, all year', () {
      final start = DateTime(2025, 1, 1);
      var cursor = start;
      for (var i = 0; i < 366; i++) {
        final n = next(cursor, RecurringFrequency.daily, start);
        expect(n, DateTime(cursor.year, cursor.month, cursor.day + 1));
        expect(n.hour, 0, reason: 'occurrences stay at local midnight');
        cursor = n;
      }
    });

    test('weekly keeps its weekday all year', () {
      final start = DateTime(2025, 1, 6); // Monday
      var cursor = start;
      for (var i = 0; i < 53; i++) {
        cursor = next(cursor, RecurringFrequency.weekly, start);
        expect(cursor.weekday, DateTime.monday);
      }
    });

    test('monthly anchors to start day and clamps short months', () {
      final start = DateTime(2025, 1, 31);
      expect(next(start, RecurringFrequency.monthly, start), DateTime(2025, 2, 28));
      expect(next(DateTime(2025, 2, 28), RecurringFrequency.monthly, start),
          DateTime(2025, 3, 31));
    });

    test('annually handles Feb 29', () {
      final start = DateTime(2024, 2, 29);
      expect(next(start, RecurringFrequency.annually, start), DateTime(2025, 2, 28));
    });
  });

  group('occurrenceUuid', () {
    test('is deterministic per rule and date, ignoring time of day', () {
      final a = RecurringTransactionService.occurrenceUuid(
          'rule-1', DateTime(2025, 3, 1));
      final b = RecurringTransactionService.occurrenceUuid(
          'rule-1', DateTime(2025, 3, 1, 15, 30));
      expect(a, b);
    });

    test('differs across rules and dates', () {
      final base = RecurringTransactionService.occurrenceUuid(
          'rule-1', DateTime(2025, 3, 1));
      expect(
          RecurringTransactionService.occurrenceUuid('rule-2', DateTime(2025, 3, 1)),
          isNot(base));
      expect(
          RecurringTransactionService.occurrenceUuid('rule-1', DateTime(2025, 3, 2)),
          isNot(base));
    });
  });
}
