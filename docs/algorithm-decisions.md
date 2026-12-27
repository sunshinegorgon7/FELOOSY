# Algorithm Decisions

Why prediction/destructive logic works the way it does. Not a changelog — this records decisions that were non-obvious, have plausible-but-wrong alternatives, or would be easy to "fix" back into a bug.

---

## Budget Period Boundaries (custom month-start day)

**Decision:** Period start/end are computed from the account's `month_start_day` field (1–28), not the calendar month boundary.

**Why:** Users in some markets get paid mid-month (e.g., the 15th). Tracking against a calendar month makes their budget straddle two pay periods, which is useless. Allowing per-account override means each wallet tracks against the user's actual financial cycle.

**How it works (`MonthCalculator`):**
- If today ≥ month_start_day: period starts this month on start_day, ends day before next occurrence.
- If today < month_start_day: period started last month on start_day.
- Year-boundary wraps (e.g., start_day=25, current date=Jan 5) are handled by decrementing the month and adjusting year.

**Don't break this if you…**
- Add any "current period" query — always pass `monthStartDay` from the account, never hardcode 1.
- Add period navigation (offset ±N) — use `MonthCalculator.offsetPeriod(base, offset, monthStartDay)`, not `DateTime(y, m+offset, d)` which breaks on 28/29/30/31 boundaries.

**Rejected alternative:** Use the app-level `month_start_day` from `app_settings` as a global override. Rejected because per-account override is already in the schema and some users have wallets on different cycles.

---

## Carry-Over Logic

**Decision:** Carry-over is per-account, opt-in (`carry_over_enabled` on the `accounts` table). When enabled, both surplus and deficit from the prior period carry into the current period as a **persistent transaction** — income if surplus, expense if deficit.

**Why persistent transaction (not a display-only number):**
- Transparent: the user sees exactly where the adjustment came from in the transaction list
- Filterable: `source = 'carryover'` lets analysis exclude it cleanly
- Recalculated every load but self-correcting in place (see Self-healing below) rather than being purely ephemeral — still gives a stable row to point at (same `uuid` persists across corrections) while never going stale

**Running balance, not a per-period delta:** `net = prevCarryOverNet + prevBudget - prevExpenses + prevIncome`, where `prevCarryOverNet` is the signed amount of the *previous period's own* carry-over transaction — excluded from `prevExpenses`/`prevIncome` so it isn't double-counted as a regular transaction, but re-added as a level so a deficit or surplus persists across periods until it's actually paid off, instead of resetting to just that period's own delta. This matches standard rollover-budget behavior (e.g. YNAB-style rollover): an outstanding deficit should stay outstanding until spending genuinely catches up.

- `net > 0` → income transaction (net surplus rolled forward, increases available budget)
- `net < 0` → expense transaction (net deficit rolled forward, reduces available budget)
- `net == 0` → no transaction created

**Zero-activity guard:** A nonzero inherited balance must persist even through a period with no new transactions, so the early-exit only fires when *both* the previous period had no new transactions *and* its carried-in balance was zero — not on empty transactions alone.

**Bug history:** An earlier version of this formula excluded the previous period's carry-over from the sum (to avoid double-counting it as a regular transaction) but never added it back in — i.e. `net = prevBudget - prevExpenses + prevIncome` with no `prevCarryOverNet` term. This silently erased most of an outstanding deficit the moment a later period performed only slightly better than budget. Example that surfaced it: May ended at -1739.11, June ended at -1644.15 (June's own spending was actually +94.96 better than budget). The old formula carried forward only that +94.96 as an *income* transaction into July, instead of the correct -1644.15 expense — the -1739.11 debt from May just vanished. Fixed by re-adding `prevCarryOverNet` as a persistent level rather than treating it as something to prevent from "compounding." What was documented here as intentional "cascade prevention" was actually the bug.

