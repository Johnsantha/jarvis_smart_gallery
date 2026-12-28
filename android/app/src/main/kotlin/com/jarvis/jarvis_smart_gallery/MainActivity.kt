package com.jarvis.jarvis_smart_gallery

import android.app.usage.StorageStatsManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import android.os.storage.StorageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jarvis/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "hasFileAccess") {
                    result.success(
                        Build.VERSION.SDK_INT < 30 || Environment.isExternalStorageManager()
                    )
                    return@setMethodCallHandler
                }
                if (call.method == "requestFileAccess") {
                    if (Build.VERSION.SDK_INT >= 30) {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                Uri.parse("package:$packageName")
                            )
                        )
                    }
                    result.success(null)
                    return@setMethodCallHandler
                }
                if (call.method != "getStorage") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val stats = getSystemService(StorageStatsManager::class.java)
                    result.success(
                        mapOf(
                            "total" to stats.getTotalBytes(StorageManager.UUID_DEFAULT),
                            "free" to stats.getFreeBytes(StorageManager.UUID_DEFAULT)
                        )
                    )
                } catch (e: Exception) {
                    result.error("STORAGE", e.message, null)
                }
            }
    }
}