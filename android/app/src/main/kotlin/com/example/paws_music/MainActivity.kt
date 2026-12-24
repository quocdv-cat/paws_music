package com.example.paws_music

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.PictureInPictureParams
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.webkit.CookieManager
import android.webkit.WebStorage
import android.webkit.WebView
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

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

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.example.paws_music/app_updater"
        private const val YTM_AUTH_CHANNEL = "com.example.paws_music/ytm_auth"
        private const val MEDIA_SCANNER_CHANNEL = "com.example.paws_music/media_scanner"
        private const val DEVICE_INFO_CHANNEL = "com.example.paws_music/device_info"
        private const val REQUEST_CODE_YTM_LOGIN = 4091
        private const val BT_ESTIMATED_LATENCY_MS = 150
        private const val MAX_BT_NAME_LENGTH = 64
    }

    private var pendingYtmLoginResult: MethodChannel.Result? = null
    private val mediaScanExecutor = Executors.newSingleThreadExecutor()
    private var audioEffectsManager: AudioEffectsManager? = null
    private var mediaArtworkHelper: MediaArtworkHelper? = null
    private var youTubeChallengeSolver: YouTubeChallengeSolver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        SecureSessionStore(applicationContext).register(flutterEngine)
        audioEffectsManager = AudioEffectsManager().also { it.register(flutterEngine) }
        mediaArtworkHelper = MediaArtworkHelper(applicationContext).also { it.register(flutterEngine) }
        youTubeChallengeSolver = YouTubeChallengeSolver(applicationContext).also {
            it.register(flutterEngine)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_INFO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> result.success(getDeviceInfo())
                    "getAudioOutputInfo" -> result.success(getAudioOutputInfo())
                    "getMaterialYouSeedColor" -> result.success(getMaterialYouSeedColor())
                    "isPictureInPictureSupported" -> result.success(isPictureInPictureSupported())
                    "enterPictureInPicture" -> result.success(enterPictureInPicture())
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_SCANNER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanDeviceAudio" -> scanDeviceAudio(result)
                    "readContentHeader" -> {
                        val uri = call.argument<String>("uri")
                        val maxBytes = call.argument<Int>("maxBytes") ?: 524288
                        readContentHeader(uri, maxBytes, result)
                    }
                    "extractAudioMetadata" -> {
                        val path = call.argument<String>("path")
                        extractAudioMetadata(path, result)
                    }
                    else -> result.notImplemented()
                }
            }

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
                        try {
                            WebStorage.getInstance().deleteAllData()
                        } catch (_: Exception) {
                        }
                        try {
                            val tempWebView = WebView(this)
                            tempWebView.clearCache(true)
                            tempWebView.clearHistory()
                            tempWebView.destroy()
                        } catch (_: Exception) {
                        }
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
            info.signingInfo?.apkContentsSigners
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
            if (!file.exists() || !file.isFile || !file.canRead() || file.length() <= 0L) {
                return mapOf(
                    "isValid" to false,
                    "packageNameMatches" to false,
                    "signatureCompatible" to false,
                    "errorReason" to "APK file is missing, unreadable, or empty"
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

            val apkPkgName = archiveInfo.packageName
            val apkVersionCode = PackageInfoCompat.getLongVersionCode(archiveInfo).toInt()
            val apkVersionName = archiveInfo.versionName ?: ""
            val pkgMatches = apkPkgName == applicationContext.packageName

            val installedInfo = getInstalledPackageInfo(includeSignatures = true)
            val installedDigests = extractSignatureSha256Digests(installedInfo)
            val apkDigests = extractSignatureSha256Digests(archiveInfo)

            val signatureCompatible = installedDigests.isNotEmpty() &&
                apkDigests == installedDigests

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

    private fun hasAudioReadPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_MEDIA_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun scanDeviceAudio(result: MethodChannel.Result) {
        if (!hasAudioReadPermission()) {
            result.error("PERMISSION_DENIED", "READ_MEDIA_AUDIO permission is required", null)
            return
        }

        val mainHandler = Handler(Looper.getMainLooper())
        val appCtx = applicationContext

        mediaScanExecutor.execute {
            try {
                val tracks = ArrayList<Map<String, Any?>>()
                val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                val projection = mutableListOf(
                    MediaStore.Audio.Media._ID,
                    MediaStore.Audio.Media.TITLE,
                    MediaStore.Audio.Media.ARTIST,
                    MediaStore.Audio.Media.ALBUM,
                    MediaStore.Audio.Media.DURATION,
                    MediaStore.Audio.Media.DATA,
                    MediaStore.Audio.Media.SIZE,
                    MediaStore.Audio.Media.TRACK,
                    MediaStore.Audio.Media.YEAR,
                    MediaStore.Audio.Media.DATE_ADDED,
                    MediaStore.Audio.Media.DISPLAY_NAME,
                    MediaStore.Audio.Media.MIME_TYPE,
                    MediaStore.Audio.Media.ALBUM_ID
                )
                val includeApi30Columns = MediaStoreTrackHelper.shouldIncludeApi30MediaColumns(Build.VERSION.SDK_INT)
                if (includeApi30Columns && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    projection.add(MediaStore.Audio.Media.GENRE)
                    projection.add(MediaStore.Audio.AudioColumns.BITRATE)
                }
                val includeIsPending = MediaStoreTrackHelper.shouldIncludeIsPendingColumn(Build.VERSION.SDK_INT)
                if (includeIsPending && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    projection.add(MediaStore.Audio.Media.IS_PENDING)
                }

                val selection =
                    "${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.Audio.Media.MIME_TYPE} LIKE 'audio/%'"
                val sortOrder = "${MediaStore.Audio.Media.TITLE} ASC"

                appCtx.contentResolver.query(
                    collection,
                    projection.toTypedArray(),
                    selection,
                    null,
                    sortOrder
                )?.use { cursor ->
                    val idCol = cursor.getColumnIndex(MediaStore.Audio.Media._ID)
                    if (idCol < 0) return@use
                    val titleCol = cursor.getColumnIndex(MediaStore.Audio.Media.TITLE)
                    val artistCol = cursor.getColumnIndex(MediaStore.Audio.Media.ARTIST)
                    val albumCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM)
                    val durationCol = cursor.getColumnIndex(MediaStore.Audio.Media.DURATION)
                    val dataCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
                    val sizeCol = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
                    val trackCol = cursor.getColumnIndex(MediaStore.Audio.Media.TRACK)
                    val yearCol = cursor.getColumnIndex(MediaStore.Audio.Media.YEAR)
                    val dateAddedCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATE_ADDED)
                    val displayNameCol = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                    val mimeCol = cursor.getColumnIndex(MediaStore.Audio.Media.MIME_TYPE)
                    val albumIdCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ID)
                    val genreCol = if (includeApi30Columns && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        cursor.getColumnIndex(MediaStore.Audio.Media.GENRE)
                    } else {
                        -1
                    }
                    val bitrateCol = if (includeApi30Columns && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        cursor.getColumnIndex(MediaStore.Audio.AudioColumns.BITRATE)
                    } else {
                        -1
                    }
                    val isPendingCol = if (includeIsPending && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        cursor.getColumnIndex(MediaStore.Audio.Media.IS_PENDING)
                    } else {
                        -1
                    }

                    while (cursor.moveToNext()) {
                        if (cursor.isNull(idCol)) continue
                        if (isPendingCol >= 0 && !cursor.isNull(isPendingCol) && cursor.getInt(isPendingCol) != 0) {
                            continue
                        }
                        val id = cursor.getLong(idCol)
                        val contentUri = ContentUris.withAppendedId(collection, id).toString()
                        val dataPath = safeGetString(cursor, dataCol) ?: ""

                        // Skip camera/messenger video clips that MediaStore occasionally tags as audio/mp4
                        if (MediaStoreTrackHelper.shouldSkipPseudoAudioVideoPath(dataPath)) {
                            continue
                        }

                        tracks.add(
                            MediaStoreTrackHelper.buildMediaStoreTrackMap(
                                id = id,
                                contentUri = contentUri,
                                dataPath = dataPath,
                                displayName = safeGetString(cursor, displayNameCol),
                                title = safeGetString(cursor, titleCol),
                                artist = safeGetString(cursor, artistCol),
                                album = safeGetString(cursor, albumCol),
                                genre = safeGetString(cursor, genreCol),
                                durationMs = safeGetLong(cursor, durationCol),
                                sizeBytes = safeGetLong(cursor, sizeCol),
                                trackNumber = safeGetInt(cursor, trackCol),
                                year = safeGetInt(cursor, yearCol),
                                dateAddedSeconds = safeGetLong(cursor, dateAddedCol),
                                bitrateBps = safeGetInt(cursor, bitrateCol),
                                mimeType = safeGetString(cursor, mimeCol),
                                albumId = safeGetLong(cursor, albumIdCol)
                            )
                        )
                    }
                }

                mainHandler.post { result.success(tracks) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("SCAN_ERROR", e.message ?: "Failed to scan MediaStore audio", null)
                }
            }
        }
    }

    private fun readContentHeader(
        rawUri: String?,
        requestedMaxBytes: Int,
        result: MethodChannel.Result
    ) {
        val mainHandler = Handler(Looper.getMainLooper())
        if (rawUri.isNullOrBlank() || !rawUri.trim().startsWith("content://", ignoreCase = true)) {
            result.success(null)
            return
        }
        val maxBytes = requestedMaxBytes.coerceIn(1, 2 * 1024 * 1024)
        val appCtx = applicationContext
        mediaScanExecutor.execute {
            val bytes = try {
                val parsed = Uri.parse(rawUri.trim())
                appCtx.contentResolver.openInputStream(parsed)?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    var remaining = maxBytes
                    while (remaining > 0) {
                        val read = input.read(buf, 0, minOf(buf.size, remaining))
                        if (read <= 0) break
                        out.write(buf, 0, read)
                        remaining -= read
                    }
                    out.toByteArray()
                }
            } catch (_: Exception) {
                null
            }
            mainHandler.post { result.success(bytes) }
        }
    }

    private fun extractAudioMetadata(rawPath: String?, result: MethodChannel.Result) {
        val mainHandler = Handler(Looper.getMainLooper())
        if (rawPath.isNullOrBlank()) {
            result.success(null)
            return
        }
        val target = rawPath.trim()
        val appCtx = applicationContext
        mediaScanExecutor.execute {
            val retriever = MediaMetadataRetriever()
            val metadata = try {
                if (target.startsWith("content://", ignoreCase = true)) {
                    retriever.setDataSource(appCtx, Uri.parse(target))
                } else {
                    retriever.setDataSource(target)
                }
                val rawTrack = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)
                val parsedTrack = rawTrack?.substringBefore('/')?.trim()?.toIntOrNull() ?: 0
                val rawYear = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR)
                    ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DATE)
                val parsedYear = rawYear?.trim()?.take(4)?.toIntOrNull() ?: 0
                val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                val bitrate = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull() ?: 0

                mapOf(
                    "title" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE),
                    "artist" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST),
                    "album" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                    "albumArtist" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST),
                    "genre" to retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_GENRE),
                    "duration" to duration,
                    "track" to parsedTrack,
                    "year" to parsedYear,
                    "bitrate" to bitrate
                )
            } catch (_: Exception) {
                null
            } finally {
                try {
                    retriever.release()
                } catch (_: Exception) {}
            }
            mainHandler.post { result.success(metadata) }
        }
    }

    private fun safeGetString(cursor: android.database.Cursor, col: Int): String? {
        if (col < 0) return null
        return try {
            if (cursor.isNull(col)) null else cursor.getString(col)
        } catch (_: Exception) {
            null
        }
    }

    private fun safeGetLong(cursor: android.database.Cursor, col: Int): Long {
        if (col < 0) return 0L
        return try {
            if (cursor.isNull(col)) 0L else cursor.getLong(col)
        } catch (_: Exception) {
            0L
        }
    }

    private fun safeGetInt(cursor: android.database.Cursor, col: Int): Int {
        if (col < 0) return 0
        return try {
            if (cursor.isNull(col)) 0 else cursor.getInt(col)
        } catch (_: Exception) {
            0
        }
    }

    private fun isPictureInPictureSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun enterPictureInPicture(): Boolean {
        if (!isPictureInPictureSupported()) return false
        return try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: Exception) {
            false
        }
    }

    private fun getMaterialYouSeedColor(): Int? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            MediaStoreTrackHelper.shouldUseMaterialYouSeed(Build.VERSION.SDK_INT)
        ) {
            return try {
                ContextCompat.getColor(this, android.R.color.system_accent1_500)
            } catch (_: Exception) {
                null
            }
        }
        return null
    }

    private fun getDeviceInfo(): Map<String, Any> {
        val socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MODEL
        } else {
            ""
        }
        val totalRamMb = try {
            val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            if (activityManager != null) {
                val memInfo = ActivityManager.MemoryInfo()
                activityManager.getMemoryInfo(memInfo)
                (memInfo.totalMem / (1024L * 1024L)).toInt().coerceAtLeast(0)
            } else {
                0
            }
        } catch (_: Exception) {
            0
        }
        return mapOf(
            "socModel" to socModel,
            "hardware" to (Build.HARDWARE ?: ""),
            "board" to (Build.BOARD ?: ""),
            "sdkInt" to Build.VERSION.SDK_INT,
            "totalRamMb" to totalRamMb,
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "model" to (Build.MODEL ?: "")
        )
    }

    private fun getAudioOutputInfo(): Map<String, Any> {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return mapOf(
                "outputKey" to "speaker",
                "isBluetooth" to false,
                "estimatedLatencyMs" to 0
            )

        val outputs = try {
            audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        } catch (_: Exception) {
            emptyArray()
        }

        val btDevice = outputs.firstOrNull { isBluetoothOutputType(it.type) }
        if (btDevice != null) {
            val sanitizedName = sanitizeBluetoothName(btDevice.productName?.toString())
            val latencyMs = estimateBluetoothLatencyMs(audioManager)
            return mapOf(
                "outputKey" to "bluetooth:$sanitizedName",
                "isBluetooth" to true,
                "estimatedLatencyMs" to latencyMs
            )
        }

        val wiredDevice = outputs.firstOrNull { isWiredOutputType(it.type) }
        if (wiredDevice != null) {
            return mapOf(
                "outputKey" to "wired",
                "isBluetooth" to false,
                "estimatedLatencyMs" to 0
            )
        }

        return mapOf(
            "outputKey" to "speaker",
            "isBluetooth" to false,
            "estimatedLatencyMs" to 0
        )
    }

    private fun isBluetoothOutputType(type: Int): Boolean {
        if (type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
        ) {
            return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            (type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                type == AudioDeviceInfo.TYPE_BLE_SPEAKER)
        ) {
            return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            type == AudioDeviceInfo.TYPE_BLE_BROADCAST
        ) {
            return true
        }
        return false
    }

    private fun isWiredOutputType(type: Int): Boolean {
        return type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
            type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
            type == AudioDeviceInfo.TYPE_USB_HEADSET ||
            type == AudioDeviceInfo.TYPE_USB_DEVICE ||
            type == AudioDeviceInfo.TYPE_LINE_ANALOG ||
            type == AudioDeviceInfo.TYPE_LINE_DIGITAL
    }

    private fun sanitizeBluetoothName(rawName: String?): String {
        if (rawName.isNullOrBlank()) return "unknown"
        val cleaned = rawName.trim()
            .replace(Regex("[^A-Za-z0-9_-]+"), "_")
            .trim('_')
            .take(MAX_BT_NAME_LENGTH)
        return cleaned.ifEmpty { "unknown" }
    }

    private fun estimateBluetoothLatencyMs(audioManager: AudioManager): Int {
        val framesPerBuffer = audioManager
            .getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER)
            ?.toIntOrNull()
        val sampleRate = audioManager
            .getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)
            ?.toIntOrNull()
        val bufferLatencyMs = if (framesPerBuffer != null && sampleRate != null && sampleRate > 0) {
            ((framesPerBuffer * 1000L) / sampleRate).toInt().coerceAtLeast(0)
        } else {
            0
        }
        return maxOf(BT_ESTIMATED_LATENCY_MS, bufferLatencyMs)
    }

    override fun onDestroy() {
        audioEffectsManager?.release()
        audioEffectsManager = null
        mediaArtworkHelper?.release()
        mediaArtworkHelper = null
        youTubeChallengeSolver?.dispose()
        youTubeChallengeSolver = null
        mediaScanExecutor.shutdownNow()
        super.onDestroy()
    }
}
