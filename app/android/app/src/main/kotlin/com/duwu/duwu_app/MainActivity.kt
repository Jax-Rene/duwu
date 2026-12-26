package com.duwu.duwu_app

import android.Manifest
import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private var pendingApkPath: String? = null
    private var initialSharePayload: Map<String, String>? = null
    private var nativeChannel: MethodChannel? = null
    private var pendingNotificationResult: MethodChannel.Result? = null

    companion object {
        private const val REQ_POST_NOTIFICATIONS = 2001
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent, deliverImmediately = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, deliverImmediately = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duwu.app/installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppMeta" -> {
                        val updatesDir = File(cacheDir, "updates").apply { mkdirs() }
                        val pkgInfo = packageManager.getPackageInfo(packageName, 0)
                        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: ""
                        result.success(
                            mapOf(
                                "version" to (pkgInfo.versionName ?: "0.7.0"),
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duwu.app/share")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImageToGallery" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName")
                            ?: "duwu_share_${System.currentTimeMillis()}.png"
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("EMPTY_BYTES", "Image bytes are empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val savedLocation = savePngToGallery(bytes, fileName)
                            result.success(savedLocation)
                        } catch (e: Exception) {
                            result.error("SAVE_FAILED", e.message ?: "Save failed", null)
                        }
                    }
                    "shareImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName")
                            ?: "duwu_share_${System.currentTimeMillis()}.png"
                        val title = call.argument<String>("title") ?: "分享渡物长图"
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("EMPTY_BYTES", "Image bytes are empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            sharePng(bytes, fileName, title)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message ?: "Share failed", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        nativeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duwu.app/native").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialShare" -> {
                        val payload = initialSharePayload
                        initialSharePayload = null
                        result.success(payload)
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else {
                                pendingNotificationResult = result
                                requestPermissions(
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    REQ_POST_NOTIFICATIONS
                                )
                            }
                        } else {
                            result.success(true)
                        }
                    }
                    "syncReminders" -> {
                        val reminders = call.argument<List<Map<*, *>>>("reminders") ?: emptyList()
                        ReminderReceiver.syncReminders(this, reminders)
                        result.success(true)
                    }
                    "showNotificationNow" -> {
                        val id = call.argument<Int>("id") ?: 900001
                        val title = call.argument<String>("title") ?: "渡物提醒"
                        val body = call.argument<String>("body") ?: ""
                        ReminderReceiver.showNotificationNow(this, id, title, body)
                        result.success(true)
                    }
                    "syncHomeWidgets" -> {
                        val payloadJson = call.argument<String>("payloadJson") ?: "{}"
                        val theme = call.argument<String>("theme")
                        val privacy = call.argument<Boolean>("privacy")
                        val syncPrivacy = call.argument<Boolean>("syncPrivacy") ?: false
                        DuwuWidgetStore.saveSyncPayload(
                            this,
                            payloadJson,
                            theme,
                            privacy,
                            syncPrivacy,
                        )
                        DuwuWidgetStore.refreshAllWidgets(this)
                        result.success(true)
                    }
                    "getWidgetState" -> {
                        result.success(
                            mapOf(
                                "thumbsDir" to DuwuWidgetStore.thumbsDir(this).absolutePath,
                                "theme" to DuwuWidgetStore.getTheme(this),
                                "privacy" to DuwuWidgetStore.isPrivacyMasked(this),
                                "canPin" to DuwuWidgetStore.canPinWidgets(this),
                            )
                        )
                    }
                    "requestPinWidget" -> {
                        val kind = call.argument<String>("kind") ?: "daily"
                        result.success(DuwuWidgetStore.requestPinWidget(this, kind))
                    }
                    "updateHomeWidget" -> {
                        DuwuWidgetStore.refreshAllWidgets(this)
                        result.success(true)
                    }
                    "fetchWebPageSnapshot" -> {
                        val url = call.argument<String>("url")?.trim() ?: ""
                        val timeoutMs = call.argument<Number>("timeoutMs")?.toLong() ?: 8500L
                        if (!url.startsWith("http://") && !url.startsWith("https://")) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        WebPageSnapshotFetcher.fetch(this, url, timeoutMs) { snapshot ->
                            result.success(snapshot)
                        }
                    }
                    "saveFileToDownloads" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName")
                            ?: "duwu_backup_${System.currentTimeMillis()}"
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("EMPTY_BYTES", "File bytes are empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val loc = saveBytesToDownloads(bytes, fileName, mimeType)
                            result.success(loc)
                        } catch (e: Exception) {
                            result.error("SAVE_FAILED", e.message ?: "Save failed", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotificationResult?.success(granted)
            pendingNotificationResult = null
        }
    }

    private fun handleIncomingIntent(intent: Intent?, deliverImmediately: Boolean) {
        if (intent == null) return
        val payload = extractSharePayload(intent) ?: return
        if (deliverImmediately && nativeChannel != null) {
            nativeChannel?.invokeMethod("onShareReceived", payload)
        } else {
            initialSharePayload = payload
        }
    }

    private fun extractSharePayload(intent: Intent): Map<String, String>? {
        val action = intent.action ?: return null
        if (action == Intent.ACTION_VIEW && intent.data?.scheme == "duwu") {
            val host = intent.data?.host ?: ""
            return when (host) {
                "quick-add" -> mapOf("type" to "quick_add")
                "search" -> mapOf("type" to "search")
                "wish" -> mapOf("type" to "wish")
                "home" -> mapOf("type" to "home")
                "item" -> {
                    val itemId = intent.data?.pathSegments?.firstOrNull()?.trim() ?: ""
                    if (itemId.isNotEmpty()) mapOf("type" to "item", "text" to itemId) else null
                }
                else -> null
            }
        }
        if (action == Intent.ACTION_SEND) {
            val mime = intent.type ?: ""
            if (mime.startsWith("text/")) {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: ""
                if (text.isNotEmpty()) {
                    return mapOf("type" to "text", "text" to text)
                }
            } else if (mime.startsWith("image/")) {
                val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (uri != null) {
                    val path = copyUriToShareCache(uri)
                    if (path != null) {
                        return mapOf("type" to "image", "path" to path)
                    }
                }
            }
        }
        return null
    }

    private fun copyUriToShareCache(uri: Uri): String? {
        return try {
            val dir = File(cacheDir, "incoming_shares").apply { mkdirs() }
            dir.listFiles()?.forEach { f ->
                if (System.currentTimeMillis() - f.lastModified() > 24 * 3600_000L) {
                    f.delete()
                }
            }
            val mime = contentResolver.getType(uri) ?: "image/jpeg"
            val ext = when {
                mime.contains("png") -> ".png"
                mime.contains("webp") -> ".webp"
                else -> ".jpg"
            }
            val outFile = File(dir, "shared_${System.currentTimeMillis()}$ext")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            outFile.absolutePath
        } catch (_: Exception) {
            null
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

    private fun saveBytesToDownloads(bytes: ByteArray, fileName: String, mimeType: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Duwu")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Failed to create Download entry")
            resolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                out.flush()
            } ?: throw IllegalStateException("Failed to open output stream")
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return "下载/Duwu/$fileName"
        }
        val dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: cacheDir
        val outFile = File(dir, fileName)
        outFile.writeBytes(bytes)
        return outFile.absolutePath
    }

    private fun savePngToGallery(bytes: ByteArray, fileName: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_PICTURES}/Duwu"
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Failed to create MediaStore entry")
            resolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                out.flush()
            } ?: throw IllegalStateException("Failed to open output stream")
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return "相册/Duwu/$fileName"
        }

        val dir = getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: cacheDir
        val outFile = File(dir, fileName)
        outFile.writeBytes(bytes)
        return outFile.absolutePath
    }

    private fun sharePng(bytes: ByteArray, fileName: String, title: String) {
        val sharesDir = File(cacheDir, "shares").apply { mkdirs() }
        sharesDir.listFiles()?.forEach { f ->
            if (System.currentTimeMillis() - f.lastModified() > 3600_000L) {
                f.delete()
            }
        }
        val file = File(sharesDir, fileName)
        file.writeBytes(bytes)

        val uri = Uri.parse("content://$packageName.apkprovider/${file.name}")
        val sendIntent = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri("duwu_poster", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(sendIntent, title).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(chooser)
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
