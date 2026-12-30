package com.example.paws_music

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.PictureInPictureParams
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Rational
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

internal object AudioOutputHelper {
    internal const val BT_ESTIMATED_LATENCY_MS = 150
    internal const val MAX_BT_NAME_LENGTH = 64
    private const val API_S = 31
    private const val API_TIRAMISU = 33
    private val NON_ALNUM_REGEX = Regex("[^A-Za-z0-9_-]+")

    data class OutputDeviceSnapshot(
        val type: Int,
        val productName: String?
    )

    fun isBluetoothOutputType(type: Int, sdkInt: Int = Build.VERSION.SDK_INT): Boolean {
        if (type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
        ) {
            return true
        }
        if (sdkInt >= API_S &&
            (type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                type == AudioDeviceInfo.TYPE_BLE_SPEAKER)
        ) {
            return true
        }
        if (sdkInt >= API_TIRAMISU &&
            type == AudioDeviceInfo.TYPE_BLE_BROADCAST
        ) {
            return true
        }
        return false
    }

    fun isWiredOutputType(type: Int): Boolean {
        return type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
            type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
            type == AudioDeviceInfo.TYPE_USB_HEADSET ||
            type == AudioDeviceInfo.TYPE_USB_DEVICE ||
            type == AudioDeviceInfo.TYPE_LINE_ANALOG ||
            type == AudioDeviceInfo.TYPE_LINE_DIGITAL
    }

    fun sanitizeBluetoothName(rawName: String?): String {
        if (rawName.isNullOrBlank()) return "unknown"
        val cleaned = rawName.trim()
            .replace(NON_ALNUM_REGEX, "_")
            .trim('_')
            .take(MAX_BT_NAME_LENGTH)
        return cleaned.ifEmpty { "unknown" }
    }

    fun estimateBluetoothLatencyMs(framesPerBufferRaw: String?, sampleRateRaw: String?): Int {
        val framesPerBuffer = framesPerBufferRaw?.toIntOrNull()
        val sampleRate = sampleRateRaw?.toIntOrNull()
        val bufferLatencyMs = if (framesPerBuffer != null && sampleRate != null && sampleRate > 0) {
            ((framesPerBuffer * 1000L) / sampleRate).toInt().coerceAtLeast(0)
        } else {
            0
        }
        return maxOf(BT_ESTIMATED_LATENCY_MS, bufferLatencyMs)
    }

