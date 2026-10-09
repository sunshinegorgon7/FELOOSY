# Bank App Notification Capture (Android)

**Goal:** create transactions from bank-app notifications, as SMS parsing does today, since banks are moving away from SMS. iOS has no API for reading other apps' notifications, so this is Android only.

## Design

- **Source:** `BankNotificationListener.kt` (`NotificationListenerService`). It runs only while the user has granted FELOOSY *Notification access* in system settings. That grant is the opt-in, so the in-app `sms_opt_in` flag does not apply to notifications.
- **User-picked allowlist:** in Settings → Bank apps, the user ticks their bank apps from the installed apps that have a launcher icon. Android allows listing these through a `<queries>` LAUNCHER entry, so no `QUERY_ALL_PACKAGES` is needed. The picks are stored natively in SharedPreferences (`BankNotificationPrefs`), so `BankNotificationListener` filters before any text is read or a Flutter engine starts. Every other app's notification is dropped. The picks are device-specific, so they are not backed up.
- **Shared pipeline:** the listener builds the same payload as `SmsReceiver` (`body` = title + big text/text, `sender` = package name, `timestamp`), plus `source: notification` and `dedup_key` (`StatusBarNotification.key`). From there it uses the same path as SMS: the `SmsSink` queue, the headless engine (`startBackgroundEngine`), `processIncomingSms`, the rules, the parser and the claim ledger.
- **Skipped:** group-summary notifications (they repeat their children) and notifications with empty text.
- **Rules:** the existing keyword rules match notification text. No schema change.
- **Settings:** a "Bank apps" picker row (shown once access is granted) and a "Bank App Notifications" tile under Automations. It shows the access state, shows an in-app disclosure, then opens system settings. Turning it off also happens in system settings, because an app can't revoke the access itself. SMS Rules are shown when SMS opt-in **or** notification access is on.

## Not in scope

- History scan / rule suggestions: there is no notification inbox, only from the moment access is granted.
- Per-rule app binding (a rule only matches one bank app). Add it if two banks' texts collide.
- iOS.
- App icons in the picker (names + package ids only).

## Open items

- Privacy policy (`privacy_policy_screen.dart`, `docs/privacy_policy.html`) must disclose notification reading before release.
- Check current Play policy wording for notification-listener apps before submitting.
