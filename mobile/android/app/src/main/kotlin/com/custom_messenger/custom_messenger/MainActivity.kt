package com.custom_messenger.custom_messenger

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.content.pm.PackageManager

class MainActivity: FlutterActivity() {
    private var notificationChannel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null
    private val permissionRequest = 12042
    private val portSipPackage = "com.portgo"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "crm/android_notifications"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "allowed" -> result.success(AndroidNotifications.allowed(this))
                    "request" -> requestNotifications(result)
                    "registered" -> result.success(AndroidNotifications.registered(
                        this, call.argument<String>("user").orEmpty(),
                        call.argument<String>("endpoint").orEmpty()
                    ))
                    "configure" -> {
                        AndroidNotifications.configure(
                            this, call.argument<String>("user").orEmpty(),
                            call.argument<String>("endpoint").orEmpty(),
                            call.argument<String>("token").orEmpty(),
                            call.argument<Number>("cursor")?.toLong() ?: 0
                        )
                        result.success(null)
                    }
                    "refresh" -> {
                        AndroidNotifications.refresh(this)
                        result.success(null)
                    }
                    "clear" -> {
                        AndroidNotifications.clear(this)
                        result.success(null)
                    }
                    "takeRoute" -> {
                        val route = intent?.getStringExtra(AndroidNotifications.ROUTE)
                        intent?.removeExtra(AndroidNotifications.ROUTE)
                        result.success(route)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "crm/portsip")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isInstalled" -> result.success(isPortSipInstalled())
                    "dial" -> {
                        val number = call.argument<String>("phone") ?: ""
                        if (!number.matches(Regex("\\+[1-9][0-9]{6,14}"))) {
                            result.error("invalid_number", "Некорректный номер клиента", null)
                        } else if (!isPortSipInstalled()) {
                            result.error("not_installed", "Установите PortSIP Softphone", null)
                        } else {
                            // Softphone 13.2.9 routes ACTION_CALL through PortActivityLogin
                            // to the dialpad. ACTION_DIAL resolves to PortIncallActivity and
                            // opens the app without forwarding the client's number.
                            val candidates = listOf(
                                Intent(Intent.ACTION_CALL, Uri.fromParts("tel", number, null)),
                                Intent(Intent.ACTION_CALL, Uri.fromParts("sip", number, null))
                            ).map {
                                it.setPackage(portSipPackage)
                                  .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                            }
                            val intent = candidates.firstOrNull {
                                it.resolveActivity(packageManager) != null
                            }
                            if (intent == null) {
                                result.error("unsupported_dial", "Эта версия PortSIP не принимает номер из других приложений", null)
                            } else {
                                try {
                                    startActivity(intent)
                                    result.success(null)
                                } catch (_: Exception) {
                                    result.error("launch_failed", "Не удалось открыть PortSIP для звонка", null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.hasExtra(AndroidNotifications.ROUTE)) {
            notificationChannel?.invokeMethod("routeAvailable", null)
        }
    }

    private fun requestNotifications(result: MethodChannel.Result) {
        if (AndroidNotifications.allowed(this)) {
            result.success(true)
            return
        }
        val state = getPreferences(MODE_PRIVATE)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(AndroidNotifications.PERMISSION) != PackageManager.PERMISSION_GRANTED &&
            (!state.getBoolean("notification_prompted", false) ||
                shouldShowRequestPermissionRationale(AndroidNotifications.PERMISSION))
        ) {
            if (permissionResult != null) {
                result.success(false)
                return
            }
            state.edit().putBoolean("notification_prompted", true).apply()
            permissionResult = result
            requestPermissions(arrayOf(AndroidNotifications.PERMISSION), permissionRequest)
            return
        }

        val settings = if (Build.VERSION.SDK_INT >= 26) {
            val channelId = getSystemService(android.app.NotificationManager::class.java)
                ?.getNotificationChannel(AndroidNotifications.CHANNEL)
            if (channelId?.importance == android.app.NotificationManager.IMPORTANCE_NONE) {
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, channelId.id)
            } else {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            }
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
        }
        startActivity(settings)
        result.success(false)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequest) {
            permissionResult?.success(AndroidNotifications.allowed(this))
            permissionResult = null
        }
    }

    @Suppress("DEPRECATION")
    private fun isPortSipInstalled(): Boolean = try {
        packageManager.getPackageInfo(portSipPackage, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) { false }
}
