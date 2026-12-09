package com.custom_messenger.custom_messenger

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.Future

internal object AndroidNotifications {
    const val PERMISSION = "android.permission.POST_NOTIFICATIONS"
    const val ROUTE = "crm_notification_route"
    const val CHANNEL = "crm_activity"
    private const val JOB_ID = 12041
    private const val DAY = 24L * 60 * 60 * 1000
    private val executor = Executors.newSingleThreadExecutor()
    private val handler = Handler(Looper.getMainLooper())
    private var foregroundRefresh: Runnable? = null

    private fun prefs(context: Context) =
        context.getSharedPreferences("crm_notification_device", Context.MODE_PRIVATE)

    private fun manager(context: Context) =
        requireNotNull(context.getSystemService(NotificationManager::class.java))

    fun allowed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(PERMISSION) != PackageManager.PERMISSION_GRANTED
        ) return false
        val manager = manager(context)
        if (!manager.areNotificationsEnabled()) return false
        return Build.VERSION.SDK_INT < 26 ||
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun registered(context: Context, user: String, endpoint: String): Boolean {
        val prefs = prefs(context)
        return prefs.getString("user", null) == user &&
            prefs.getString("endpoint", null) == endpoint &&
            prefs.getString("token", null) != null &&
            System.currentTimeMillis() - prefs.getLong("registered", 0) < 60 * DAY
    }

    fun configure(context: Context, user: String, endpoint: String, token: String, cursor: Long) {
        require(URL(endpoint).protocol == "https")
        val prefs = prefs(context)
        val sameAccount = prefs.getString("user", null) == user &&
            prefs.getString("endpoint", null) == endpoint
        prefs.edit()
            .putString("user", user)
            .putString("endpoint", endpoint)
            .putString("token", token)
            .putLong("registered", System.currentTimeMillis())
            .putLong("cursor", if (sameAccount) prefs.getLong("cursor", cursor) else cursor)
            .apply()
        if (!sameAccount) manager(context).cancelAll()

        val scheduler = requireNotNull(context.getSystemService(JobScheduler::class.java))
        scheduler.schedule(
            JobInfo.Builder(JOB_ID, ComponentName(context, NotificationFeedJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(15 * 60 * 1000L)
                .setPersisted(true)
                .build()
        )
        refresh(context)
    }

    fun clear(context: Context) {
        prefs(context).edit().clear().apply()
        context.getSystemService(JobScheduler::class.java)?.cancel(JOB_ID)
        manager(context).cancelAll()
    }

    fun refresh(context: Context) {
        val app = context.applicationContext
        if (foregroundRefresh != null) return
        val work = Runnable {
            foregroundRefresh = null
            submit(app) {}
        }
        foregroundRefresh = work
        handler.postDelayed(work, 450)
    }

    fun submit(context: Context, complete: (Boolean) -> Unit): Future<*> =
        executor.submit {
            val retry = runCatching { poll(context) }.getOrDefault(true)
            handler.post { complete(retry) }
        }

    private fun poll(context: Context): Boolean {
        if (!allowed(context)) return false
        val prefs = prefs(context)
        val token = prefs.getString("token", null) ?: return false
        val endpoint = prefs.getString("endpoint", null) ?: return false
        var cursor = prefs.getLong("cursor", 0)
        repeat(4) {
            val connection = URL("$endpoint?after=$cursor").openConnection() as HttpURLConnection
            try {
                connection.connectTimeout = 8_000
                connection.readTimeout = 8_000
                connection.instanceFollowRedirects = false
                connection.setRequestProperty("Authorization", "Bearer $token")
                when (connection.responseCode) {
                    401, 403 -> {
                        if (prefs.getString("token", null) == token) clear(context)
                        return false
                    }
                    200 -> Unit
                    else -> return true
                }
                val response = connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
                if (prefs.getString("token", null) != token || !allowed(context)) return false
                val rows = response.getJSONArray("results")
                for (i in 0 until rows.length()) {
                    val row = rows.getJSONObject(i)
                    if (prefs.getString("token", null) != token) return false
                    show(context, row.getLong("id"), row.getString("title"), row.getString("route"))
                }
                cursor = response.getLong("cursor")
                if (prefs.getString("token", null) != token) return false
                prefs.edit().putLong("cursor", cursor).apply()
                if (!response.getBoolean("has_more")) return false
            } finally {
                connection.disconnect()
            }
        }
        return true
    }

    private fun show(context: Context, id: Long, title: String, route: String) {
        val manager = manager(context)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "События Titan Metal", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        val intent = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(ROUTE, route)
        val tap = PendingIntent.getActivity(
            context, id.toInt(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
            else @Suppress("DEPRECATION") Notification.Builder(context)
        notification
            .setSmallIcon(R.drawable.ic_crm_notification)
            .setContentTitle(title)
            .setContentText("Titan Metal")
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setContentIntent(tap)
        manager.notify(id.toInt(), notification.build())
    }
}

class NotificationFeedJob : JobService() {
    private var work: Future<*>? = null
    private var current: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        current = params
        work = AndroidNotifications.submit(applicationContext) { retry ->
            if (current === params) {
                current = null
                work = null
                jobFinished(params, retry)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        current = null
        work?.cancel(true)
        work = null
        return true
    }
}
