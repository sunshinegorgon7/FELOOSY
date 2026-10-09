import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';

/// Records which SMS messages have already produced an auto-transaction, so the
/// two independent consumers — the foreground queue-replay and the headless
/// background engine — can never both create a transaction for the same message.
class SmsLedgerRepository {
  final DatabaseHelper _db;
  SmsLedgerRepository(this._db);

  /// Stable key for an SMS: sender + body, plus the receive [timestamp] when
  /// known. Including the timestamp keeps two genuinely separate messages with
  /// identical text (same amount at the same merchant, no balance in the body)
  /// from collapsing into one, while a redelivery of the same message — which
  /// carries the same PDU timestamp — still hashes identically. Messages queued
  /// by older builds have no timestamp and hash on sender + body as before.
  static String hashFor({
    required String sender,
    required String body,
    DateTime? timestamp,
  }) {
    final ts = timestamp == null ? '' : '\n${timestamp.millisecondsSinceEpoch}';
    return sha256.convert(utf8.encode('$sender\n$body$ts')).toString();
  }

  /// Atomically claims [hash] for processing. Returns true for the first caller
  /// and false for every subsequent one.
  ///
  /// `INSERT OR IGNORE` on the primary key is atomic across the separate SQLite
  /// connections used by the app isolate and the background-engine isolate
  /// (SQLite serialises writers with a file lock), so exactly one caller wins
  /// the race even when both check at the same instant.
  Future<bool> claim(String hash) async {
    final db = await _db.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    // Insert and changes() run inside one transaction so no other write on
    // this connection can land between them and skew the changes() count.
    final changed = await db.transaction((txn) async {
      await txn.rawInsert(
        'INSERT OR IGNORE INTO processed_sms(hash, created_at) VALUES(?, ?)',
        [hash, now],
      );
      return Sqflite.firstIntValue(await txn.rawQuery('SELECT changes()')) ?? 0;
    });

    // Keep the ledger bounded — 30 days is far longer than any redelivery window.
    await db.delete(
      'processed_sms',
      where: 'created_at < ?',
      whereArgs: [
        DateTime.now()
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
      ],
    );

    return changed == 1;
  }

  /// Undoes [claim] when the transaction could not be written, so a retry of
  /// the same SMS is not rejected as already processed.
  Future<void> release(String hash) async {
    final db = await _db.database;
    await db.delete('processed_sms', where: 'hash = ?', whereArgs: [hash]);
  }
}
