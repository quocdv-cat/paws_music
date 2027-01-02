package com.example.paws_music

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.Settings
import android.webkit.CookieManager
import android.webkit.WebStorage
import android.webkit.WebView
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

internal object MediaStoreTrackHelper {
    private const val ALBUM_ART_URI_PREFIX = "content://media/external/audio/albumart/"
    private const val API_Q = 29
    private const val API_R = 30
    private const val API_S = 31

    fun shouldUseMaterialYouSeed(sdkInt: Int): Boolean = sdkInt >= API_S

    fun shouldIncludeApi30MediaColumns(sdkInt: Int): Boolean = sdkInt >= API_R

    fun shouldIncludeIsPendingColumn(sdkInt: Int): Boolean = sdkInt >= API_Q

    fun buildAlbumArtUri(albumId: Long): String? =
        if (albumId > 0L) "$ALBUM_ART_URI_PREFIX$albumId" else null

    fun shouldSkipPseudoAudioVideoPath(dataPath: String): Boolean {
        val lowerPath = dataPath.lowercase()
        return lowerPath.endsWith(".mp4") &&
            (lowerPath.contains("/movies/") || lowerPath.contains("/dcim/"))
    }

    fun buildMediaStoreTrackMap(
        id: Long,
        contentUri: String,
        dataPath: String?,
        displayName: String?,
        title: String?,
        artist: String?,
        album: String?,
        genre: String?,
        durationMs: Long,
        sizeBytes: Long,
        trackNumber: Int,
        year: Int,
        dateAddedSeconds: Long,
        bitrateBps: Int,
        mimeType: String?,
        albumId: Long
    ): Map<String, Any?> {
        val safeAlbumId = albumId.coerceAtLeast(0L)
        return mapOf(
            "id" to id,
            "contentUri" to contentUri,
            "data" to (dataPath ?: ""),
            "displayName" to (displayName ?: ""),
            "title" to title,
            "artist" to artist,
            "album" to album,
            "genre" to genre,
            "duration" to durationMs.coerceAtLeast(0L),
            "size" to sizeBytes.coerceAtLeast(0L),
            "track" to trackNumber.coerceAtLeast(0),
            "year" to year.coerceAtLeast(0),
            "dateAdded" to dateAddedSeconds.coerceAtLeast(0L),
            "bitrate" to bitrateBps.coerceAtLeast(0),
            "mimeType" to (mimeType ?: ""),
            "albumId" to safeAlbumId,
            "artworkUri" to buildAlbumArtUri(safeAlbumId)
        )
    }
}

internal class YtmAuthChannelState<T> {
    private var pendingLogin: T? = null

    fun hasPendingLogin(): Boolean = pendingLogin != null

    fun startLogin(
        token: T,
        onAlreadyInProgress: () -> Unit,
        launchActivity: () -> Unit,
        onLaunchFailed: (Exception) -> Unit
    ) {
        if (pendingLogin != null) {
            onAlreadyInProgress()
            return
        }
        pendingLogin = token
        try {
            launchActivity()
        } catch (e: Exception) {
            pendingLogin = null
            onLaunchFailed(e)
        }
    }

    fun consumePendingLogin(): T? {
        val pending = pendingLogin
        pendingLogin = null
        return pending
    }

    fun cancelPendingOnDestroy(onCancel: (T) -> Unit) {
        val pending = pendingLogin ?: return
        pendingLogin = null
        try {
            onCancel(pending)
        } catch (_: Exception) {
        }
    }

