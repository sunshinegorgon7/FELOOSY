package com.feloosy.app

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Turns bank-app notifications into the same payload SmsReceiver produces, so
 * they flow through the existing SMS pipeline (SmsSink queue → Dart
 * processIncomingSms → rules, parser, claim ledger).
 *
 * Active only while the user has granted FELOOSY "Notification access" in
 * system settings; that grant is the opt-in.
 */
class BankNotificationListener : NotificationListenerService() {
    companion object {
        private const val PREFS = "BankNotificationPrefs"
        private const val KEY_PACKAGES = "packages"

        // Bank apps the user picked in Settings. Kept natively (not SQLite) so
        // the check runs before any Flutter engine starts. Device-specific,
        // like the installed apps it names, so not part of backups.
        fun selectedPackages(context: Context): Set<String> =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getStringSet(KEY_PACKAGES, null) ?: emptySet()

        fun setSelectedPackages(context: Context, packages: Collection<String>) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putStringSet(KEY_PACKAGES, packages.toSet()).apply()
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        // Only the picked apps are read. Every other notification is dropped
        // here, before any text is touched or a Flutter engine is started.
        if (sbn.packageName !in selectedPackages(this)) return
        val n = sbn.notification
        // A group summary repeats its children; the children carry the data.
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return

        val extras = n.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        // Many banks put the full text only in the expanded (big text) style.
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        val body = listOf(title, text).filter { it.isNotBlank() }.joinToString("\n")
        if (body.isBlank()) return

        val data = mapOf(
            "body" to body,
            "sender" to sbn.packageName,
            // Event time set by the bank app; post time when it didn't set one.
            "timestamp" to (if (n.`when` > 0) n.`when` else sbn.postTime).toString(),
            // Apps re-post (update) the same notification, often with a fresh
            // time, so dedup on the notification slot + text, not the time.
            "dedup_key" to sbn.key,
            "source" to "notification",
        )

        val active = SmsSink.isActive
        DevLog.log(this, "NOTIF", "posted, sink active=$active, from=\"${sbn.packageName}\"")
        SmsSink.push(data, this)
        if (!active) startBackgroundEngine(applicationContext, data) {}
    }
}
