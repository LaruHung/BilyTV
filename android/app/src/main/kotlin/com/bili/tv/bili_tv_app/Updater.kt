package com.bili.tv.bili_tv_app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

/**
 * BilyTV in-app update: native helpers only.
 * Download, manifest signature and SHA-256 checks happen in Dart (UpdateService);
 * this side inspects the APK (package, versionCode, signer) and hands it to the
 * system PackageInstaller, which always shows the system confirmation screen.
 */
object Updater {
    const val ACTION_INSTALL_STATUS = "com.bear.bilitv.UPDATE_INSTALL_STATUS"

    /** Set by MainActivity; receives (status, message) for the Dart side. */
    @Volatile
    var statusListener: ((Int, String?) -> Unit)? = null

    fun canRequestInstall(ctx: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            ctx.packageManager.canRequestPackageInstalls()
        } else {
            true
        }

    /** Opens the per-app "install unknown apps" page. Returns false if the TV has no such page. */
    fun openInstallSettings(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + ctx.packageName))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            if (intent.resolveActivity(ctx.packageManager) == null) return false
            ctx.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun freeBytes(ctx: Context): Long = try {
        StatFs(ctx.cacheDir.absolutePath).availableBytes
    } catch (_: Exception) {
        -1L
    }

    @Suppress("DEPRECATION")
    private fun signerDigests(info: PackageInfo?): List<String> {
        if (info == null) return emptyList()
        val sigs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val si = info.signingInfo ?: return legacySigs(info)
            if (si.hasMultipleSigners()) si.apkContentsSigners else si.signingCertificateHistory
        } else {
            info.signatures
        } ?: return emptyList()
        val md = MessageDigest.getInstance("SHA-256")
        return sigs.map { s -> md.digest(s.toByteArray()).joinToString("") { "%02x".format(it) } }.sorted()
    }

    @Suppress("DEPRECATION")
    private fun legacySigs(info: PackageInfo): List<String> {
        val md = MessageDigest.getInstance("SHA-256")
        return (info.signatures ?: return emptyList())
            .map { s -> md.digest(s.toByteArray()).joinToString("") { "%02x".format(it) } }.sorted()
    }

    @Suppress("DEPRECATION")
    private fun versionCodeOf(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signingFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
        } else {
            PackageManager.GET_SIGNATURES
        }

    /**
     * Inspects a downloaded APK and the installed app.
     * Returns null when the archive cannot be parsed.
     */
    fun inspect(ctx: Context, path: String): Map<String, Any?>? {
        val pm = ctx.packageManager
        val flags = signingFlags()
        val archive = pm.getPackageArchiveInfo(path, flags) ?: return null
        archive.applicationInfo?.let {
            it.sourceDir = path
            it.publicSourceDir = path
        }
        val installed = pm.getPackageInfo(ctx.packageName, flags)
        // Some Android 9 builds drop signingInfo for archives; retry with legacy flag only.
        var archiveSigners = signerDigests(archive)
        if (archiveSigners.isEmpty()) {
            @Suppress("DEPRECATION")
            archiveSigners = signerDigests(pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNATURES))
        }
        return mapOf(
            "packageName" to archive.packageName,
            "versionCode" to versionCodeOf(archive),
            "versionName" to archive.versionName,
            "signers" to archiveSigners,
            "installedPackage" to ctx.packageName,
            "installedVersionCode" to versionCodeOf(installed),
            "installedSigners" to signerDigests(installed),
        )
    }

    /** Abandons sessions left over from an interrupted update (frees /data space). */
    fun abandonStaleSessions(ctx: Context): Int {
        val installer = ctx.packageManager.packageInstaller
        var n = 0
        for (s in installer.mySessions) {
            try {
                installer.abandonSession(s.sessionId)
                n++
            } catch (_: Exception) {
            }
        }
        return n
    }

    /** Streams the verified APK into a PackageInstaller session and commits it. */
    fun install(ctx: Context, path: String) {
        val file = File(path)
        val installer = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(ctx.packageName)
        params.setSize(file.length())
        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                FileInputStream(file).use { input ->
                    session.openWrite("base.apk", 0, file.length()).use { out ->
                        input.copyTo(out, 1 shl 16)
                        session.fsync(out)
                    }
                }
                // Explicit intent (required for mutable PendingIntent on Android 14).
                val intent = Intent(ctx, UpdateInstallReceiver::class.java)
                    .setAction(ACTION_INSTALL_STATUS)
                    .setPackage(ctx.packageName)
                var piFlags = PendingIntent.FLAG_UPDATE_CURRENT
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) piFlags = piFlags or PendingIntent.FLAG_MUTABLE
                val pi = PendingIntent.getBroadcast(ctx, sessionId, intent, piFlags)
                session.commit(pi.intentSender)
            }
        } catch (e: Exception) {
            try {
                installer.abandonSession(sessionId)
            } catch (_: Exception) {
            }
            throw e
        }
    }
}

/** Receives PackageInstaller status; launches the system confirmation screen when needed. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirm: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_INTENT)
            }
            if (confirm != null) {
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    context.startActivity(confirm)
                } catch (e: Exception) {
                    Updater.statusListener?.invoke(PackageInstaller.STATUS_FAILURE, "confirm: " + e.javaClass.simpleName)
                    return
                }
            }
        }
        Updater.statusListener?.invoke(status, message)
    }
}