    fun clearCookiesSafely(
        deleteWebStorage: () -> Unit,
        clearTempWebView: () -> Unit,
        removeAllCookies: (onRemoved: () -> Unit) -> Unit,
        flushCookies: () -> Unit,
        onComplete: (Boolean) -> Unit
    ) {
        try {
            deleteWebStorage()
        } catch (_: Exception) {
        }
        try {
            clearTempWebView()
        } catch (_: Exception) {
        }
        val completed = AtomicBoolean(false)
        fun finish(success: Boolean) {
            if (completed.compareAndSet(false, true)) {
                onComplete(success)
            }
        }
        try {
            removeAllCookies {
                try {
                    flushCookies()
                } catch (_: Exception) {
                }
                finish(true)
            }
        } catch (_: Exception) {
            finish(false)
        }
    }
}

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.example.paws_music/app_updater"
        private const val YTM_AUTH_CHANNEL = "com.example.paws_music/ytm_auth"
        private const val DEEP_LINK_CHANNEL = "com.example.paws_music/deep_link"
        private const val CONNECT_MDNS_CHANNEL = ConnectMdnsBridge.CHANNEL_NAME
        private const val METHOD_GET_INITIAL_LINK = "getInitialLink"
        private const val METHOD_ON_DEEP_LINK = "onDeepLink"
        private const val REQUEST_CODE_YTM_LOGIN = 4091

        private var activeActivityInstance: MainActivity? = null
    }

    private val ytmAuthState = YtmAuthChannelState<MethodChannel.Result>()
    private val deepLinkState = ConnectDeepLinkState()
    private var ytmAuthChannel: MethodChannel? = null
    private var appUpdaterChannel: MethodChannel? = null
    private var deepLinkChannel: MethodChannel? = null
    private var connectMdnsChannel: MethodChannel? = null
    private var connectMdnsBridge: ConnectMdnsBridge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        deepLinkState.onInitialUri(ConnectDeepLinkHelper.extractValidatedConnectUri(intent))
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val validatedUri = ConnectDeepLinkHelper.extractValidatedConnectUri(intent)
        deepLinkState.onNewUri(
            validatedUri = validatedUri,
            isChannelReady = deepLinkChannel != null,
            dispatch = { uri ->
                deepLinkChannel?.invokeMethod(METHOD_ON_DEEP_LINK, uri)
            }
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        activeActivityInstance = this

        // Register engine-scoped audio/artwork/solver/storage/scanner/device services once per
        // shared cached FlutterEngine so Activity teardown never interrupts background playback.
        PawsEngineServicesPlugin.ensureRegistered(flutterEngine)

        deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL)
            .also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        METHOD_GET_INITIAL_LINK -> {
                            result.success(deepLinkState.consumeInitialUri())
                        }
                        else -> result.notImplemented()
                    }
                }
            }

        connectMdnsBridge?.stopDiscovery()
        connectMdnsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CONNECT_MDNS_CHANNEL
        ).also { ch ->
            val bridge = ConnectMdnsBridge(applicationContext, ch)
            connectMdnsBridge = bridge
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    ConnectMdnsBridge.METHOD_START_DISCOVERY -> {
                        val hubHash = call.argument<String>("hubHash")
                            ?: (call.arguments as? String)
                        if (!ConnectMdnsBridge.isValidHubHash(hubHash)) {
                            result.error(
                                "INVALID_HUB_HASH",
                                "Expected 11-char base64url hubHash",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        result.success(bridge.startDiscovery(hubHash))
                    }

                    ConnectMdnsBridge.METHOD_STOP_DISCOVERY -> {
                        bridge.stopDiscovery()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        ytmAuthChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, YTM_AUTH_CHANNEL)
            .also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "startYouTubeLogin" -> {
                            ytmAuthState.startLogin(
                                token = result,
                                onAlreadyInProgress = {
                                    result.error(
                                        "LOGIN_IN_PROGRESS",
                                        "A YouTube Music login flow is already active",
                                        null
                                    )
                                },
                                launchActivity = {
                                    val intent = Intent(this, YouTubeLoginActivity::class.java)
                                    @Suppress("DEPRECATION")
                                    startActivityForResult(intent, REQUEST_CODE_YTM_LOGIN)
                                },
                                onLaunchFailed = { e ->
                                    result.error(
                                        "LOGIN_LAUNCH_FAILED",
                                        e.message ?: "Failed to launch YouTube Music login",
                                        null
                                    )
                                }
                            )
                        }

                        "clearYouTubeCookies" -> {
                            var cookieManager: CookieManager? = null
                            ytmAuthState.clearCookiesSafely(
                                deleteWebStorage = { WebStorage.getInstance().deleteAllData() },
                                clearTempWebView = {
                                    val tempWebView = WebView(this)
                                    tempWebView.clearCache(true)
                                    tempWebView.clearHistory()
                                    tempWebView.destroy()
                                },
                                removeAllCookies = { onRemoved ->
                                    val cm = CookieManager.getInstance()
                                    cookieManager = cm
                                    cm.removeAllCookies { onRemoved() }
                                },
                                flushCookies = { cookieManager?.flush() },
                                onComplete = { cleared -> result.success(cleared) }
                            )
                        }

                        else -> result.notImplemented()
                    }
                }
            }

        appUpdaterChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .also { ch ->
                ch.setMethodCallHandler { call, result ->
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
                                val updatesDirCanonical = File(cacheDir, "updates").canonicalPath
                                val fileCanonical = file.canonicalPath
                                if (!fileCanonical.startsWith(updatesDirCanonical + File.separator)) {
                                    result.error(
                                        "INVALID_PATH",
                                        "APK path is outside trusted update directory",
                                        null
                                    )
                                    return@setMethodCallHandler
                                }
                                if (!file.exists() || !file.isFile || file.length() <= 0L) {
                                    result.error("MISSING_FILE", "APK file does not exist", null)
                                    return@setMethodCallHandler
                                }
                                val canonicalFile = File(fileCanonical)
                                val uri = FileProvider.getUriForFile(
                                    this,
                                    "${applicationContext.packageName}.app_updater.fileprovider",
                                    canonicalFile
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
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CODE_YTM_LOGIN) {
            val pending = ytmAuthState.consumePendingLogin()
            if (pending != null) {
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val cookie = data.getStringExtra(YouTubeLoginActivity.EXTRA_COOKIE) ?: ""
                    val visitorData = data.getStringExtra(YouTubeLoginActivity.EXTRA_VISITOR_DATA) ?: ""
                    val dataSyncId = data.getStringExtra(YouTubeLoginActivity.EXTRA_DATA_SYNC_ID) ?: ""
                    val authUser = YouTubeLoginActivity.normalizeAuthUser(
                        data.getStringExtra(YouTubeLoginActivity.EXTRA_AUTH_USER)
                    )
                    pending.success(
                        mapOf(
                            "cookie" to cookie,
                            "visitorData" to visitorData,
                            "dataSyncId" to dataSyncId,
                            "authUser" to authUser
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
            if (ApkSignatureVerifier.useSigningCertificatesFlag(Build.VERSION.SDK_INT)) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                PackageManager.GET_SIGNATURES
            }
        } else {
            0
        }

        return if (ApkSignatureVerifier.usePackageInfoFlagsApi(Build.VERSION.SDK_INT)) {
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
        val flags = if (ApkSignatureVerifier.useSigningCertificatesFlag(Build.VERSION.SDK_INT)) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

        return if (ApkSignatureVerifier.usePackageInfoFlagsApi(Build.VERSION.SDK_INT)) {
            packageManager.getPackageArchiveInfo(
                apkPath,
                PackageManager.PackageInfoFlags.of(flags.toLong())
            )
        } else {
            packageManager.getPackageArchiveInfo(apkPath, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun toRawSigningInfo(info: PackageInfo): ApkSignatureVerifier.RawSigningInfo {
        return if (ApkSignatureVerifier.useSigningCertificatesFlag(Build.VERSION.SDK_INT)) {
            ApkSignatureVerifier.RawSigningInfo(
                apkContentsSigners = info.signingInfo?.apkContentsSigners?.map { it.toByteArray() },
                signingCertificateHistory = null,
                legacySignatures = null
            )
        } else {
            ApkSignatureVerifier.RawSigningInfo(
                apkContentsSigners = null,
                signingCertificateHistory = null,
                legacySignatures = info.signatures?.map { it.toByteArray() }
            )
        }
    }

    private fun verifyApkInternal(apkPath: String?): Map<String, Any?> =
        ApkSignatureVerifier.verifyApk(
            apkPath = apkPath,
            installedPackageName = applicationContext.packageName,
            sdkInt = Build.VERSION.SDK_INT,
            archiveInfoProvider = { path ->
                getArchivePackageInfo(path)?.let { archiveInfo ->
                    ApkSignatureVerifier.ParsedApkInfo(
                        packageName = archiveInfo.packageName,
                        versionCode = PackageInfoCompat.getLongVersionCode(archiveInfo).toInt(),
                        versionName = archiveInfo.versionName ?: "",
                        signingInfo = toRawSigningInfo(archiveInfo)
                    )
                }
            },
            installedSigningInfoProvider = {
                toRawSigningInfo(getInstalledPackageInfo(includeSignatures = true))
            }
        )

    override fun onDestroy() {
        ytmAuthState.cancelPendingOnDestroy { pending ->
            pending.error(
                "LOGIN_CANCELLED",
                "Activity destroyed before login completed",
                null
            )
        }
        connectMdnsBridge?.stopDiscovery()
        connectMdnsBridge = null
        // Only clear strictly Activity-bound channels if this instance is still active;
        // engine-scoped services live in PawsEngineServicesPlugin until onDetachedFromEngine.
        if (activeActivityInstance === this) {
            ytmAuthChannel?.setMethodCallHandler(null)
            appUpdaterChannel?.setMethodCallHandler(null)
            deepLinkChannel?.setMethodCallHandler(null)
            connectMdnsChannel?.setMethodCallHandler(null)
            activeActivityInstance = null
        }
        ytmAuthChannel = null
        appUpdaterChannel = null
        deepLinkChannel = null
        connectMdnsChannel = null
        super.onDestroy()
    }
}
