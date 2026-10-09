import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Emits today's local date (time stripped to midnight) and re-emits each time
/// the calendar day rolls over at local midnight. Depending on this provider
/// instead of calling [DateTime.now()] directly ensures that period providers
/// switch at local midnight even when the app stays open overnight — not at UTC
/// midnight or whenever the next unrelated rebuild happens to fire.
final currentDateProvider = StreamProvider<DateTime>((ref) async* {
  yield DateUtils.dateOnly(DateTime.now());

  while (true) {
    final now = DateTime.now();
    // Constructor arithmetic, not add(Duration(days: 1)): on a DST fall-back
    // day (25h) midnight + 24h is 23:00 the same day, which made the delay
    // negative for the last hour and spun this loop with zero-length waits.
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    // +1s buffer so we never fire fractionally early due to timer drift.
    await Future<void>.delayed(
        nextMidnight.difference(now) + const Duration(seconds: 1));
    yield DateUtils.dateOnly(DateTime.now());
  }
});
