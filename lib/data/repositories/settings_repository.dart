import '../database/database_helper.dart';
import '../models/app_settings.dart';

class SettingsRepository {
  final DatabaseHelper _db;
  SettingsRepository(this._db);

  Future<AppSettings> get() async {
    final db = await _db.database;
    final rows = await db.query('app_settings', where: 'id = 1');
    if (rows.isEmpty) {
      final defaults = AppSettings.defaults;
      await db.insert('app_settings', defaults.toMap());
      return defaults;
    }
    return AppSettings.fromMap(rows.first);
  }

  /// Saves user-editable fields. `last_backup_at` is written only by the backup
  /// service, so a stale in-memory copy can't overwrite it.
  Future<void> save(AppSettings settings) async {
    final db = await _db.database;
    await db.update(
      'app_settings',
      settings.toMap()..remove('last_backup_at'),
      where: 'id = 1',
    );
  }
}
