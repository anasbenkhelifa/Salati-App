package com.example.adhan_app

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import java.security.MessageDigest

/**
 * Self-update (APK outside a store): whether it is allowed, and whether a
 * downloaded APK can really update this install.
 */
object SelfUpdate {
    private const val TAG = "SelfUpdate"

    fun installerPackage(context: Context): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            context.packageManager.getInstallSourceInfo(context.packageName).installingPackageName
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getInstallerPackageName(context.packageName)
        }
    } catch (e: Exception) {
        null
    }

    private fun declaresPermission(context: Context, permission: String): Boolean = try {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            context.packageManager.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong())
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        }
        info.requestedPermissions?.contains(permission) == true
    } catch (e: Exception) {
        false
    }

    /**
     * Never for store installs (Play forbids self-updating; the store
     * delivers updates) and only when this build declares
     * REQUEST_INSTALL_PACKAGES (Play builds don't).
     */
    fun isSupported(context: Context): Boolean {
        val fromStore = installerPackage(context) in setOf(
            "com.android.vending", "com.google.android.feedback"
        )
        return !fromStore &&
            declaresPermission(context, android.Manifest.permission.REQUEST_INSTALL_PACKAGES)
    }

    /**
     * Checks a downloaded APK BEFORE asking Android to install it:
     * same package, signed with the same key, and a higher version code.
     * Any of those wrong and the system installer fails with a vague
     * "App not installed" / "conflicts with an existing package" — or, for
     * an older version, refuses a downgrade. Returns null when it can
     * install, else a reason code: "unreadable", "package", "signature",
     * "version".
     */
    fun checkDownloadedApk(context: Context, path: String): String? {
        val pm = context.packageManager
        val archive = archiveInfo(pm, path) ?: return "unreadable"
        if (archive.packageName != context.packageName) return "package"
        val installed = installedInfo(context) ?: return null // nothing to compare against
        val newSigners = signerDigests(archive)
        val oldSigners = signerDigests(installed)
        if (newSigners.isEmpty() || newSigners != oldSigners) {
            Log.w(TAG, "Update signed by $newSigners, installed by $oldSigners")
            return "signature"
        }
        if (versionCode(archive) <= versionCode(installed)) {
            Log.w(TAG, "Update ${versionCode(archive)} is not newer than ${versionCode(installed)}")
            return "version"
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun archiveInfo(pm: PackageManager, path: String): PackageInfo? = try {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
        else PackageManager.GET_SIGNATURES
        if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageArchiveInfo(path, PackageManager.PackageInfoFlags.of(flags.toLong()))
        } else {
            pm.getPackageArchiveInfo(path, flags)
        }
    } catch (e: Exception) {
        null
    }

    @Suppress("DEPRECATION")
    private fun installedInfo(context: Context): PackageInfo? = try {
        val pm = context.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
        else PackageManager.GET_SIGNATURES
        if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(flags.toLong()))
        } else {
            pm.getPackageInfo(context.packageName, flags)
        }
    } catch (e: Exception) {
        null
    }

    /** SHA-256 of each signing certificate (current signers). */
    @Suppress("DEPRECATION")
    private fun signerDigests(info: PackageInfo): Set<String> {
        val certs = if (Build.VERSION.SDK_INT >= 28) {
            val si = info.signingInfo ?: return emptySet()
            if (si.hasMultipleSigners()) si.apkContentsSigners else si.signingCertificateHistory
        } else {
            info.signatures
        } ?: return emptySet()
        val md = MessageDigest.getInstance("SHA-256")
        // With rotation, the history ends with the current signer
        val list = if (Build.VERSION.SDK_INT >= 28 && info.signingInfo?.hasMultipleSigners() == false) {
            listOf(certs.last())
        } else {
            certs.toList()
        }
        return list.map { sig -> md.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) } }.toSet()
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
}
