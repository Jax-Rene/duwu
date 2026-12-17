package com.guiwu.guiwu_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingApkPath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.guiwu.app/installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppMeta" -> {
                        val updatesDir = File(cacheDir, "updates").apply { mkdirs() }
                        val pkgInfo = packageManager.getPackageInfo(packageName, 0)
                        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: ""
                        result.success(
                            mapOf(
                                "version" to (pkgInfo.versionName ?: "0.2.0"),
                                "abi" to abi,
                                "updatesDir" to updatesDir.absolutePath
                            )
                        )
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is empty", null)
                            return@setMethodCallHandler
                        }
                        val status = triggerInstall(path)
                        result.success(status)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onResume() {
        super.onResume()
        val pending = pendingApkPath
        if (pending != null &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.canRequestPackageInstalls()
        ) {
            pendingApkPath = null
            launchPackageInstaller(pending)
        }
    }

    private fun triggerInstall(path: String): String {
        val file = File(path)
        if (!file.exists()) return "FILE_NOT_FOUND"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            pendingApkPath = path
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            return "NEED_PERMISSION"
        }
        pendingApkPath = null
        launchPackageInstaller(path)
        return "LAUNCHED"
    }

    private fun launchPackageInstaller(path: String) {
        val file = File(path)
        val uri = Uri.parse("content://$packageName.apkprovider/${file.name}")
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
