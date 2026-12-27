# FELOOSY

FELOOSY is a local-first personal budgeting app for iOS and Android. The model is intentionally simple: wallets hold balances, transactions move money in or out, and budget periods reset on the user's chosen month-start day.

## Features

- **Fast expense and income logging** - amount-first entry, description autocomplete, frequent categories, and inline category creation.
- **Multiple wallets** - per-wallet currency, default monthly budget, month-start override, carry-over toggle, and favorite wallet support.
- **Budget periods** - current and past period navigation with wallet filtering and automatic budget-row creation.
- **Budget carry-over** - per-wallet toggle that rolls any unused monthly surplus forward into the next period; disabled by default.
- **History** - monthly or yearly transaction groups with expandable category charts and filters.
- **Categories** - built-in expense and income categories, custom colors/icons, and active/inactive management.
- **Recurring transactions** - daily, weekly, monthly, and annual repeats with single-occurrence or future-occurrence edits.
- **Local insights** - completed periods are summarized with local rule-based insights.
- **SMS rules** - Android automation for matching bank SMS messages, scanning past SMS, and importing matched transactions.
- **Backups** - Google Drive `appDataFolder` backup/restore plus local JSON export/import.
- **Home screen widgets** - native Android and iOS budget summary widgets kept in sync from Flutter.
- **Themes and settings** - light, dark, or system theme, currency selection, custom month start, reset, and developer snapshot mode.
- **Monetization** - Pro lifetime purchase unlocks gated features in production; dev flavor treats Pro gates as unlocked.

## Tech Stack

| Layer | Choice |
| --- | --- |
| App | Flutter / Dart |
| State | Riverpod manual `Provider`, `NotifierProvider`, and `AsyncNotifierProvider` |
| Database | SQLite via `sqflite` (schema v33) |
| Navigation | GoRouter |
| Insights | Local rule-based insights (`InsightsService`) |
| Cloud backup | Google Sign-In + Google Drive `appDataFolder` |
| Purchases | `in_app_purchase` + `flutter_secure_storage` |
| Home widget bridge | `home_widget` plus native Android/iOS widget code |
| Android native bridges | Kotlin `EventChannel` / `MethodChannel` for SMS, inbox scan, widget, and window-focus hooks |

## Getting Started

Install dependencies:

```bash
flutter pub get
```

Run the app on Android:

```bash
# Dev flavor -> feloosy_dev.db, debug banner, Pro gates unlocked
flutter run --flavor dev -t lib/main_dev.dart

# Prod flavor -> feloosy.db
flutter run --flavor prod -t lib/main.dart
```

Run the app on iOS with the Dart entry point directly:

```bash
flutter run -t lib/main_dev.dart
flutter run -t lib/main.dart
```

Useful commands:

```bash
# Tests
flutter test
flutter test test/widget_test.dart

# Static analysis
dart analyze

# Android builds
flutter build apk --flavor prod -t lib/main.dart
flutter build appbundle --flavor prod -t lib/main.dart

# iOS build
flutter build ios -t lib/main.dart
```

The codebase uses no code generation (no Riverpod/Freezed/json generated files).

## Release signing

Release builds use the key described in `android/key.properties` (not in git). Without that file they fall back to the debug key, which is only good for local testing.

```properties
storeFile=release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

`storeFile` is relative to `android/`. The GitHub build needs these secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Register the key's SHA-1 for `com.feloosy.app` in Firebase, or Google sign-in will fail.

## Architecture

```text
lib/
|-- app/           # App shell, router, theme, and flavor setup
|-- core/          # Constants and shared utilities
|-- data/          # SQLite helper, models, and repositories
|-- domain/        # Entities and stateless business services
|-- providers/     # Riverpod state and dependency injection
|-- presentation/  # Screens and widgets
|-- services/      # Runtime integration services
`-- dev/           # Snapshot/test-data tooling
```

Data flow is one way: UI watches a provider, the provider calls a repository or service, and repositories talk to `DatabaseHelper`. SQLite is the source of truth. Google Drive backup is on-demand, with a silent backup attempt when the app pauses and a signed-in Drive account is available.

## Flavors

`AppFlavor` is initialized by the Dart entry point:

| Entry point | Flavor | Database |
| --- | --- | --- |
| `lib/main_dev.dart` | `dev` | `feloosy_dev.db` |
| `lib/main.dart` | `prod` | `feloosy.db` |

Android also defines matching Gradle product flavors, `dev` and `prod`, in `android/app/build.gradle.kts`.

## Database

The SQLite schema is currently version 33. Main tables:

| Table | Purpose |
| --- | --- |
| `accounts` | Wallets, currencies, default budgets, favorites, month-start overrides |
| `transactions` | Expenses/income, account link, category link, date, and source (`manual`, `recurring:*`, `sms_rule:*`, `carryover`) |
| `budgets` | Per-account monthly budget rows, unique by account/year/month |
| `categories` | Built-in and custom categories, icon/color metadata, income/expense type |
| `app_settings` | Global settings, theme, backup timestamp, tutorial completion |
| `ai_analysis_cache` | Cached local period summaries and retry metadata |
| `sms_rules` | Keyword/regex rules for SMS transaction creation |
| `sms_rule_accounts` | Many-to-many junction linking SMS rules to accounts |
| `sms_suggestion_feedback` | Accept/reject tracking for SMS rule suggestions |
| `recurring_rules` | Repeat transaction definitions and generation cursor |
| `processed_sms` | Device-local SMS redelivery ledger (not backed up) |

## Native Integrations

- **Google Drive backup** stores private JSON backups in Drive `appDataFolder`, keeps a manifest hash to skip unchanged backups, and retains the five newest backup files.
- **Local export/import** shares or restores a FELOOSY JSON backup file.
- **Android SMS automation** uses `RECEIVE_SMS`, `READ_SMS`, `SmsReceiver`, and inbox scanning through `MainActivity`.
- **Home widgets** live in `android/app/src/main/kotlin/com/feloosy/app/widget/` and `ios/FeloosyWidget/`. `FeloosyApp` listens to account, transaction, budget, and settings changes and schedules widget sync.
- **Purchases** use store products plus secure storage. Pro product ID: `feloosy_pro_lifetime`. Dev flavor returns purchased by default.

## Project Notes

- Default category UUIDs in `lib/core/constants/default_categories.dart` are stable foreign keys; do not change them casually.
- `PRODUCT.md` describes product positioning and monetization intent.
- `DESIGN.md` and `DESIGN.json` describe design direction.
- `CLAUDE.md` contains implementation guidance and codebase conventions.

## Version

**1.4.5** (build 284)
