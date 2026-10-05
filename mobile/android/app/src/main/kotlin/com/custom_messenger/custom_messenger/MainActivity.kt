package com.custom_messenger.custom_messenger

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import android.content.pm.PackageManager

class MainActivity: FlutterActivity() {
    private val portSipPackage = "com.portgo"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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

    @Suppress("DEPRECATION")
    private fun isPortSipInstalled(): Boolean = try {
        packageManager.getPackageInfo(portSipPackage, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) { false }
}
