package com.duwu.duwu_app

import android.app.Activity
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** Only one export at a time. All pending state belongs to the main thread.
 * No file data is placed in an Intent or savedInstanceState.
 */
internal class ExternalFileSaver {
    enum class SaveTarget { GALLERY_PNG, DOWNLOAD_FILE }

    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: Pending? = null

    private class Pending(
        val result: MethodChannel.Result,
        val isChannelActive: () -> Boolean,
        var pickerBytes: ByteArray? = null,
    )

    private sealed class SaveOutcome {
        data class Success(val location: String) : SaveOutcome()
        data class Error(val code: String, val message: String) : SaveOutcome()
    }

    fun save(
        activity: Activity,
        target: SaveTarget,
        bytes: ByteArray?,
        rawFileName: String?,
        rawMimeType: String?,
        result: MethodChannel.Result,
        isChannelActive: () -> Boolean,
    ) {
        if (bytes == null || bytes.isEmpty()) {
            val emptyMessage = if (target == SaveTarget.GALLERY_PNG) {
                "图片内容为空，无法保存"
            } else {
                "文件内容为空，无法保存"
            }
            result.error(ERROR_EMPTY_BYTES, emptyMessage, null)
            return
        }
        if (ioExecutor.isShutdown || activity.isFinishing || activity.isDestroyed) {
            result.error(ERROR_SAVE_FAILED, "保存服务暂不可用，请重试", null)
            return
        }
        if (pending != null) {
            result.error(ERROR_SAVE_IN_PROGRESS, "正在保存，请稍候", null)
            return
        }

        val fallbackName = when (target) {
            SaveTarget.GALLERY_PNG -> "duwu_share_${System.currentTimeMillis()}.png"
            SaveTarget.DOWNLOAD_FILE -> "duwu_backup_${System.currentTimeMillis()}"
        }
        val safeFileName = rawFileName?.takeIf {
            // Duwu generates all export names locally.
            it.matches(Regex("[a-zA-Z0-9_-]{1,108}\\.[a-zA-Z0-9]{1,10}"))
        } ?: fallbackName
        val safeMimeType = when {
            target == SaveTarget.GALLERY_PNG -> "image/png"
            rawMimeType == "application/json" || rawMimeType == "application/zip" ||
                rawMimeType == "text/csv" -> rawMimeType
            else -> "application/octet-stream"
        }
        val request = Pending(result, isChannelActive)
        pending = request
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = activity.applicationContext.contentResolver
            submitWrite(request) {
                writeToMediaStoreQPlus(resolver, target, bytes, safeFileName, safeMimeType)
            }
            return
        }