    fun estimateBluetoothLatencyMs(audioManager: AudioManager): Int =
        estimateBluetoothLatencyMs(
            framesPerBufferRaw = audioManager.getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER),
            sampleRateRaw = audioManager.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)
        )

    fun resolveAudioOutputInfo(
        outputs: List<OutputDeviceSnapshot>,
        sdkInt: Int = Build.VERSION.SDK_INT,
        latencyProvider: () -> Int = { BT_ESTIMATED_LATENCY_MS }
    ): Map<String, Any> {
        val btDevice = outputs.firstOrNull { isBluetoothOutputType(it.type, sdkInt) }
        if (btDevice != null) {
            val sanitizedName = sanitizeBluetoothName(btDevice.productName)
            val latencyMs = latencyProvider()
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
}

internal fun interface EngineServiceReleaser {
    fun release()
}

internal data class EngineServicesBundle(
    val audioEffectsManager: AudioEffectsManager,
    val mediaArtworkReleaser: EngineServiceReleaser,
    val challengeSolverReleaser: EngineServiceReleaser,
    val secureSessionUnregister: EngineServiceReleaser,
    val channelsUnregister: EngineServiceReleaser,
    val mediaScanExecutor: ExecutorService,
    val networkHandoffReleaser: EngineServiceReleaser = EngineServiceReleaser {}
)

internal class PawsEngineServicesLifecycle<E : Any, A : Any>(
    private val createServices: (E) -> EngineServicesBundle
) {
    private var services: EngineServicesBundle? = null
    private var attachedActivity: A? = null

    val isEngineAttached: Boolean
        get() = services != null

    val currentServices: EngineServicesBundle?
        get() = services

    val currentActivity: A?
        get() = attachedActivity

    fun onAttachedToEngine(engineBinding: E): EngineServicesBundle {
        services?.let { return it }
        return createServices(engineBinding).also { services = it }
    }

    fun onAttachedToActivity(activity: A) {
        attachedActivity = activity
    }

    fun onDetachedFromActivityForConfigChanges() {
        attachedActivity = null
    }

    fun onReattachedToActivityForConfigChanges(activity: A) {
        attachedActivity = activity
    }

    fun onDetachedFromActivity() {
        attachedActivity = null
    }

    fun onDetachedFromEngine() {
        attachedActivity = null
        val bundle = services ?: return
        services = null

        runSafely { bundle.networkHandoffReleaser.release() }
        runSafely { bundle.channelsUnregister.release() }
        runSafely { bundle.secureSessionUnregister.release() }
        runSafely { bundle.audioEffectsManager.unregister() }
        runSafely { bundle.audioEffectsManager.release() }
        runSafely { bundle.mediaArtworkReleaser.release() }
        runSafely { bundle.challengeSolverReleaser.release() }
        runSafely { bundle.mediaScanExecutor.shutdownNow() }
    }

    private inline fun runSafely(block: () -> Unit) {
        try {
            block()
        } catch (_: Throwable) {
        }
    }
}

internal inline fun <P : Any> ensureEnginePluginRegistered(
    getExisting: () -> P?,
    createPlugin: () -> P,
    registerPlugin: (P) -> Unit
): P {
    getExisting()?.let { return it }
    val plugin = createPlugin()
    registerPlugin(plugin)
    return plugin
}

/**
 * Engine-scoped FlutterPlugin owning native background-safe services (AudioEffectsManager,
 * MediaArtworkHelper, YouTubeChallengeSolver, SecureSessionStore, MediaStore/content header
 * scanner, and device/audio output info).
 *
 * Because MainActivity extends AudioServiceActivity and reuses a shared cached FlutterEngine
 * while AudioService plays in the background, these resources MUST outlive Activity destruction
 * and are released ONLY in [onDetachedFromEngine] when the FlutterEngine itself is destroyed.
 */
class PawsEngineServicesPlugin : FlutterPlugin, ActivityAware {
    companion object {
        const val DEVICE_INFO_CHANNEL = "com.example.paws_music/device_info"
        const val MEDIA_SCANNER_CHANNEL = "com.example.paws_music/media_scanner"

        fun ensureRegistered(flutterEngine: FlutterEngine): PawsEngineServicesPlugin =
            ensureEnginePluginRegistered(
                getExisting = {
                    flutterEngine.plugins.get(PawsEngineServicesPlugin::class.java)
                        as? PawsEngineServicesPlugin
                },
                createPlugin = { PawsEngineServicesPlugin() },
                registerPlugin = { flutterEngine.plugins.add(it) }
            )
    }

    private val lifecycle = PawsEngineServicesLifecycle<FlutterPlugin.FlutterPluginBinding, Activity>(
        createServices = ::createEngineServices
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        lifecycle.onAttachedToEngine(binding)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        lifecycle.onDetachedFromEngine()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        lifecycle.onAttachedToActivity(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        lifecycle.onDetachedFromActivityForConfigChanges()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        lifecycle.onReattachedToActivityForConfigChanges(binding.activity)
    }

    override fun onDetachedFromActivity() {
        lifecycle.onDetachedFromActivity()
    }

    private fun createEngineServices(
        binding: FlutterPlugin.FlutterPluginBinding
    ): EngineServicesBundle {
        val appContext = binding.applicationContext
        val messenger = binding.binaryMessenger
        val mainHandler = Handler(Looper.getMainLooper())
        val mediaScanExecutor = Executors.newSingleThreadExecutor()

        val secureSessionStore = SecureSessionStore(appContext).also { it.register(messenger) }
        val audioEffectsManager = AudioEffectsManager().also { it.register(messenger) }
        val mediaArtworkHelper = MediaArtworkHelper(appContext).also { it.register(messenger) }
        val youTubeChallengeSolver = YouTubeChallengeSolver(appContext).also {
            it.register(messenger)
        }
        val mediaSessionBridge = PawsMediaSessionBridge(mainHandler).also { it.register(messenger) }
        val networkHandoffMonitor = NetworkHandoffMonitor(appContext, mainHandler).also {
            it.register(messenger)
        }

        val deviceInfoChannel = MethodChannel(messenger, DEVICE_INFO_CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> result.success(getDeviceInfo(appContext))
                    "getAudioOutputInfo" -> result.success(getAudioOutputInfo(appContext))
                    "getMaterialYouSeedColor" -> result.success(getMaterialYouSeedColor(appContext))
                    "isPictureInPictureSupported" -> {
                        result.success(isPictureInPictureSupported(appContext))
                    }
                    "enterPictureInPicture" -> result.success(enterPictureInPicture(appContext))
                    else -> result.notImplemented()
                }
            }
        }

        val mediaScannerChannel = MethodChannel(messenger, MEDIA_SCANNER_CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanDeviceAudio" -> scanDeviceAudio(
                        appContext = appContext,
                        executor = mediaScanExecutor,
                        mainHandler = mainHandler,
                        result = result
                    )
                    "readContentHeader" -> {
                        val uri = call.argument<String>("uri")
                        val maxBytes = call.argument<Int>("maxBytes") ?: 524288
                        readContentHeader(
                            appContext = appContext,
                            executor = mediaScanExecutor,
                            mainHandler = mainHandler,
                            rawUri = uri,
                            requestedMaxBytes = maxBytes,
                            result = result
                        )
                    }
                    "extractAudioMetadata" -> {
                        val path = call.argument<String>("path")
                        extractAudioMetadata(
                            appContext = appContext,
                            executor = mediaScanExecutor,
                            mainHandler = mainHandler,
                            rawPath = path,
                            result = result
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }

        return EngineServicesBundle(
            audioEffectsManager = audioEffectsManager,
            mediaArtworkReleaser = EngineServiceReleaser { mediaArtworkHelper.release() },
            challengeSolverReleaser = EngineServiceReleaser { youTubeChallengeSolver.dispose() },
            secureSessionUnregister = EngineServiceReleaser { secureSessionStore.unregister() },
            channelsUnregister = EngineServiceReleaser {
                mediaSessionBridge.unregister()
                deviceInfoChannel.setMethodCallHandler(null)
                mediaScannerChannel.setMethodCallHandler(null)
            },
            mediaScanExecutor = mediaScanExecutor,
            networkHandoffReleaser = EngineServiceReleaser { networkHandoffMonitor.unregister() }
        )
    }

    private fun hasAudioReadPermission(appContext: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.READ_MEDIA_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun scanDeviceAudio(
        appContext: Context,
        executor: ExecutorService,
        mainHandler: Handler,
        result: MethodChannel.Result
    ) {
        if (!hasAudioReadPermission(appContext)) {
            result.error("PERMISSION_DENIED", "READ_MEDIA_AUDIO permission is required", null)
            return
        }

        if (executor.isShutdown) {
            result.error("SCAN_ERROR", "Media scanner executor unavailable", null)
            return
        }

        try {
            executor.execute {
                try {
                    val tracks = ArrayList<Map<String, Any?>>()
                    val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                    @Suppress("DEPRECATION")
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
                    val includeApi30Columns =
                        MediaStoreTrackHelper.shouldIncludeApi30MediaColumns(Build.VERSION.SDK_INT)
                    if (includeApi30Columns && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        projection.add(MediaStore.Audio.Media.GENRE)
                        projection.add(MediaStore.Audio.AudioColumns.BITRATE)
                    }
                    val includeIsPending =
                        MediaStoreTrackHelper.shouldIncludeIsPendingColumn(Build.VERSION.SDK_INT)
                    if (includeIsPending && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        projection.add(MediaStore.Audio.Media.IS_PENDING)
                    }

                    val selection =
                        "${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.Audio.Media.MIME_TYPE} LIKE 'audio/%'"
                    val sortOrder = "${MediaStore.Audio.Media.TITLE} ASC"

                    appContext.contentResolver.query(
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
                        @Suppress("DEPRECATION")
                        val dataCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
                        val sizeCol = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
                        val trackCol = cursor.getColumnIndex(MediaStore.Audio.Media.TRACK)
                        val yearCol = cursor.getColumnIndex(MediaStore.Audio.Media.YEAR)
                        val dateAddedCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATE_ADDED)
                        val displayNameCol = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                        val mimeCol = cursor.getColumnIndex(MediaStore.Audio.Media.MIME_TYPE)
                        val albumIdCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ID)
                        val genreCol =
                            if (includeApi30Columns && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                cursor.getColumnIndex(MediaStore.Audio.Media.GENRE)
                            } else {
                                -1
                            }
                        val bitrateCol =
                            if (includeApi30Columns && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                cursor.getColumnIndex(MediaStore.Audio.AudioColumns.BITRATE)
                            } else {
                                -1
                            }
                        val isPendingCol =
                            if (includeIsPending && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                cursor.getColumnIndex(MediaStore.Audio.Media.IS_PENDING)
                            } else {
                                -1
                            }

                        while (cursor.moveToNext()) {
                            if (cursor.isNull(idCol)) continue
                            if (isPendingCol >= 0 &&
                                !cursor.isNull(isPendingCol) &&
                                cursor.getInt(isPendingCol) != 0
                            ) {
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
                        result.error(
                            "SCAN_ERROR",
                            e.message ?: "Failed to scan MediaStore audio",
                            null
                        )
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("SCAN_ERROR", "Media scanner executor unavailable", null)
        }
    }

    private fun readContentHeader(
        appContext: Context,
        executor: ExecutorService,
        mainHandler: Handler,
        rawUri: String?,
        requestedMaxBytes: Int,
        result: MethodChannel.Result
    ) {
        if (rawUri.isNullOrBlank() || !rawUri.trim().startsWith("content://", ignoreCase = true)) {
            result.success(null)
            return
        }
        if (executor.isShutdown) {
            result.success(null)
            return
        }
        val maxBytes = requestedMaxBytes.coerceIn(1, 2 * 1024 * 1024)
        try {
            executor.execute {
                val bytes = try {
                    val parsed = Uri.parse(rawUri.trim())
                    appContext.contentResolver.openInputStream(parsed)?.use { input ->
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
        } catch (_: RejectedExecutionException) {
            result.success(null)
        }
    }

    private fun extractAudioMetadata(
        appContext: Context,
        executor: ExecutorService,
        mainHandler: Handler,
        rawPath: String?,
        result: MethodChannel.Result
    ) {
        if (rawPath.isNullOrBlank()) {
            result.success(null)
            return
        }
        if (executor.isShutdown) {
            result.success(null)
            return
        }
        val target = rawPath.trim()
        try {
            executor.execute {
                val retriever = MediaMetadataRetriever()
                val metadata = try {
                    if (target.startsWith("content://", ignoreCase = true)) {
                        retriever.setDataSource(appContext, Uri.parse(target))
                    } else {
                        retriever.setDataSource(target)
                    }
                    val rawTrack =
                        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)
                    val parsedTrack = rawTrack?.substringBefore('/')?.trim()?.toIntOrNull() ?: 0
                    val rawYear = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR)
                        ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DATE)
                    val parsedYear = rawYear?.trim()?.take(4)?.toIntOrNull() ?: 0
                    val duration =
                        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                            ?.toLongOrNull() ?: 0L
                    val bitrate =
                        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)
                            ?.toIntOrNull() ?: 0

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
                    } catch (_: Exception) {
                    }
                }
                mainHandler.post { result.success(metadata) }
            }
        } catch (_: RejectedExecutionException) {
            result.success(null)
        }
    }

    private fun safeGetString(cursor: Cursor, col: Int): String? {
        if (col < 0) return null
        return try {
            if (cursor.isNull(col)) null else cursor.getString(col)
        } catch (_: Exception) {
            null
        }
    }

    private fun safeGetLong(cursor: Cursor, col: Int): Long {
        if (col < 0) return 0L
        return try {
            if (cursor.isNull(col)) 0L else cursor.getLong(col)
        } catch (_: Exception) {
            0L
        }
    }

    private fun safeGetInt(cursor: Cursor, col: Int): Int {
        if (col < 0) return 0
        return try {
            if (cursor.isNull(col)) 0 else cursor.getInt(col)
        } catch (_: Exception) {
            0
        }
    }

    private fun isPictureInPictureSupported(appContext: Context): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            appContext.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun enterPictureInPicture(appContext: Context): Boolean {
        val activity = lifecycle.currentActivity ?: return false
        if (!isPictureInPictureSupported(appContext)) return false
        return try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            activity.enterPictureInPictureMode(params)
        } catch (_: Exception) {
            false
        }
    }

    private fun getMaterialYouSeedColor(appContext: Context): Int? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            MediaStoreTrackHelper.shouldUseMaterialYouSeed(Build.VERSION.SDK_INT)
        ) {
            val context: Context = lifecycle.currentActivity ?: appContext
            return try {
                ContextCompat.getColor(context, android.R.color.system_accent1_500)
            } catch (_: Exception) {
                null
            }
        }
        return null
    }

    private fun getDeviceInfo(appContext: Context): Map<String, Any> {
        val socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MODEL
        } else {
            ""
        }
        val totalRamMb = try {
            val activityManager = appContext.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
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

    private fun getAudioOutputInfo(appContext: Context): Map<String, Any> {
        val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return AudioOutputHelper.resolveAudioOutputInfo(emptyList())

        val outputs = try {
            audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { device ->
                AudioOutputHelper.OutputDeviceSnapshot(
                    type = device.type,
                    productName = device.productName?.toString()
                )
            }
        } catch (_: Exception) {
            emptyList()
        }

        return AudioOutputHelper.resolveAudioOutputInfo(
            outputs = outputs,
            latencyProvider = { AudioOutputHelper.estimateBluetoothLatencyMs(audioManager) }
        )
    }
}
