package com.example.paws_music

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.example.paws_music/app_updater"
        private const val YTM_AUTH_CHANNEL = "com.example.paws_music/ytm_auth"
        private const val REQUEST_CODE_YTM_LOGIN = 4091
    }

    private var pendingYtmLoginResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, YTM_AUTH_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startYouTubeLogin" -> {
                        if (pendingYtmLoginResult != null) {
                            result.error("LOGIN_IN_PROGRESS", "A YouTube Music login flow is already active", null)
                            return@setMethodCallHandler
                        }
                        pendingYtmLoginResult = result
                        val intent = Intent(this, YouTubeLoginActivity::class.java)
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQUEST_CODE_YTM_LOGIN)
                    }

                    "clearYouTubeCookies" -> {
                        val cm = CookieManager.getInstance()
                        cm.removeAllCookies {
                            cm.flush()
                            result.success(true)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppInfo" -> {
                        try {
                            val pkgInfo = getInstalledPackageInfo(includeSignatures = false)
                            result.success(
                                mapOf(
                                    "packageName" to packageName,
                                    "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                                    "versionCode" to PackageInfoCompat.getLongVersionCode(pkgInfo).toInt()
                                )
                            )
                        } catch (e: Exception) {
                            result.error("APP_INFO_ERROR", e.message, null)
                        }
                    }

                    "canRequestPackageInstalls" -> {
                        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(granted)
                    }

                    "openUnknownSourcesSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                        result.success(true)
                    }

                    "getAvailableStorageBytes" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        try {
                            val target = File(path)
                            val statDir = if (target.exists()) target else target.parentFile ?: filesDir
                            val stat = StatFs(statDir.absolutePath)
                            result.success(stat.availableBytes)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }

                    "verifyApkPackage" -> {
                        val apkPath = call.argument<String>("apkPath")
                        if (apkPath.isNullOrBlank()) {
                            result.success(
                                mapOf(
                                    "isValid" to false,
                                    "packageNameMatches" to false,
                                    "signatureCompatible" to false,
                                    "errorReason" to "Empty APK path"
                                )
                            )
                            return@setMethodCallHandler
                        }
                        result.success(verifyApkInternal(apkPath))
                    }

                    "installApk" -> {
                        val apkPath = call.argument<String>("apkPath")
                        if (apkPath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val file = File(apkPath)
                            if (!file.exists() || file.length() <= 0L) {
                                result.error("MISSING_FILE", "APK file does not exist", null)
                                return@setMethodCallHandler
                            }
                            val uri = FileProvider.getUriForFile(
                                this,
                                "${applicationContext.packageName}.app_updater.fileprovider",
                                file
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CODE_YTM_LOGIN) {
            val pending = pendingYtmLoginResult
            pendingYtmLoginResult = null
            if (pending != null) {
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val cookie = data.getStringExtra(YouTubeLoginActivity.EXTRA_COOKIE) ?: ""
                    val visitorData = data.getStringExtra(YouTubeLoginActivity.EXTRA_VISITOR_DATA) ?: ""
                    val dataSyncId = data.getStringExtra(YouTubeLoginActivity.EXTRA_DATA_SYNC_ID) ?: ""
                    pending.success(
                        mapOf(
                            "cookie" to cookie,
                            "visitorData" to visitorData,
                            "dataSyncId" to dataSyncId
                        )
                    )
                } else {
                    pending.success(null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun getInstalledPackageInfo(includeSignatures: Boolean): PackageInfo {
        val flags = if (includeSignatures) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                PackageManager.GET_SIGNATURES
            }
        } else {
            0
        }

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(flags.toLong())
            )
        } else {
            packageManager.getPackageInfo(packageName, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun getArchivePackageInfo(apkPath: String): PackageInfo? {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageArchiveInfo(
                apkPath,
                PackageManager.PackageInfoFlags.of(flags.toLong())
            )
        } else {
            packageManager.getPackageArchiveInfo(apkPath, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun extractSignatureSha256Digests(info: PackageInfo): Set<String> {
        val signatures: Array<Signature>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo
            if (signingInfo == null) {
                null
            } else if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
        } else {
            info.signatures
        }

        if (signatures.isNullOrEmpty()) return emptySet()

        val md = MessageDigest.getInstance("SHA-256")
        return signatures.map { sig ->
            val digest = md.digest(sig.toByteArray())
            digest.joinToString("") { "%02x".format(it) }
        }.toSet()
    }

    private fun verifyApkInternal(apkPath: String): Map<String, Any?> {
        return try {
            val file = File(apkPath)
            if (!file.exists() || file.length() <= 0L) {
                return mapOf(
                    "isValid" to false,
                    "packageNameMatches" to false,
                    "signatureCompatible" to false,
                    "errorReason" to "APK file is missing or empty"
                )
            }

            val archiveInfo = getArchivePackageInfo(apkPath)
            if (archiveInfo == null) {
                return mapOf(
                    "isValid" to false,
                    "packageNameMatches" to false,
                    "signatureCompatible" to false,
                    "errorReason" to "Unable to parse APK package archive"
                )
            }

            val apkPkgName = archiveInfo.packageName ?: ""
            val apkVersionCode = PackageInfoCompat.getLongVersionCode(archiveInfo).toInt()
            val apkVersionName = archiveInfo.versionName ?: ""
            val pkgMatches = apkPkgName == applicationContext.packageName

            val installedInfo = getInstalledPackageInfo(includeSignatures = true)
            val installedDigests = extractSignatureSha256Digests(installedInfo)
            val apkDigests = extractSignatureSha256Digests(archiveInfo)

            val signatureCompatible = installedDigests.isNotEmpty() &&
                apkDigests.any { installedDigests.contains(it) }

            val isValid = pkgMatches && signatureCompatible && apkVersionCode > 0

            val errorReason = when {
                !pkgMatches -> "Package name mismatch ($apkPkgName != ${applicationContext.packageName})"
                !signatureCompatible -> "APK signing certificate does not match the installed app"
                apkVersionCode <= 0 -> "Invalid APK versionCode ($apkVersionCode)"
                else -> null
            }

            mapOf(
                "isValid" to isValid,
                "packageName" to apkPkgName,
                "versionCode" to apkVersionCode,
                "versionName" to apkVersionName,
                "packageNameMatches" to pkgMatches,
                "signatureCompatible" to signatureCompatible,
                "errorReason" to errorReason
            )
        } catch (e: Exception) {
            mapOf(
                "isValid" to false,
                "packageNameMatches" to false,
                "signatureCompatible" to false,
                "errorReason" to (e.message ?: "APK verification failed")
            )
        }
    }
}
