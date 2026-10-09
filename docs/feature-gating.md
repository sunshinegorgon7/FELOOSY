# Feature Gating — Free vs Pro

Living matrix. Update this file every time a feature ships or a limit changes. The code gate (`access_tier_provider.dart`) and this doc must stay aligned.

**Tier resolution order (`accessTierProvider`, synchronous):**
1. Dev flavor → always `pro` (no paywall ever in dev)
2. Valid license key (`licenseProvider`) → `pro`
3. Lifetime purchase (`purchaseProvider`) → `pro`
4. Active 14-day trial (`trialProvider`) → `pro`
5. Otherwise → `free`

Any async provider still loading resolves as not-granted, so the tier is `free` until proven otherwise. `proSourceProvider` reports *how* Pro was obtained (`trial` / `purchase` / `license`).

**Product:** `feloosy_pro_lifetime` — one-time, $9.99. No subscriptions.

---

## Feature Matrix

| Feature | Free | Pro | Gate (`AccessTier` getter) | Enforced in |
|---|---|---|---|---|
| **Wallets** | 1 | Unlimited | `maxWallets` | `ManageAccountsScreen` |
| **Transactions / wallet / budget period** | 10 | Unlimited | `monthlyTxPerWallet` | `AddTransactionScreen` |
| **Budget history** | Current period only | Full | `hasFullHistory` | `HomeScreen` period navigation + History ledger button |
| **Custom categories** | ✗ | ✓ | `canCustomCategories` | `CategoriesScreen` |
| **Google Drive backup** (manual + auto on pause) | ✗ | ✓ | `canBackup` | `DataSheet`, `FeloosyApp` lifecycle |
| **Local export** | ✗ | ✓ | `canExport` | `DataSheet` |
| **SMS auto-parsing / inbox scan** | ✗ *(intended)* | ✓ | `hasSms` | ⚠️ **not enforced** — see below |
| **Bank app notification capture** (Android) | ✗ *(intended)* | ✓ | `hasSms` | ⚠️ **not enforced** — same gap as SMS |
| **Recurring transactions** | ✓ | ✓ | — | ungated |
| **Carry-over budgeting** | ✓ | ✓ | — | ungated |
| **Default categories, themes, widget, tutorial** | ✓ | ✓ | — | ungated |

**Transaction limit details:** counted per *budget period* (the wallet's `month_start_day`, via `MonthCalculator`) that the new transaction's date falls in — not the calendar month of today. System carry-over rows don't count. Only manual adds are checked; recurring generation and SMS auto-creation don't hit the limit.

**⚠️ Known gap — `hasSms`:** the getter exists but no screen or SMS entry point checks it, so SMS auto-parsing and inbox scan keep working for free users after the trial. Enforcing it needs a product decision (existing free users would lose a feature) and, for the headless background path, a way to resolve the tier outside the widget tree.

---

## Gate Implementation Notes

**Paywall entry:**
- Modal contexts (e.g., bottom sheets): `Navigator.pop()` first, then `context.push('/paywall')`
- Non-modal contexts: `context.push('/paywall')`

**Safe read pattern (never crash on loading state):**
```dart
final tier = ref.watch(accessTierProvider);   // synchronous; loading → free
if (!tier.canBackup) { /* show paywall */ }
```

**Purchase flow:** `buy()` returns as soon as the store sheet opens. Pending and failed outcomes arrive later on the purchase stream and are surfaced by `PaywallScreen` via `PurchaseNotifier.events`. The silent restore on launch runs on Android only — on iOS `restorePurchases()` can show an Apple ID prompt, so it only runs from the paywall's Restore button.

---

## Updating This Doc

When a feature ships:
1. Add the row to the matrix above.
2. Update the gate in `access_tier_provider.dart`.
3. Update the feature checklist in `docs/feature-shipping-checklist.md` if a new surface was discovered.
4. Commit both files in the same commit as the feature.
