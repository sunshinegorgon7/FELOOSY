package com.feloosy.app

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import android.content.res.Configuration
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import com.feloosy.app.widget.FeloosyWidgetProvider

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.feloosy/sms")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    SmsSink.register(events, applicationContext)
                }
                override fun onCancel(arguments: Any?) {
                    SmsSink.register(null, applicationContext)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.feloosy/notifications")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isEnabled" -> result.success(
                        NotificationManagerCompat.getEnabledListenerPackages(this)
                            .contains(packageName)
                    )
                    "openSettings" -> {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(null)
                    }
                    "listApps" -> result.success(launchableApps())
                    "getSelected" -> result.success(
                        BankNotificationListener.selectedPackages(this).toList()
                    )
                    "setSelected" -> {
                        BankNotificationListener.setSelectedPackages(
                            this, call.argument<List<String>>("packages").orEmpty()
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.feloosy/sms_inbox")
            .setMethodCallHandler { call, result ->
                if (call.method == "processed") {
                    call.arguments<Map<String, String>>()
                        ?.let { SmsSink.markProcessed(it, applicationContext) }
                    result.success(null)
                    return@setMethodCallHandler
                }
                if (call.method != "scan") { result.notImplemented(); return@setMethodCallHandler }
                val from = call.argument<Long>("from") ?: 0L
                val to   = call.argument<Long>("to")   ?: System.currentTimeMillis()
                try {
                    result.success(readSmsInbox(from, to))
                } catch (e: SecurityException) {
                    result.error("PERMISSION_DENIED", "SMS permission denied", null)
                } catch (e: Exception) {
                    result.error("READ_ERROR", e.message, null)
                }
            }
    }

    // Dart never sends "cancel" when the engine dies with the activity, so
    // without this the sink keeps pointing at a dead engine and new SMS are
    // pushed into the void instead of starting the background engine.
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        SmsSink.register(null, applicationContext)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                MethodChannel(messenger, "com.feloosy/window")
                    .invokeMethod("focused", null)
            }
        }
    }

    // Apps with a launcher icon, visible through the <queries> LAUNCHER entry
    // in the manifest (no QUERY_ALL_PACKAGES needed). Bank apps always have one.
    private fun launchableApps(): List<Map<String, String>> {
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        @Suppress("DEPRECATION")
        return packageManager.queryIntentActivities(launcher, 0)
            .map { it.activityInfo.applicationInfo }
            .distinctBy { it.packageName }
            .filter { it.packageName != packageName }
            .map {
                mapOf(
                    "package" to it.packageName,
                    "label" to packageManager.getApplicationLabel(it).toString(),
                )
            }
            .sortedBy { it["label"]!!.lowercase() }
    }

    private fun readSmsInbox(from: Long, to: Long): List<Map<String, Any>> {
        val uri = Uri.parse("content://sms/inbox")
        val cursor = contentResolver.query(
            uri,
            arrayOf("body", "address", "date"),
            "date BETWEEN ? AND ?",
            arrayOf(from.toString(), to.toString()),
            "date DESC",
        ) ?: return emptyList()

        val messages = mutableListOf<Map<String, Any>>()
        cursor.use {
            val bodyIdx = it.getColumnIndex("body")
            val addrIdx = it.getColumnIndex("address")
            val dateIdx = it.getColumnIndex("date")
            while (it.moveToNext()) {
                val body = if (bodyIdx >= 0) it.getString(bodyIdx) else null
                if (body.isNullOrBlank()) continue
                messages.add(
                    mapOf(
                        "body"   to body,
                        "sender" to (if (addrIdx >= 0) it.getString(addrIdx) ?: "" else ""),
                        "date"   to (if (dateIdx >= 0) it.getLong(dateIdx) else from),
                    ),
                )
            }
        }
        return messages
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val manager = AppWidgetManager.getInstance(this)
        val ids = manager.getAppWidgetIds(
            ComponentName(this, FeloosyWidgetProvider::class.java)
        )
        if (ids.isNotEmpty()) {
            val views = FeloosyWidgetProvider.buildViews(this)
            ids.forEach { id -> manager.updateAppWidget(id, views) }
        }
    }
}
