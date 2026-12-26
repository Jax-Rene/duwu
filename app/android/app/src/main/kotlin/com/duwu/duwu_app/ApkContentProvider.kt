package com.duwu.duwu_app

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

class ApkContentProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun resolveFile(uri: Uri): File {
        val ctx = context ?: throw FileNotFoundException("No context")
        val segments = uri.pathSegments
        // Serve update APKs strictly from cacheDir/updates and never from shares.
        if (segments.size == 2 && segments[0] == UpdateApkVerifier.UPDATES_DIR_NAME) {
            return UpdateApkVerifier.resolveUpdateApkByName(ctx.cacheDir, segments[1])
                ?: throw FileNotFoundException("Update package not found")
        }
        if (segments.size == 1) {
            val name = segments[0]
            if (name.endsWith(".apk", ignoreCase = true)) {
                return UpdateApkVerifier.resolveUpdateApkByName(ctx.cacheDir, name)
                    ?: throw FileNotFoundException("Update package not found")
            }
            val baseDir = File(ctx.cacheDir, "shares").canonicalFile
            val target = File(baseDir, name).canonicalFile
            if (target.parentFile == baseDir && target.isFile) {
                return target
            }
        }
        throw FileNotFoundException("File not found")
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor {
        val file = resolveFile(uri)
        val cols = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val values = Array<Any?>(cols.size) { i ->
            when (cols[i]) {
                OpenableColumns.DISPLAY_NAME -> file.name
                OpenableColumns.SIZE -> file.length()
                else -> null
            }
        }
        return MatrixCursor(cols, 1).apply { addRow(values) }
    }

    override fun getType(uri: Uri): String {
        val name = uri.lastPathSegment?.lowercase() ?: ""
        return when {
            name.endsWith(".png") -> "image/png"
            name.endsWith(".jpg") || name.endsWith(".jpeg") -> "image/jpeg"
            else -> "application/vnd.android.package-archive"
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") {
            throw SecurityException("Write mode is not supported")
        }
        val file = resolveFile(uri)
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }
}