        request.pickerBytes = bytes
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(
                buildCreateDocumentIntent(safeFileName, safeMimeType), REQUEST_CODE_CREATE_DOCUMENT,
            )
        } catch (_: Exception) {
            finish(request, SaveOutcome.Error(ERROR_SAVE_FAILED, "无法打开系统保存窗口，请检查文件管理器"))
        }
    }

    fun handleActivityResult(
        appContext: Context,
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ): Boolean {
        if (requestCode != REQUEST_CODE_CREATE_DOCUMENT) return false
        val request = pending ?: return true
        val bytes = request.pickerBytes ?: return true
        request.pickerBytes = null
        val uri = data?.data
        when {
            resultCode == Activity.RESULT_CANCELED ->
                finish(request, SaveOutcome.Error("SAVE_CANCELLED", "已取消保存"))
            resultCode != Activity.RESULT_OK || uri == null || !isContentUri(uri) ->
                finish(request, SaveOutcome.Error(ERROR_SAVE_FAILED, "未获取到有效保存位置，请重新选择"))
            else -> {
                val resolver = appContext.contentResolver
                submitWrite(request) { writeToSafDocument(resolver, uri, bytes) }
            }
        }
        return true
    }

    fun cancelPending() {
        pending = null
    }

    fun shutdown() {
        cancelPending()
        ioExecutor.shutdown()
    }

    private fun submitWrite(request: Pending, work: () -> SaveOutcome) {
        // A channel can detach while the system is still writing. Do not retain it.
        val saverRef = WeakReference(this)
        val requestRef = WeakReference(request)
        val handler = main
        val fallbackOutcome = SaveOutcome.Error(ERROR_SAVE_FAILED, "保存失败，请检查存储空间后重试")
        try {
            ioExecutor.execute {
                // Prepare the generic failure outcome and callback before entering work so
                // pending state is still cleared on Error (e.g. OOM) without swallowing it.
                var outcome: SaveOutcome = fallbackOutcome
                val deliverOutcome = Runnable {
                    requestRef.get()?.let { saverRef.get()?.finish(it, outcome) }
                }
                try {
                    outcome = work()
                } catch (_: Exception) {
                    outcome = fallbackOutcome
                } finally {
                    handler.post(deliverOutcome)
                }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            finish(request, SaveOutcome.Error(ERROR_SAVE_FAILED, "保存服务暂不可用，请重试"))
        }
    }

    private fun finish(request: Pending, outcome: SaveOutcome) {
        if (pending !== request) return
        pending = null
        if (!request.isChannelActive()) return
        when (outcome) {
            is SaveOutcome.Success -> request.result.success(outcome.location)
            is SaveOutcome.Error -> request.result.error(outcome.code, outcome.message, null)
        }
    }

    private companion object {
        const val REQUEST_CODE_CREATE_DOCUMENT = 0x5D47
        const val ERROR_EMPTY_BYTES = "EMPTY_BYTES"
        const val ERROR_SAVE_FAILED = "SAVE_FAILED"
        const val ERROR_SAVE_IN_PROGRESS = "SAVE_IN_PROGRESS"
        const val SAF_SUCCESS_LOCATION = "所选位置"

        fun buildCreateDocumentIntent(fileName: String, mimeType: String): Intent =
            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mimeType
                putExtra(Intent.EXTRA_TITLE, fileName)
            }

        fun isContentUri(uri: Uri?): Boolean {
            if (uri == null) return false
            return ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true) &&
                !uri.authority.isNullOrBlank()
        }

        // Writes to a newly inserted MediaStore IS_PENDING entry and rolls back only that entry on failure.
        fun writeToMediaStoreQPlus(
            resolver: ContentResolver,
            target: SaveTarget,
            bytes: ByteArray,
            fileName: String,
            mimeType: String,
        ): SaveOutcome {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                return SaveOutcome.Error(ERROR_SAVE_FAILED, "当前系统版本不支持此保存方式")
            }
            val collectionUri = when (target) {
                SaveTarget.GALLERY_PNG -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                SaveTarget.DOWNLOAD_FILE -> MediaStore.Downloads.EXTERNAL_CONTENT_URI
            }
            val relativePath = when (target) {
                SaveTarget.GALLERY_PNG -> "${Environment.DIRECTORY_PICTURES}/Duwu"
                SaveTarget.DOWNLOAD_FILE -> "${Environment.DIRECTORY_DOWNLOADS}/Duwu"
            }
            val visibleDir = when (target) {
                SaveTarget.GALLERY_PNG -> "相册/Duwu"
                SaveTarget.DOWNLOAD_FILE -> "下载/Duwu"
            }

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val insertedUri = try {
                resolver.insert(collectionUri, values)
            } catch (_: SecurityException) {
                return SaveOutcome.Error(ERROR_SAVE_FAILED, "没有保存权限，请重试")
            } catch (_: Exception) {
                return SaveOutcome.Error(ERROR_SAVE_FAILED, "无法创建保存文件，请重试")
            } ?: return SaveOutcome.Error(ERROR_SAVE_FAILED, "无法创建保存文件，请重试")

            var published = false
            try {
                val output = resolver.openOutputStream(insertedUri)
                    ?: return SaveOutcome.Error(ERROR_SAVE_FAILED, "无法写入文件，请重试")
                output.use { out ->
                    out.write(bytes)
                    out.flush()
                }
                val publishValues = ContentValues(1).apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                val updatedRows = resolver.update(insertedUri, publishValues, null, null)
                if (updatedRows <= 0) {
                    return SaveOutcome.Error(ERROR_SAVE_FAILED, "文件尚未保存成功，请重试")
                }
                published = true
                return SaveOutcome.Success(visibleDir)
            } catch (_: SecurityException) {
                return SaveOutcome.Error(ERROR_SAVE_FAILED, "没有保存权限，请重试")
            } catch (_: Exception) {
                return SaveOutcome.Error(ERROR_SAVE_FAILED, "保存失败，请检查存储空间后重试")
            } finally {
                if (!published) {
                    runCatching { resolver.delete(insertedUri, null, null) }
                }
            }
        }

        // Writes to a user-selected SAF content:// URI without deleting or explicitly truncating it.
        fun writeToSafDocument(
            resolver: ContentResolver,
            uri: Uri,
            bytes: ByteArray,
        ): SaveOutcome {
            return try {
                val output = resolver.openOutputStream(uri)
                    ?: return SaveOutcome.Error(ERROR_SAVE_FAILED, "无法写入所选位置，请重试")
                output.use { out ->
                    out.write(bytes)
                    out.flush()
                }
                SaveOutcome.Success(SAF_SUCCESS_LOCATION)
            } catch (_: SecurityException) {
                SaveOutcome.Error(ERROR_SAVE_FAILED, "没有写入所选位置的权限，请重新选择")
            } catch (_: Exception) {
                SaveOutcome.Error(ERROR_SAVE_FAILED, "保存失败，请检查存储空间后重试")
            }
        }
    }
}
