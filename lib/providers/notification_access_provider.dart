import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _channel = MethodChannel('com.feloosy/notifications');

/// Whether FELOOSY holds Android "Notification access", the OS-level opt-in
/// for reading bank app notifications (BankNotificationListener.kt).
/// Re-checked on app resume, since it is granted in system settings.
final notificationAccessProvider = FutureProvider<bool>((ref) async {
  if (!Platform.isAndroid) return false;
  return await _channel.invokeMethod<bool>('isEnabled') ?? false;
});

Future<void> openNotificationAccessSettings() =>
    _channel.invokeMethod('openSettings');

/// Installed apps with a launcher icon, sorted by name — the bank-app picker.
Future<List<({String package, String label})>> listLaunchableApps() async {
  final raw = await _channel.invokeListMethod<Map>('listApps') ?? const [];
  return [
    for (final m in raw)
      (package: m['package'] as String, label: m['label'] as String),
  ];
}

/// Package names of the bank apps whose notifications are read. Stored
/// natively so BankNotificationListener can filter before Flutter starts.
final selectedBankAppsProvider = FutureProvider<Set<String>>((ref) async {
  if (!Platform.isAndroid) return const {};
  final raw = await _channel.invokeListMethod<String>('getSelected') ?? const [];
  return raw.toSet();
});

Future<void> setSelectedBankApps(Set<String> packages) =>
    _channel.invokeMethod('setSelected', {'packages': packages.toList()});
