package com.duwu.duwu_app

import android.Manifest
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PersistableBundle
import android.provider.MediaStore
import android.provider.Settings
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private var pendingApkPath: String? = null
    private var initialSharePayload: Map<String, String>? = null
    private var isFlutterShareReady: Boolean = false
    private var installerChannel: MethodChannel? = null
    private var nativeChannel: MethodChannel? = null
    private var widgetPrivacyListener: ((Boolean) -> Unit)? = null
    private var pendingNotificationResult: MethodChannel.Result? = null
    private val imageExecutor = Executors.newSingleThreadExecutor()
    private val installExecutor = Executors.newSingleThreadExecutor()
    private var installInFlight = false
    private val activeShareSeq = AtomicLong(0L)
    @Volatile
    private var isActivityDestroyed = false
    private var isActivityResumed = false

    companion object {
        private const val REQ_POST_NOTIFICATIONS = 2001
        private const val EXTRA_IS_SENSITIVE_COMPAT = "android.content.extra.IS_SENSITIVE"
        private const val MAX_SHARED_IMAGE_BYTES = 10L * 1024L * 1024L
        private const val MAX_NORMALIZE_INPUT_BYTES = 50L * 1024L * 1024L
        private const val DEFAULT_NORMALIZE_MAX_EDGE = 2560
        private const val MAX_DECODE_PIXELS = 250_000_000L
        private const val SHARE_CACHE_DIR = "incoming_shares"
        private const val NORMALIZED_UPLOADS_DIR = "normalized_uploads"
        private val NORMALIZE_QUALITIES = intArrayOf(88, 78, 68, 55)
        private val SUPPORTED_IMAGE_MIME_EXTENSIONS = mapOf(
            "image/jpeg" to ".jpg",
            "image/jpg" to ".jpg",
            "image/png" to ".png",
            "image/webp" to ".webp",
            "image/heic" to ".heic",
            "image/heif" to ".heif",
        )
    }

    private sealed class ShareImageOutcome {
        data class Success(val path: String) : ShareImageOutcome()
        data class Error(val message: String) : ShareImageOutcome()
        object Cancelled : ShareImageOutcome()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        isActivityDestroyed = false
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        installerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duwu.app/installer").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppMeta" -> {
                        val updatesDir = File(cacheDir, UpdateApkVerifier.UPDATES_DIR_NAME).apply { mkdirs() }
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
                            result.error(
                                UpdateApkVerifier.ERROR_INVALID_APK,
                                "安装包路径无效，请重新下载后重试",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        triggerInstallAsync(path, result)
                    }
                    else -> result.notImplemented()
                }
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

        isFlutterShareReady = false
        nativeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duwu.app/native").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialShare" -> {
                        isFlutterShareReady = true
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
                        if (syncPrivacy && privacy == null) {
                            result.error("INVALID_PRIVACY", "Missing widget privacy value", null)
                            return@setMethodCallHandler
                        }
                        runWidgetChannelTask(
                            channel = ch,
                            result = result,
                            errorCode = "WIDGET_SYNC_FAILED",
                            errorMessage = "Failed to sync home widgets",
                            work = { appContext ->
                                val saved = DuwuWidgetStore.saveSyncPayload(
                                    appContext,
                                    payloadJson,
                                    theme,
                                    privacy,
                                    syncPrivacy,
                                )
                                if (saved) {
                                    DuwuWidgetStore.refreshAllWidgets(appContext)
                                }
                                saved
                            },
                            deliver = { res, saved ->
                                if (saved) {
                                    res.success(true)
                                } else {
                                    res.error("WIDGET_SYNC_FAILED", "Failed to persist widget state", null)
                                }
                            },
                        )
                    }
                    "getWidgetState" -> {
                        runWidgetChannelTask(
                            channel = ch,
                            result = result,
                            errorCode = "WIDGET_STATE_FAILED",
                            errorMessage = "Failed to read widget state",
                            work = { appContext ->
                                DuwuWidgetStore.readWidgetState(appContext)
                            },
                            deliver = { res, state ->
                                res.success(state)
                            },
                        )
                    }
                    "requestPinWidget" -> {
                        val kind = call.argument<String>("kind") ?: "daily"
                        result.success(DuwuWidgetStore.requestPinWidget(this, kind))
                    }
                    "updateHomeWidget" -> {
                        runWidgetChannelTask(
                            channel = ch,
                            result = result,
                            errorCode = "WIDGET_REFRESH_FAILED",
                            errorMessage = "Failed to refresh home widgets",
                            work = { appContext ->
                                DuwuWidgetStore.refreshAllWidgets(appContext)
                                true
                            },
                            deliver = { res, ok ->
                                res.success(ok)
                            },
                        )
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
                    "normalizeImageForUpload" -> {
                        val path = call.argument<String>("path")?.trim() ?: ""
                        val maxEdge = (call.argument<Number>("maxEdge")?.toInt() ?: DEFAULT_NORMALIZE_MAX_EDGE).coerceIn(64, 4096)
                        val maxBytes = (call.argument<Number>("maxBytes")?.toInt() ?: MAX_SHARED_IMAGE_BYTES.toInt())
                            .coerceIn(1, MAX_SHARED_IMAGE_BYTES.toInt())
                        if (path.isEmpty() || imageExecutor.isShutdown) {
                            result.error("INVALID_PATH", "图片路径为空或转换服务不可用", null)
                            return@setMethodCallHandler
                        }
                        try {
                            imageExecutor.execute {
                                if (isActivityDestroyed) return@execute
                                val reply = runCatching { normalizeImageToTempJpeg(path, maxEdge, maxBytes).absolutePath }
                                runOnUiThread {
                                    if (isActivityDestroyed || isFinishing || isDestroyed) {
                                        deleteManagedTempFile(reply.getOrNull())
                                        return@runOnUiThread
                                    }
                                    reply.onSuccess { result.success(it) }.onFailure { err ->
                                        val code = if (err is IllegalArgumentException) "NORMALIZE_REJECTED" else "NORMALIZE_FAILED"
                                        val msg = (err as? IllegalArgumentException)?.message
                                            ?: "无法解析该图片格式，请另存为 JPEG、PNG 或 WebP 后重试"
                                        result.error(code, msg, null)
                                    }
                                }
                            }
                        } catch (_: Exception) {
                            result.error("NORMALIZE_FAILED", "图片转换服务不可用，请重试", null)
                        }
                    }
                    "setClipboardText" -> {
                        val text = call.argument<String>("text")
                        val sensitive = call.argument<Boolean>("sensitive") ?: true
                        if (text == null) {
                            result.error("INVALID_TEXT", "Clipboard text is missing", null)
                            return@setMethodCallHandler
                        }
                        try {
                            setClipboardText(text, sensitive)
                            result.success(true)
                        } catch (_: Exception) {
                            // Never log or echo clipboard contents or raw platform exception details.
                            result.error("CLIPBOARD_WRITE_FAILED", "Clipboard write failed", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        registerWidgetPrivacyListener(nativeChannel!!)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unregisterWidgetPrivacyListener()
        installerChannel?.setMethodCallHandler(null)
        installerChannel = null
        nativeChannel?.setMethodCallHandler(null)
        nativeChannel = null
        isFlutterShareReady = false
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun isNativeChannelActive(channel: MethodChannel): Boolean =
        !isActivityDestroyed && !isFinishing && !isDestroyed && nativeChannel === channel

    private fun registerWidgetPrivacyListener(channel: MethodChannel) {
        unregisterWidgetPrivacyListener()
        val activityRef = WeakReference(this)
        val channelRef = WeakReference(channel)
        // Store listener strongly only on this Activity; DuwuWidgetStore keeps a WeakReference.
        val listener: (Boolean) -> Unit = { masked ->
            DuwuWidgetStore.postToMainThread {
                val activity = activityRef.get() ?: return@postToMainThread
                val activeChannel = channelRef.get() ?: return@postToMainThread
                if (!activity.isNativeChannelActive(activeChannel)) return@postToMainThread
                runCatching {
                    activeChannel.invokeMethod("onWidgetStateChanged", mapOf("privacy" to masked))
                }
            }
        }
        widgetPrivacyListener = listener
        DuwuWidgetStore.registerPrivacyChangedListener(listener)
    }

    private fun unregisterWidgetPrivacyListener() {
        val listener = widgetPrivacyListener ?: return
        widgetPrivacyListener = null
        DuwuWidgetStore.unregisterPrivacyChangedListener(listener)
    }

    // Runs widget IO/refreshes sequentially off the UI thread without pinning the Activity;
    // submitted operations still finish if the Activity is destroyed, while stale channel replies are skipped.
    private fun <T> runWidgetChannelTask(
        channel: MethodChannel,
        result: MethodChannel.Result,
        errorCode: String,
        errorMessage: String,
        work: (Context) -> T,
        deliver: (MethodChannel.Result, T) -> Unit,
    ) {
        val appContext = applicationContext
        val activityRef = WeakReference(this)
        val channelRef = WeakReference(channel)
        val submitted = DuwuWidgetStore.enqueue {
            val outcome = runCatching { work(appContext) }
            DuwuWidgetStore.postToMainThread {
                val activity = activityRef.get() ?: return@postToMainThread
                val activeChannel = channelRef.get() ?: return@postToMainThread
                if (!activity.isNativeChannelActive(activeChannel)) return@postToMainThread
                runCatching {
                    outcome
                        .onSuccess { value -> deliver(result, value) }
                        .onFailure { result.error(errorCode, errorMessage, null) }
                }
            }
        }
        if (!submitted && isNativeChannelActive(channel)) {
            runCatching { result.error(errorCode, errorMessage, null) }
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

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null || isActivityDestroyed) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return

        val syncPayload = extractSyncSharePayload(intent)
        if (syncPayload != null) {
            clearPendingInitialShare()
            val seq = activeShareSeq.incrementAndGet()
            deliverSharePayload(syncPayload, seq)
            return
        }

        val action = intent.action ?: return
        val mime = intent.type ?: ""
        if (action == Intent.ACTION_SEND && mime.startsWith("image/", ignoreCase = true)) {
            val uri = extractSharedImageUri(intent)
            clearPendingInitialShare()
            val seq = activeShareSeq.incrementAndGet()
            handleIncomingImageShare(uri, mime, seq)
        }
    }

    private fun extractSyncSharePayload(intent: Intent): Map<String, String>? {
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
            if (mime.startsWith("text/", ignoreCase = true)) {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: ""
                if (text.isNotEmpty()) {
                    return mapOf("type" to "text", "text" to text)
                }
            }
        }
        return null
    }

    private fun extractSharedImageUri(intent: Intent): Uri? {
        val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        if (streamUri != null) return streamUri
        val clip = intent.clipData ?: return null
        return if (clip.itemCount > 0) clip.getItemAt(0)?.uri else null
    }

    // Processes incoming image shares serially off the UI thread to avoid blocking on slow URIs.
    private fun handleIncomingImageShare(uri: Uri?, intentMime: String?, requestSeq: Long) {
        if (uri == null) {
            deliverSharePayload(
                shareImageErrorPayload("未能读取分享的图片，请重新从相册分享或在应用内选图"),
                requestSeq,
            )
            return
        }
        // Reject non-content URIs (e.g. file://) to avoid local file access bypasses.
        if (!ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true)) {
            deliverSharePayload(
                shareImageErrorPayload("暂不支持此类图片路径，请从系统相册或文件管理器重新分享"),
                requestSeq,
            )
            return
        }
        val normalizedIntentMime = normalizeMimeType(intentMime)
        if (normalizedIntentMime != null &&
            normalizedIntentMime != "image/*" &&
            !isShareMimeSupported(normalizedIntentMime)
        ) {
            deliverSharePayload(
                shareImageErrorPayload(unsupportedImageMimeMessage(normalizedIntentMime)),
                requestSeq,
            )
            return
        }
        if (imageExecutor.isShutdown) return
        try {
            imageExecutor.execute {
                val isCancelled: () -> Boolean = {
                    isActivityDestroyed ||
                        activeShareSeq.get() != requestSeq ||
                        Thread.currentThread().isInterrupted
                }
                if (isCancelled()) return@execute
                val outcome = prepareSharedImageFromUri(uri, isCancelled)
                if (outcome is ShareImageOutcome.Cancelled) return@execute
                val createdPath = (outcome as? ShareImageOutcome.Success)?.path
                val payload = when (outcome) {
                    is ShareImageOutcome.Success -> mapOf("type" to "image", "path" to outcome.path)
                    is ShareImageOutcome.Error -> shareImageErrorPayload(outcome.message)
                    ShareImageOutcome.Cancelled -> return@execute
                }
                if (isCancelled()) {
                    deleteManagedTempFile(createdPath)
                    return@execute
                }
                runOnUiThread {
                    if (isActivityDestroyed ||
                        isFinishing ||
                        isDestroyed ||
                        activeShareSeq.get() != requestSeq
                    ) {
                        deleteManagedTempFile(createdPath)
                        return@runOnUiThread
                    }
                    deliverSharePayload(payload, requestSeq)
                }
            }
        } catch (_: Exception) {
            if (!isActivityDestroyed && activeShareSeq.get() == requestSeq) {
                deliverSharePayload(
                    shareImageErrorPayload("图片处理服务暂不可用，请稍后重试或在应用内选图"),
                    requestSeq,
                )
            }
        }
    }

    // Caches payloads arriving before getInitialShare and pushes directly afterwards.
    private fun deliverSharePayload(payload: Map<String, String>, requestSeq: Long) {
        if (isActivityDestroyed ||
            isFinishing ||
            isDestroyed ||
            activeShareSeq.get() != requestSeq
        ) {
            deleteManagedTempFile(payload["path"])
            return
        }
        val channel = nativeChannel
        if (isFlutterShareReady && channel != null) {
            try {
                channel.invokeMethod("onShareReceived", payload)
            } catch (_: Exception) {
                deleteManagedTempFile(payload["path"])
            }
        } else {
            val previousPath = initialSharePayload?.get("path")
            initialSharePayload = payload
            if (previousPath != null && previousPath != payload["path"]) {
                deleteManagedTempFile(previousPath)
            }
        }
    }

    private fun clearPendingInitialShare() {
        val previousPath = initialSharePayload?.get("path")
        initialSharePayload = null
        deleteManagedTempFile(previousPath)
    }

    private fun deleteManagedTempFile(path: String?) {
        val trimmed = path?.trim().orEmpty()
        if (trimmed.isEmpty()) return
        runCatching {
            val target = File(trimmed).canonicalFile
            if (!target.isFile) return
            val managedRoots = listOf(
                File(cacheDir, SHARE_CACHE_DIR),
                File(cacheDir, NORMALIZED_UPLOADS_DIR),
            )
            val isManaged = managedRoots.any { root ->
                val rootPath = root.canonicalPath
                target.path.startsWith(if (rootPath.endsWith(File.separator)) rootPath else "$rootPath${File.separator}")
            }
            if (isManaged) {
                target.delete()
            }
        }
    }

    private fun shareImageErrorPayload(message: String): Map<String, String> =
        mapOf("type" to "image_error", "text" to message)

    private fun unsupportedImageMimeMessage(mime: String?): String =
        if (mime == "image/heic" || mime == "image/heif") {
            "当前系统版本暂不支持直接导入 HEIC/HEIF 图片，请先在相册另存为 JPEG 或 PNG 后重试"
        } else {
            "暂不支持该图片格式，请另存为 JPEG、PNG 或 WebP 后重新分享"
        }

    // Maps normalization rejections to fixed actionable Chinese copy without leaking raw errors.
    private fun mapNormalizeRejectionMessage(raw: String?): String = when (raw) {
        "转换后的图片仍超过 10MB 限制，请裁剪后重试" ->
            "图片压缩后仍超过 10MB 上限，请先裁剪或降低分辨率后再分享"
        "图片文件过大，请先压缩或裁剪后再上传" ->
            "图片超过 50MB 上限，请先裁剪或压缩后再分享"
        "图片格式不受支持或尺寸异常，无法解析" ->
            "图片格式不受支持或尺寸异常，请另存为 JPEG、PNG 或 WebP 后重试"
        "图片文件为空，请重新选择图片" ->
            "图片文件为空或无法读取，请重新选择图片后再分享"
        "当前系统版本不支持图片格式转换，请先转为 JPEG、PNG 或 WebP 后重试" ->
            "当前系统版本暂不支持自动压缩超过 10MB 的图片，请先裁剪或压缩到 10MB 以内后再分享"
        else ->
            "无法处理该图片，请先裁剪或另存为小于 10MB 的 JPEG/PNG 后重试"
    }

    private fun normalizeMimeType(raw: String?): String? =
        raw?.substringBefore(';')?.trim()?.lowercase(Locale.US)?.ifEmpty { null }

    private fun isShareMimeSupported(mime: String?): Boolean =
        mime != null && mime in SUPPORTED_IMAGE_MIME_EXTENSIONS &&
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P || (mime != "image/heic" && mime != "image/heif"))

    private fun isAllowedNormalizationSource(file: File): Boolean {
        val src = runCatching { file.canonicalFile }.getOrNull() ?: return false
        if (!src.isFile || !src.canRead()) return false
        val roots = listOfNotNull(
            cacheDir, filesDir, filesDir.parentFile?.let { File(it, "app_flutter") },
            externalCacheDir, getExternalFilesDir(null),
        )
        return roots.any { r ->
            val rp = runCatching { r.canonicalPath }.getOrNull() ?: return@any false
            src.path.startsWith(if (rp.endsWith(File.separator)) rp else "$rp${File.separator}")
        }
    }

    // Decodes an app-private image into a temporary JPEG off the main thread.
    private fun normalizeImageToTempJpeg(sourcePath: String, maxEdge: Int, maxBytes: Int): File {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            throw IllegalArgumentException("当前系统版本不支持图片格式转换，请先转为 JPEG、PNG 或 WebP 后重试")
        }
        val sourceFile = File(sourcePath)
        require(isAllowedNormalizationSource(sourceFile)) { "仅允许转换应用私有目录内的图片" }
        val len = sourceFile.length()
        require(len > 0L) { "图片文件为空，请重新选择图片" }
        require(len <= MAX_NORMALIZE_INPUT_BYTES) { "图片文件过大，请先压缩或裁剪后再上传" }
        val outDir = File(cacheDir, NORMALIZED_UPLOADS_DIR).apply { mkdirs() }
        val cutoff = System.currentTimeMillis() - 2L * 3600_000L
        outDir.listFiles()?.forEach { if (it.lastModified() < cutoff) it.delete() }

        var decoded: Bitmap? = null
        var flattened: Bitmap? = null
        var outFile: File? = null
        var committed = false
        try {
            val raw = ImageDecoder.decodeBitmap(ImageDecoder.createSource(sourceFile)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.isMutableRequired = false
                val w = info.size.width
                val h = info.size.height
                val mimeOk = info.mimeType.isEmpty() || info.mimeType.startsWith("image/", ignoreCase = true)
                require(mimeOk && w > 0 && h > 0 && w.toLong() * h.toLong() <= MAX_DECODE_PIXELS) {
                    "图片格式不受支持或尺寸异常，无法解析"
                }
                val longest = maxOf(w, h)
                if (longest > maxEdge) {
                    val scale = maxEdge.toDouble() / longest.toDouble()
                    decoder.setTargetSize(maxOf(1, (w * scale).roundToInt()), maxOf(1, (h * scale).roundToInt()))
                }
            }
            decoded = raw
            val bitmap = if (raw.hasAlpha()) {
                Bitmap.createBitmap(raw.width, raw.height, Bitmap.Config.ARGB_8888).also { flat ->
                    flattened = flat
                    Canvas(flat).apply { drawColor(Color.WHITE); drawBitmap(raw, 0f, 0f, null) }
                }
            } else raw
            val target = File.createTempFile("upload_", ".jpg", outDir).also { outFile = it }
            for (q in NORMALIZE_QUALITIES) {
                if (FileOutputStream(target).use { bitmap.compress(Bitmap.CompressFormat.JPEG, q, it) } &&
                    target.length() in 1L..maxBytes.toLong()
                ) {
                    committed = true
                    return target
                }
            }
            throw IllegalArgumentException("转换后的图片仍超过 10MB 限制，请裁剪后重试")
        } finally {
            if (flattened != null && flattened !== decoded) flattened?.recycle()
            decoded?.recycle()
            if (!committed) outFile?.delete()
        }
    }

    // Copies a shared content:// image off the UI thread, shrinking 10~50 MiB originals via normalizeImageToTempJpeg.
    private fun prepareSharedImageFromUri(
        uri: Uri,
        isCancelled: () -> Boolean,
    ): ShareImageOutcome {
        if (isCancelled()) return ShareImageOutcome.Cancelled

        val resolverMime = try {
            normalizeMimeType(contentResolver.getType(uri))
        } catch (_: SecurityException) {
            return ShareImageOutcome.Error("无法读取分享的图片，请检查来源应用权限，或先保存到相册后再从应用内选图")
        } catch (_: Exception) {
            null
        }
        // Allow generic resolver MIME types to proceed to bounded header sniffing;
        // final acceptance still enforces supported image headers, dimensions, and byte limits.
        if (resolverMime != null &&
            resolverMime != "image/*" &&
            resolverMime != "application/octet-stream" &&
            !isShareMimeSupported(resolverMime)
        ) {
            return ShareImageOutcome.Error(unsupportedImageMimeMessage(resolverMime))
        }

        var stagingFile: File? = null
        var normalizedFile: File? = null
        var finalFile: File? = null
        var committed = false
        try {
            val dir = File(cacheDir, SHARE_CACHE_DIR).apply { mkdirs() }
            val now = System.currentTimeMillis()
            dir.listFiles()?.forEach { f ->
                if (now - f.lastModified() > 24 * 3600_000L) {
                    f.delete()
                }
            }

            if (isCancelled()) return ShareImageOutcome.Cancelled

            val staging = File.createTempFile("shared_", ".tmp", dir)
            stagingFile = staging
            val input = try {
                contentResolver.openInputStream(uri)
            } catch (_: SecurityException) {
                return ShareImageOutcome.Error("无法读取分享的图片，请检查来源应用权限，或先保存到相册后再从应用内选图")
            } catch (_: Exception) {
                return ShareImageOutcome.Error("无法读取分享的图片，请先保存到相册后再从应用内选图")
            } ?: return ShareImageOutcome.Error("无法读取分享的图片，请先保存到相册后再从应用内选图")

            var totalBytes = 0L
            input.use { stream ->
                FileOutputStream(staging).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        if (isCancelled()) return ShareImageOutcome.Cancelled
                        val read = stream.read(buffer)
                        if (read == -1) break
                        totalBytes += read
                        if (totalBytes > MAX_NORMALIZE_INPUT_BYTES) {
                            return ShareImageOutcome.Error("图片超过 50MB 上限，请先裁剪或压缩后再分享")
                        }
                        output.write(buffer, 0, read)
                    }
                }
            }
            if (isCancelled()) return ShareImageOutcome.Cancelled
            if (totalBytes <= 0L) {
                return ShareImageOutcome.Error("图片文件为空或无法读取，请重新选择图片后再分享")
            }

            // Validate image format and dimensions from headers without decoding full bitmap.
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(staging.absolutePath, bounds)
            val detectedMime = normalizeMimeType(bounds.outMimeType)
            val width = bounds.outWidth
            val height = bounds.outHeight
            if (width <= 0 || height <= 0) {
                return ShareImageOutcome.Error("图片已损坏或格式不受支持，请另存为 JPEG、PNG 或 WebP 后重试")
            }
            val ext = if (isShareMimeSupported(detectedMime)) {
                SUPPORTED_IMAGE_MIME_EXTENSIONS[detectedMime]
            } else {
                null
            }
            if (ext == null) {
                return ShareImageOutcome.Error(unsupportedImageMimeMessage(detectedMime))
            }
            if (width.toLong() * height.toLong() > MAX_DECODE_PIXELS) {
                return ShareImageOutcome.Error("图片分辨率过高，请先裁剪或缩小尺寸后再分享")
            }
            if (isCancelled()) return ShareImageOutcome.Cancelled

            if (totalBytes <= MAX_SHARED_IMAGE_BYTES) {
                val outFile = File(dir, "${staging.nameWithoutExtension}$ext")
                if (!staging.renameTo(outFile)) {
                    return ShareImageOutcome.Error("无法缓存分享的图片，请释放存储空间后重试")
                }
                finalFile = outFile
                stagingFile = null
                if (isCancelled()) return ShareImageOutcome.Cancelled
                committed = true
                return ShareImageOutcome.Success(outFile.absolutePath)
            }

            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                return ShareImageOutcome.Error("当前系统版本暂不支持自动压缩超过 10MB 的图片，请先裁剪或压缩到 10MB 以内后再分享")
            }
            val normalized = try {
                normalizeImageToTempJpeg(
                    staging.absolutePath,
                    DEFAULT_NORMALIZE_MAX_EDGE,
                    MAX_SHARED_IMAGE_BYTES.toInt(),
                )
            } catch (e: IllegalArgumentException) {
                return ShareImageOutcome.Error(mapNormalizeRejectionMessage(e.message))
            } catch (_: OutOfMemoryError) {
                return ShareImageOutcome.Error("图片过大导致内存不足，请先裁剪或压缩到 10MB 以内后再分享")
            } catch (_: Exception) {
                return ShareImageOutcome.Error("无法处理该大图，请先裁剪或另存为小于 10MB 的 JPEG/PNG 后重试")
            }
            normalizedFile = normalized
            if (isCancelled()) return ShareImageOutcome.Cancelled

            val outFile = File(dir, "${staging.nameWithoutExtension}.jpg")
            val target = if (normalized.renameTo(outFile)) {
                normalizedFile = null
                outFile
            } else {
                normalized
            }
            finalFile = target
            if (isCancelled()) return ShareImageOutcome.Cancelled
            committed = true
            return ShareImageOutcome.Success(target.absolutePath)
        } catch (_: OutOfMemoryError) {
            return ShareImageOutcome.Error("图片过大导致内存不足，请先裁剪或压缩后再分享")
        } catch (_: Exception) {
            return if (isCancelled()) {
                ShareImageOutcome.Cancelled
            } else {
                ShareImageOutcome.Error("无法读取分享的图片，请先保存到相册后再从应用内选图")
            }
        } finally {
            stagingFile?.delete()
            if (!committed) {
                normalizedFile?.delete()
                finalFile?.delete()
            }
        }
    }

    override fun onDestroy() {
        isActivityDestroyed = true
        isActivityResumed = false
        pendingApkPath = null
        activeShareSeq.incrementAndGet()
        clearPendingInitialShare()
        isFlutterShareReady = false
        unregisterWidgetPrivacyListener()
        installerChannel?.setMethodCallHandler(null)
        installerChannel = null
        nativeChannel?.setMethodCallHandler(null)
        nativeChannel = null
        installExecutor.shutdownNow()
        imageExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onPause() {
        isActivityResumed = false
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        val pending = pendingApkPath
        if (pending != null) {
            // Always consume pending path on return so denied permission never auto-launches later.
            pendingApkPath = null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                packageManager.canRequestPackageInstalls()
            ) {
                triggerInstallAsync(pending, null)
            }
        }
    }

    // Writes plain text to the system clipboard, tagging ClipDescription.EXTRA_IS_SENSITIVE
    // prior to writing when requested (PersistableBundle compatible on API 24+).
    private fun setClipboardText(text: String, sensitive: Boolean) {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: throw IllegalStateException("Clipboard service unavailable")
        val clip = ClipData.newPlainText("", text)
        if (sensitive && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val extras = PersistableBundle().apply {
                val key = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    ClipDescription.EXTRA_IS_SENSITIVE
                } else {
                    EXTRA_IS_SENSITIVE_COMPAT
                }
                putBoolean(key, true)
            }
            clip.description.extras = extras
        }
        clipboard.setPrimaryClip(clip)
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

    // Use the same verification before requesting permission and upon returning
    // from Settings. Only the initial request has a pending Flutter result.
    private fun triggerInstallAsync(path: String, result: MethodChannel.Result?) {
        fun fail(message: String, code: String = UpdateApkVerifier.ERROR_INSTALL_FAILED) {
            if (result != null) {
                result.error(code, message, null)
            } else if (isActivityResumed) {
                Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()
            }
        }
        if (installInFlight) {
            fail("安装请求正在处理中，请稍候", UpdateApkVerifier.ERROR_INSTALL_IN_PROGRESS)
            return
        }
        if (isActivityDestroyed || isDestroyed || isFinishing || !isActivityResumed) {
            fail("请回到渡物后重新尝试安装", UpdateApkVerifier.ERROR_NOT_RESUMED)
            return
        }
        if (installExecutor.isShutdown) {
            fail("暂时无法安装，请稍后重试", UpdateApkVerifier.ERROR_INSTALL_FAILED)
            return
        }
        pendingApkPath = null
        installInFlight = true
        val appContext = applicationContext
        // Executor submission and shutdown, as well as the busy flag, are main-thread only.
        installExecutor.execute {
            val apk = try {
                UpdateApkVerifier.verify(appContext, path)
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                installInFlight = false
                if (isActivityDestroyed || isDestroyed || isFinishing || installerChannel == null) {
                    return@runOnUiThread
                }
                when {
                    apk == null -> fail(
                        "安装包校验未通过，请重新下载",
                        UpdateApkVerifier.ERROR_INVALID_APK,
                    )
                    !isActivityResumed -> fail(
                        "请回到渡物后重新尝试安装",
                        UpdateApkVerifier.ERROR_NOT_RESUMED,
                    )
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls() -> {
                        if (result != null && launchInstallPermissionSettings()) {
                            pendingApkPath = apk.path
                            result.success("NEED_PERMISSION")
                        } else {
                            fail("请检查安装权限后重试", UpdateApkVerifier.ERROR_INSTALL_FAILED)
                        }
                    }
                    launchPackageInstaller(apk) -> result?.success("LAUNCHED")
                    else -> fail("暂时无法打开系统安装器，请稍后重试", UpdateApkVerifier.ERROR_INSTALL_FAILED)
                }
            }
        }
    }

    private fun launchInstallPermissionSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        // Launch in the current Activity task so FLAG_ACTIVITY_NEW_TASK does not
        // bring an existing unrelated Settings task to the front instead of this page.
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:$packageName"),
        )
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun launchPackageInstaller(apkFile: File): Boolean {
        val uri = Uri.Builder()
            .scheme(ContentResolver.SCHEME_CONTENT)
            .authority("$packageName.apkprovider")
            .appendPath(UpdateApkVerifier.UPDATES_DIR_NAME)
            .appendPath(apkFile.name)
            .build()
        // Launch in the current Activity task without FLAG_ACTIVITY_NEW_TASK so Android
        // starts a fresh install confirmation instead of resuming a stale InstallSuccess task.
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
