package com.feloosy.app

import android.content.Context
import io.flutter.plugin.common.EventChannel
import org.json.JSONArray
import org.json.JSONObject

object SmsSink {
    private const val PREFS_NAME = "SmsSinkPrefs"
    private const val PREFS_KEY  = "pending_sms"

    private var sink: EventChannel.EventSink? = null
    val isActive: Boolean get() = sink != null

    fun register(sink: EventChannel.EventSink?, context: Context) {
        this.sink = sink
        if (sink == null) return

        // Replay messages Dart hasn't confirmed yet. They stay queued until
        // markProcessed(); the Dart claim ledger rejects any repeat delivery.
        loadPersisted(context).forEach { sink.success(it) }
    }

    fun push(data: Map<String, String>, context: Context) {
        // Persist first, so the message survives a failed save or process death.
        appendPersisted(data, context)
        sink?.success(data)
    }

    fun markProcessed(data: Map<String, String>, context: Context) {
        // An empty map would match, and drop, every queued message.
        if (data.isNotEmpty()) removeFromPersisted(data, context)
    }

    private fun removeFromPersisted(data: Map<String, String>, context: Context) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(PREFS_KEY, null) ?: return
        val array = JSONArray(raw)
        val filtered = JSONArray()
        for (i in 0 until array.length()) {
            val obj = array.getJSONObject(i)
            // All fields, so a second SMS with the same text is kept.
            if (data.all { (k, v) -> obj.optString(k) == v }) continue
            filtered.put(obj)
        }
        if (filtered.length() == 0) {
            prefs.edit().remove(PREFS_KEY).apply()
        } else {
            prefs.edit().putString(PREFS_KEY, filtered.toString()).apply()
        }
    }

    private fun appendPersisted(data: Map<String, String>, context: Context) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = prefs.getString(PREFS_KEY, null)
        val array = if (existing != null) JSONArray(existing) else JSONArray()
        val obj = JSONObject()
        data.forEach { (k, v) -> obj.put(k, v) }
        array.put(obj)
        prefs.edit().putString(PREFS_KEY, array.toString()).apply()
    }

    private fun loadPersisted(context: Context): List<Map<String, String>> {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(PREFS_KEY, null) ?: return emptyList()
        val array = JSONArray(raw)
        val result = mutableListOf<Map<String, String>>()
        for (i in 0 until array.length()) {
            val obj = array.getJSONObject(i)
            val map = mutableMapOf<String, String>()
            obj.keys().forEach { key -> map[key] = obj.getString(key) }
            result.add(map)
        }
        return result
    }
}
