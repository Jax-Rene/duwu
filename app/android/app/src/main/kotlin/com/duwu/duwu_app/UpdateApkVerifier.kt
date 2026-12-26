package com.duwu.duwu_app

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import android.system.Os
import android.system.OsConstants
import java.io.File

internal object UpdateApkVerifier {
    const val UPDATES_DIR_NAME = "updates"
    const val ERROR_INVALID_APK = "INVALID_APK"
    const val ERROR_NOT_RESUMED = "NOT_RESUMED"
    const val ERROR_INSTALL_IN_PROGRESS = "INSTALL_IN_PROGRESS"
    const val ERROR_INSTALL_FAILED = "INSTALL_FAILED"
    private const val MAX_APK_BYTES = 256L * 1024 * 1024
    private val apkName = Regex("[A-Za-z0-9][A-Za-z0-9._-]*\\.apk")

    // AOSP 9.0_r1 and 10.0_r1 getPackageArchiveInfo only invokes collectCertificates when
    // GET_SIGNATURES is set, while GET_SIGNING_CERTIFICATES populates signingInfo on API 28+.
    @Suppress("DEPRECATION")
    internal fun archiveInfoFlags(sdkInt: Int = Build.VERSION.SDK_INT): Int =
        if (sdkInt >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
        } else {
            PackageManager.GET_SIGNATURES
        }

    @Suppress("DEPRECATION")
    internal fun installedInfoFlags(sdkInt: Int = Build.VERSION.SDK_INT): Int =
        if (sdkInt >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

    // The channel and content provider must always resolve exactly the same file.
    fun resolveUpdateApkByName(cacheDir: File, name: String): File? {
        if (name.length > 180 || !apkName.matches(name)) return null
        return try {
            val dir = File(cacheDir.canonicalFile, UPDATES_DIR_NAME)
            if (!OsConstants.S_ISDIR(Os.lstat(dir.path).st_mode)) return null
            val candidate = File(dir, name)
            val stat = Os.lstat(candidate.path)
            candidate.takeIf {
                OsConstants.S_ISREG(stat.st_mode) && stat.st_size in 1..MAX_APK_BYTES &&
                    it.canonicalFile == it
            }
        } catch (_: Exception) {
            null
        }
    }

    // Check the running app's actual signer set, never a value supplied by the update feed.
    // The system installer remains responsible for final Android package verification.
    @Suppress("DEPRECATION")
    fun verify(context: Context, rawPath: String): File? {
        val name = File(rawPath).name
        val apk = resolveUpdateApkByName(context.cacheDir, name) ?: return null
        if (rawPath != apk.path && rawPath != File(File(context.cacheDir, UPDATES_DIR_NAME), name).path) {
            return null
        }
        val pm = context.packageManager
        val update = pm.getPackageArchiveInfo(apk.path, archiveInfoFlags()) ?: return null
        if (update.packageName != context.packageName) return null
        val current = pm.getPackageInfo(context.packageName, installedInfoFlags())
        if (update.code() <= current.code()) return null
        val installedSigners = current.currentSigners() ?: return null
        return apk.takeIf { update.currentSigners() == installedSigners }
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.code(): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) longVersionCode else versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun PackageInfo.currentSigners(): Set<Signature>? {
        // On API 28+, accept only the current apkContentsSigners set without falling back to
        // legacy signatures or rotated signingCertificateHistory.
        val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            signingInfo?.apkContentsSigners
        } else {
            signatures
        }
        if (signers.isNullOrEmpty() || signers.any { it.toByteArray().isEmpty() }) return null
        return signers.toSet()
    }
}