**Self-healing:** Every call to `CarryOverService.generateIfNeeded()` recomputes `net` from scratch and calls `TransactionRepository.syncCarryOver()`, which atomically inserts the row if absent, corrects it in place if the stored amount/type has drifted from the fresh calculation, or deletes it if `net` is now zero — all in one DB transaction, so concurrent builds can't race each other. This means a stale carry-over (from a formula fix, or from editing a transaction in an already-completed period) self-corrects the next time that period's summary loads, with no manual intervention needed. The prior design only inserted once and then skipped forever if a row already existed — that's what let a formula bug's bad output persist indefinitely; it's why this was changed to always-recompute-and-sync.

**Budget math:** `budgetSummaryProvider` passes carry-over transactions as `carryOverAmount` (signed) and excludes them from `regularTxs` sent to `BudgetService.computeSummary`. This avoids double-counting: the transaction is in the DB (visible in the list) but the budget formula uses the dedicated field.

**Excluded from analysis:** `LocalAnalysisService` filters `isCarryOver` before aggregating category totals or building AI insights. Carry-over is a system adjustment, not real spending.

**Anchored chain (v33):** Each account stores `carry_over_start` — a date inside the first period that receives a carry-over. Every call to `generateIfNeeded()` walks the whole chain from that anchor period up to the period containing today, recomputing each period's carry-over from the one before it (`CarryOverService.computeChain`, a pure function), and syncs all rows in one DB transaction (`TransactionRepository.syncCarryOverChain`).
- The anchor is set lazily to the current period's start the first time carry-over runs after being enabled; the v33 migration backfilled it from each account's earliest existing carry-over row. Disabling carry-over deletes the rows and clears the anchor, so re-enabling starts a fresh chain.
- `AccountRepository.save()` never writes `carry_over_start`, so an edit screen holding a stale `Account` can't wipe it. The service reads the anchor from the DB, not from the in-memory `Account`.
- Restore runs the same backfill as the v33 migration, because older backups have no anchor. Without it the chain restarted at the current period and older carry-over rows were deleted.
- No rows are created before the anchor. Browsing history no longer extends the chain backwards (the previous one-level design created a carry-over for whatever old period the user opened, changing that period's totals).
- Per period, extra rows are deleted and the kept row is re-dated to the period start — this cleans up duplicates left when `month_start_day` changes.

**Rounding:** each chain value is rounded to 3 decimals (the finest ISO 4217 minor unit) before syncing. Without it, residue like `1e-13` (e.g. 333.33 + 333.33 + 333.34 vs 1000) produced a phantom "0.00" carry-over row. Rounding to 2 was rejected because it would corrupt 3-decimal currencies (KWD, BHD, JOD, OMR…).

**Triggered in:** `budget_summary_provider.dart` — calls `CarryOverService.generateIfNeeded()` on every build. Because the whole anchor→today chain is recomputed, an edit to any past period propagates forward on the next load, with no need to visit the periods in between.

**Rejected alternative (v33):** keep the one-level lookback (each period reads only the previous period's *stored* row). Rejected because an edit two or more periods back left every later period stale until the user visited each one in order, and because the chain's start moved whenever the user browsed history.

**Implemented in:** `lib/services/carry_over_service.dart`, `lib/providers/budget_summary_provider.dart`.

**Don't break this if you…**
- Change how budget amounts are fetched — the carry-over net uses the previous period's budget, not the current one.
- Add multi-currency support — carry-over comparison only makes sense within a single currency account.
- Touch `resetAll()` in `database_helper.dart` — must also re-insert the `kCarryOverCategoryUuid` system category.

**Rejected alternative:** Global carry-over toggle in `app_settings`. Rejected because different wallets may have different preferences.

**Rejected alternative:** Display-only `carryOverAmount` field with no DB transaction. Rejected because it couldn't be excluded from analysis cleanly and gave the user no transaction-level transparency — even though both approaches now recalculate on every load, only the persistent-transaction approach is filterable and visible in the ledger.

---

## Recurring Rule Monthly Anchoring

**Decision:** Monthly and annual rules anchor to the day-of-month from `start_date`, not "30 days from last generated date."

**Example:** Rule starts 2025-01-31. Next occurrence: 2025-02-28 (clamped to month end), then 2025-03-31, not 2025-03-02 (which would drift).

**Why:** "Every month on the 31st" is a meaningful user intent. Rolling 30-day intervals would cause the occurrence to drift through the month over time, breaking the user's mental model.

**Implemented in:** `RecurringTransactionService.generatePending()`.

**Day arithmetic is calendar-based, never `Duration`-based.** Daily/weekly steps use `DateTime(y, m, d + 1)` / `d + 7`. `add(Duration(days: 1))` adds exactly 24h: on a DST fall-back day (25h) midnight + 24h is 23:00 the *same* day, so `dateOnly` returned the cursor unchanged and the loop inserted the same occurrence forever; weekly rules drifted a day earlier every autumn. The same rule applies to `currentDateProvider` (its midnight timer spun with zero delays for the extra hour) and to "Yesterday" labels.

**Idempotent generation:** each occurrence's UUID is `uuid.v5(rule uuid + date)` and inserted with `INSERT OR IGNORE`, so re-running generation for the same (rule, date) — app killed before `last_generated_date` was saved, or two overlapping runs — can't duplicate it. `generatePending()` also coalesces concurrent calls (app start + resume) into one in-flight run.

**Don't break this if you…**
- Change how `last_generated_date` is updated — it records the *logical* occurrence date (even if clamped), not the generation timestamp.
- Add weekly rules — weekly does NOT anchor; it rolls 7 days from last_generated_date. Only monthly/annual anchor.

**Rejected alternative:** Always add 30/365 days. Rejected because it causes visible drift (e.g., "monthly rent" appearing on the 3rd instead of the 1st after a few months).

---

## AI Analysis Cache Hashing

**Decision:** Cache key is SHA-256 of sorted transaction UUIDs concatenated with their amounts and the period budget amount.

**Why sorted:** Transaction insertion order into SQLite is not guaranteed to match display order. If we hash in insertion order, the same logical dataset can produce different hashes, causing unnecessary re-analysis and API quota waste.

**Why include budget amount:** The same transactions with a different budget produce a meaningfully different analysis (the AI commentary on "you're over budget" changes). The budget is a legitimate cache dimension.

**Status:** the cache code (`AiCacheRepository`, `LocalAnalysisService`) was removed as unused; the `ai_analysis_cache` table remains in the schema, empty. Keep this decision if the cache comes back.

**Don't break this if you…**
- Add new transaction fields — only UUID + amount are hashed. Adding more fields to the hash without migrating existing cache entries will invalidate all cached results. If you must extend the hash, increment a cache version prefix.
- Change budget currency — the hash uses the raw budget amount. If currency changes, the hash should change too (currency is implicitly tied to the account, so account-scoped caching handles this correctly).

---

## SMS Promotional Sender Filtering (`AD-` prefix)

**Decision:** Any SMS whose sender ID begins with `AD-` (case-insensitive, after trimming) is discarded before rule matching, at **every** SMS entry point: the live foreground stream, the headless background handler, and the inbox scan. `SmsParserService.isIgnoredSender()` is the single source of truth.

**Why:** Carriers across MENA and South Asia prefix marketing sender IDs with `AD-`, so the sender — not the body — is the reliable ad signal. Banks send promotional SMS from these IDs using the same vocabulary as real alerts ("Spend 500 EGP at …", "Get 10% off your next purchase"), which means keyword rules match them and `looksLikeTransaction()` cannot filter them out. The check is anchored at the start of the string so legitimate senders that merely begin with the letters `AD` — notably **ADCB** and **ADIB** — are never dropped. The hyphen class also accepts the non-ASCII dash variants (`‐ ‑ ‒ – —`) some aggregators emit.

**Filtering happens before the dedup ledger claim** so an ad never occupies a hash slot in `processed_sms`.

**Implemented in two layers:**

1. **Enforcement (Dart)** — `SmsParserService.isIgnoredSender()`, called from `processIncomingSms()` in `sms_auto_processor.dart` (shared by the live foreground stream and the headless background handler), and `sms_scan_sheet` (which filters the inbox list once, up front, so both the matched-rule pass and the suggestion pass inherit it). This layer is what actually keeps ads out of the ledger.
2. **Pre-filter (Kotlin)** — `SmsReceiver.IGNORED_SENDER` drops the broadcast before `SmsSink.push()` and before `processInBackground()`. Purely a battery optimisation: without it, every promotional SMS arriving while the app is closed spins up a full headless `FlutterEngine` just to be discarded in Dart a moment later.

The duplication is deliberate and asymmetric. Because layer 1 runs on every path regardless, drift in layer 2 can only ever cost battery — it can never let an ad through. Do not invert this by removing a Dart check on the grounds that Kotlin already filters.

**Don't break this if you…**
- Add a fourth SMS entry point — it must call `isIgnoredSender()` before `matchRule()`, or ads land in the ledger. This was the original bug: the check existed only in the scan sheet's suggestion branch, so live SMS and matched-rule scans still created transactions from ads.
- Broaden the prefix list — verify against `ADCB`/`ADIB` first; a bare `AD` prefix without the dash would silently drop two major UAE banks. Update both layers.
- Port to iOS — there is no `SmsReceiver` there, and no SMS ingestion at all; layer 1 is the only one that exists.

---

## SMS Amount Extraction

**Decision:** Amounts are extracted by trying, in order: the rule's custom `amount_regex`; `CURRENCY AMOUNT`; `AMOUNT CURRENCY`; then (unless `requireCurrencyCode`) a bare 2-decimal number. The currency list covers ISO codes, regional shorthands (LE, SR, KD, Dhs, Rs…) and Arabic names/abbreviations (ج.م, جنيه, د.إ, درهم, ر.س, ريال, د.ك, دينار).

**Amount before currency vs. after (2026-12):** both forms are searched and the match that starts first wins, because the transaction amount comes before the balance ("Purchase of 150.00 EGP … balance EGP 3,000" is 150). If both matches share one currency word ("Card 1234 AED 50"), the number after the currency wins. Known limit: "150.00 EGP 12/05" reads as 12.

**Foreign currency (product owner, 2026-12):** when the amount's currency can't be the wallet's, that wallet is skipped, both live and in the inbox scan, with no notice. Rejected: saving the raw number (50 USD became 50 AED) and listing it unticked in the scan. Shared names (ريال, Rs, درهم) match any currency they can stand for. Amounts from a custom regex or without a currency are never treated as foreign.

**Normalisation first:** Arabic-Indic (٠-٩) and Extended Arabic-Indic (۰-۹) digits map to ASCII, and the Arabic separators ٫ / ٬ map to `.` / `,`, before any pattern runs (including custom regexes).

**Word boundary before a currency:** a code may not be the tail of a longer Latin word (negative lookbehind for a letter), otherwise "SALE 50" read as `LE 50`. Amounts must start with a digit, so a stray comma after a code ("Dhs, …") falls through to the next pattern instead of returning null.

**Implemented in:** `SmsParserService.extractAmount()` / `normalizeDigits()`.

**Don't break this if you…**
- Add a new locale — comma-as-decimal formats (German "1.234,56") are **not** supported; the comma is always treated as a thousands separator.
- Change the custom regex field — it is per-rule and nullable. Null means use the default extractor.

---

## SMS Rule Matching

**Decision:** When several active rules' keywords appear in an SMS, the **longest keyword wins** (ties keep creation order). A specific rule ("Uber Eats") must beat a general one ("Uber") regardless of which was created first — creation order was the previous tie-breaker and silently misfiled the specific case.

**Ignore rules (2026-12):** a rule with `transaction_type = 'ignore'` blocks every message containing its keyword (e.g. a family member's card, "Wio Personal card 1234"). It beats all other rules regardless of keyword length and applies to all wallets. It reuses `sms_rules` with an empty `category_uuid`, so every `matchRule()` caller must check `isIgnore` before creating anything.

---

## Bank Notification Dedup

**Decision (2026-10):** a notification's claim hash is `sender (package) + StatusBarNotification.key + text`, with no timestamp. SMS hashes on sender + body + PDU timestamp instead.

**Why:** apps re-post the same notification on every update, often with a new `when`/post time. Hashing on time would turn each re-post into a new transaction. The notification key stays the same for one notification slot.

**Accepted trade-off:** suppose a bank reuses one notification id for every alert, and two separate purchases produce identical text (same amount, same merchant, no balance or time in the text). Then the second purchase is treated as a duplicate. Double-counting was judged worse than this rare miss. The ledger is pruned after 30 days, so the same text can count again after that.

**Rejected:** hashing on post time (re-posts become duplicates); key only (a slot reused for a different purchase would be dropped).

**Implemented in:** `processIncomingSms(dedupKey:)` in `lib/services/sms_auto_processor.dart`; the key comes from `BankNotificationListener.kt`.

## SMS Auto-Transaction Dedup

**Decision (product owner, 2026-09):** two layers, applied in `processIncomingSms()`:

1. **Redelivery ledger** — `processed_sms` holds SHA-256 of `sender + body + SMS receive timestamp` (PDU time, passed from `SmsReceiver.kt`), claimed atomically with `INSERT OR IGNORE`. It stops the foreground replay and the headless engine from both handling one message. Including the timestamp means two separate bank messages with identical text (same amount, same merchant, no balance) both count; a genuine redelivery carries the same PDU time and still collapses. Messages queued by older builds have no timestamp and hash on sender + body as before.
2. **Manual-entry match** — the SMS is skipped only if a **manually entered** (`source = 'manual'`) transaction with the same account, amount and category exists within **±1 day** of the SMS time (`kSmsManualDuplicateWindow`).

**Rejected alternative:** the previous rule — skip if *any* transaction (including earlier SMS-created ones) matched amount + category within ±3 days. It silently dropped real repeat purchases (two same-fare rides in a week). A ±3-day manual-only window was also considered and rejected as still too wide. "Never skip" was rejected because it double-counts purchases the user also typed in.

**Native queue:** `SmsSink` stores every message and removes it only after Dart reports `processed`. A failed save is sent again on the next resume; the ledger rejects repeats.

**Transaction date** is the SMS receive time, not processing time — a queued message replayed on the next app open previously landed on the replay day, sometimes in the next budget period.

**Scope:** the bulk inbox scan (`sms_scan_sheet`) keeps its own ±3-day review heuristic; it's a suggestion the user confirms, not an automatic insert.

---

## Zero Budget Rows

**Decision (2026-12):** the first transaction in a period writes a budget row, with amount 0 when the wallet has no default. When a default is saved later, only the **current** period's 0 row is replaced (`BudgetRepository.fillZero`). Past 0 rows stay, so setting a default never rewrites old balances or carry-over.

**Every path that adds a transaction locks the budget** (`BudgetRepository.ensureForDate`): manual, live and background SMS, inbox scan, recurring. Periods without a row follow the wallet's default, so one missed path lets a new default rewrite that month and all carry-over after it. The budget is written *before* the transaction, because a failure after the insert would make an SMS retry add it twice.

---

## Auto-Backup on a Fresh Install

**Decision (2026-12):** a silent backup is skipped when the local database is newer than the last Drive backup (oldest category `created_at` vs. the manifest's `backed_up_at`). Otherwise a new phone that hasn't restored yet uploads near-empty backups until the real ones are pruned. A restore brings back the old dates and a manual backup updates the manifest; either one turns auto-backup on again.

**Rejected:** checking `last_backup_at` — a settings save from stale state can reset it to null, which would stop backups for existing users.

---

## Period Offset Caching (`_cachedPeriodOffsets`)

**Decision:** The set of navigable period offsets (past periods with transactions) is cached in a `Set<int>` when home screen data loads, and is NOT re-queried mid-gesture.

**Why:** Without caching, switching accounts mid-swipe could cause the available offsets to change while the user is swiping, enabling/disabling the swipe button during the gesture. This caused a visible flicker and could strand the user on an offset with no data. The cache is intentionally stale until the next full reload.

**Implemented in:** `home_screen.dart` → `_cachedPeriodOffsets`.

**Don't break this if you…**
- Add a "new transaction" shortcut from the home screen — after adding, `invalidateSelf()` on the transactions provider will trigger a rebuild that refreshes the cache.
- Add pagination or infinite scroll — the cached offsets are a bounded set of months with data; any pagination scheme must still validate offset availability from this cache.
