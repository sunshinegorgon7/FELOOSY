import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';

import '../../core/utils/backup_encryption.dart';
import '../../data/database/backup_tables.dart';
import '../../data/database/database_helper.dart';

class ImportSummary {
  final int transactions;
  final int budgets;
  final int categories;
  const ImportSummary({
    required this.transactions,
    required this.budgets,
    required this.categories,
  });
}

class LocalExportService {
  final DatabaseHelper _db;
  const LocalExportService(this._db);

  // ── Export ───────────────────────────────────────────────────────────────

  Future<String?> export() async {
    final db = await _db.database;
    // v2: every kBackupTable under 'data' + schema_version. v1 (top-level
    // transactions/budgets/categories/settings, no wallets) is still importable.
    final payload = <String, dynamic>{
      'feloosy_backup': true,
      'version': 2,
      'schema_version': DatabaseHelper.schemaVersion,
      'exported_at': DateTime.now().millisecondsSinceEpoch,
      'data': await dumpBackupTables(db),
    };

    final encrypted = await BackupEncryption.encrypt(utf8.encode(jsonEncode(payload)));
    final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final fileName = 'feloosy_$ts.feloosybkp';

    final savedPath = await FilePicker.saveFile(
      dialogTitle: 'Save FELOOSY Backup',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: ['feloosybkp'],
      bytes: Uint8List.fromList(encrypted),
    );

    if (savedPath == null) return null;

    return fileName;
  }

  // ── Import ───────────────────────────────────────────────────────────────

  /// Parses a backup file and returns counts without writing to the DB.
  Future<ImportSummary> preview(String filePath) async {
    return _summarize(_tablesOf(await _parse(filePath)));
  }

  /// Commits the import, replacing local data with the tables in the backup
  /// file. Tables the file doesn't contain are left untouched.
  Future<ImportSummary> commit(String filePath) async {
    final tables = _tablesOf(await _parse(filePath));
    final db = await _db.database;
    await db.transaction((txn) => restoreBackupTables(txn, tables));
    return _summarize(tables);
  }

  /// Normalises v1 and v2 files to a {table: rows} map.
  Map<String, dynamic> _tablesOf(Map<String, dynamic> data) {
    if ((data['version'] as int? ?? 0) >= 2) {
      return data['data'] as Map<String, dynamic>;
    }
    // v1: no accounts — restoreBackupTables recreates placeholder wallets for
    // any account ids the transactions reference that don't exist here.
    final settings = data['settings'] as Map?;
    return {
      'transactions': data['transactions'] as List? ?? const [],
      'budgets': data['budgets'] as List? ?? const [],
      if (data['categories'] != null) 'categories': data['categories'],
      if (settings != null) 'app_settings': [
        {...settings, 'id': 1},
      ],
    };
  }

  ImportSummary _summarize(Map<String, dynamic> tables) => ImportSummary(
        transactions: (tables['transactions'] as List? ?? const []).length,
        budgets: (tables['budgets'] as List? ?? const []).length,
        categories: (tables['categories'] as List? ?? const []).length,
      );

  // ── Internal ─────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _parse(String filePath) async {
    final rawBytes = await File(filePath).readAsBytes();

    List<int> jsonBytes;
    if (BackupEncryption.isEncrypted(rawBytes)) {
      final decrypted = await BackupEncryption.decrypt(rawBytes);
      if (decrypted == null) {
        throw const FormatException('Backup file could not be decrypted.');
      }
      jsonBytes = decrypted;
    } else {
      // Backwards compatibility: accept old plain-JSON backups.
      jsonBytes = rawBytes;
    }

    final Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(jsonBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw const FormatException('File is not a valid FELOOSY backup.');
    }
    if (data['feloosy_backup'] != true) {
      throw const FormatException('Not a FELOOSY backup file.');
    }
    final version = data['version'] as int? ?? 0;
    final schema = data['schema_version'] as int? ?? 0;
    if (version > 2 || schema > DatabaseHelper.schemaVersion) {
      throw const FormatException(
          'This backup was made by a newer version of FELOOSY. '
          'Update the app to import it.');
    }
    return data;
  }
}
