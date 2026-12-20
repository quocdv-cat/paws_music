package com.example.paws_music

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.javascriptengine.IsolateStartupParameters
import androidx.javascriptengine.JavaScriptIsolate
import androidx.javascriptengine.JavaScriptSandbox
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Native Android YouTube JS challenge (`n` and `sig`) solver powered by
 * `androidx.javascriptengine` (isolated V8 WebView sandbox) and bundled `yt-dlp/ejs`.
 *
 * Bundled EJS assets (`android/app/src/main/assets/ejs/`):
 * - Version: `yt-dlp/ejs` `0.9.0`
 * - `yt.solver.core.min.js`:
 *   https://github.com/yt-dlp/ejs/releases/download/0.9.0/yt.solver.core.min.js
 *   License: Unlicense (`SPDX-License-Identifier: Unlicense`)
 * - `yt.solver.lib.min.js`:
 *   https://github.com/yt-dlp/ejs/releases/download/0.9.0/yt.solver.lib.min.js
 *   License: Unlicense (`yt-dlp/ejs`), bundling `astring` 1.9.0 (MIT) and `meriyah` 7.4.2 (ISC).
 */
class YouTubeChallengeSolver(
    context: Context,
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
) : Closeable {

    companion object {
        const val CHANNEL_NAME = "com.example.paws_music/ytm_solver"

        private const val ERROR_UNSUPPORTED = "SOLVER_UNSUPPORTED"
        private const val ERROR_SOLVER = "SOLVER_ERROR"

        private const val IFRAME_API_URL = "https://www.youtube.com/iframe_api"
        private const val PLAYER_JS_URL_TEMPLATE =
            "https://www.youtube.com/s/player/%s/player_ias.vflset/en_US/base.js"
        private const val PLAYER_CACHE_DIR_NAME = "yt-player"

        private const val ASSET_EJS_LIB = "ejs/yt.solver.lib.min.js"
        private const val ASSET_EJS_CORE = "ejs/yt.solver.core.min.js"

        private const val HTTP_CONNECT_TIMEOUT_MS = 15_000
        private const val HTTP_READ_TIMEOUT_MS = 20_000
        private const val HTTP_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        private const val PLAYER_ID_TTL_MS = 60L * 60L * 1000L // 1 hour
        private const val IDLE_CLOSE_TIMEOUT_MS = 60_000L // 60 seconds
        private const val MAX_ISOLATE_HEAP_BYTES = 256L * 1024L * 1024L // 256 MiB

        private const val SANDBOX_CONNECT_TIMEOUT_SEC = 15L
        private const val BOOTSTRAP_EVAL_TIMEOUT_SEC = 15L
        private const val PREPROCESS_EVAL_TIMEOUT_SEC = 30L
        private const val SOLVE_EVAL_TIMEOUT_SEC = 15L

        private val PLAYER_ID_REGEX = Regex("""player\\?/([0-9a-f]{8})(?![0-9a-fA-F])""")
        private val SIGNATURE_TIMESTAMP_REGEX =
            Regex("""\b(?:signatureTimestamp|sts)["']?\s*:\s*(\d+)\b""")

        /**
         * Extracts the lowercase 8-character hex YouTube player ID from `iframe_api` JS.
         * Supports both escaped (`player\/abcd1234`) and unescaped (`player/abcd1234`) forms.
         */
        @JvmStatic
        fun extractPlayerId(iframeApiJs: String): String? {
            if (iframeApiJs.isBlank()) return null
            return PLAYER_ID_REGEX.find(iframeApiJs)?.groupValues?.getOrNull(1)
        }

        /**
         * Extracts the numeric `signatureTimestamp` (`sts`) from YouTube's `base.js`.
         */
        @JvmStatic
        fun extractSignatureTimestamp(baseJs: String): Int? {
            if (baseJs.isBlank()) return null
            val raw = SIGNATURE_TIMESTAMP_REGEX.find(baseJs)?.groupValues?.getOrNull(1)
                ?: return null
            return raw.toIntOrNull()
        }

        /**
         * Extracts a non-null `signatureTimestamp` (`sts`) or throws [IOException] so
         * `preparePlayer` / `solve` fail with `SOLVER_ERROR` instead of returning null `sts`.
         */
        @JvmStatic
        internal fun requireSignatureTimestamp(baseJs: String, playerId: String): Int {
            return extractSignatureTimestamp(baseJs)
                ?: throw IOException("Unable to extract signatureTimestamp from YouTube player $playerId")
        }

        /**
         * Removes cached player JS files in [cacheDir] that do not match [keepPlayerId].
         */
        @JvmStatic
        internal fun pruneOldPlayerCacheFiles(cacheDir: File, keepPlayerId: String) {
            val keepName = "$keepPlayerId.js"
            val entries = cacheDir.listFiles() ?: return
            for (file in entries) {
                if (!file.isFile) continue
                if (file.name != keepName) {
                    file.delete()
                }
            }
        }

        /**
         * Encodes [value] as a safely escaped JavaScript double-quoted string literal.
         */
        @JvmStatic
        internal fun quoteJsString(value: String): String {
            val sb = StringBuilder(value.length + 16)
            sb.append('"')
            for (ch in value) {
                when (ch) {
                    '\\' -> sb.append("\\\\")
                    '"' -> sb.append("\\\"")
                    '\b' -> sb.append("\\b")
                    '\u000C' -> sb.append("\\f")
                    '\n' -> sb.append("\\n")
                    '\r' -> sb.append("\\r")
                    '\t' -> sb.append("\\t")
                    '\u2028' -> sb.append("\\u2028")
                    '\u2029' -> sb.append("\\u2029")
                    else -> {
                        if (ch.code < 0x20) {
                            sb.append(String.format("\\u%04x", ch.code))
                        } else {
                            sb.append(ch)
                        }
                    }
                }
            }
            sb.append('"')
            return sb.toString()
        }

        /**
         * Builds the JSON `requests` array passed into `yt-dlp/ejs` `jsc(...)`.
         */
        @JvmStatic
        internal fun buildRequestsJson(nChallenges: List<String>, sigChallenges: List<String>): String {
            val parts = ArrayList<String>(2)
            if (nChallenges.isNotEmpty()) {
                val items = nChallenges.joinToString(",") { quoteJsString(it) }
                parts.add("""{"type":"n","challenges":[$items]}""")
            }
            if (sigChallenges.isNotEmpty()) {
                val items = sigChallenges.joinToString(",") { quoteJsString(it) }
                parts.add("""{"type":"sig","challenges":[$items]}""")
            }
            return "[${parts.joinToString(",")}]"
        }
    }

    private class SolverUnsupportedException(message: String) : Exception(message)

    private data class PreparedPlayer(
        val playerId: String,
        val signatureTimestamp: Int
    )

    private val appContext: Context = context.applicationContext
    private val executor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "paws-ytm-js-solver").apply { isDaemon = true }
    }

    private var channel: MethodChannel? = null

    @Volatile
    private var disposed: Boolean = false

    // All mutable solver/isolate state below is accessed exclusively on [executor].
    private var sandbox: JavaScriptSandbox? = null
    private var isolate: JavaScriptIsolate? = null
    private var isolateLoadedPlayerId: String? = null
    private var idleCloseTask: ScheduledFuture<*>? = null

    private var cachedEjsLibJs: String? = null
    private var cachedEjsCoreJs: String? = null

    private var cachedPlayerId: String? = null
    private var playerIdFetchedAtMs: Long = 0L

    private var cachedStsPlayerId: String? = null
    private var cachedSts: Int? = null

    private var cachedPreprocessedPlayerId: String? = null
    private var cachedPreprocessedPlayer: String? = null

    fun register(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (disposed) {
                    result.error(ERROR_SOLVER, "Solver has been disposed", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "isSupported" -> handleIsSupported(result)
                    "preparePlayer" -> handlePreparePlayer(result)
                    "solve" -> {
                        val nList = extractStringList(call.argument<Any>("n"))
                        val sigList = extractStringList(call.argument<Any>("sig"))
                        handleSolve(nList, sigList, result)
                    }
                    "reset" -> handleReset(result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun extractStringList(raw: Any?): List<String> {
        val list = raw as? List<*> ?: return emptyList()
        val out = ArrayList<String>(list.size)
        for (item in list) {
            if (item is String && item.isNotEmpty()) {
                out.add(item)
            }
        }
        return out
    }

    private fun handleIsSupported(result: MethodChannel.Result) {
        if (!JavaScriptSandbox.isSupported()) {
            result.success(false)
            return
        }
        submitToWorker(result) {
            cancelIdleTimerOnWorker()
            val supported = try {
                ensureSandboxOnWorker()
                true
            } catch (_: Exception) {
                closeSandboxAndIsolateOnWorker()
                false
            } finally {
                scheduleIdleTimerOnWorker()
            }
            postSuccess(result, supported)
        }
    }

    private fun handlePreparePlayer(result: MethodChannel.Result) {
        submitToWorker(result) {
            cancelIdleTimerOnWorker()
            try {
                val prepared = ensurePlayerPreparedOnWorker()
                postSuccess(
                    result,
                    mapOf(
                        "playerId" to prepared.playerId,
                        "signatureTimestamp" to prepared.signatureTimestamp
                    )
                )
            } catch (e: SolverUnsupportedException) {
                closeSandboxAndIsolateOnWorker()
                postError(result, ERROR_UNSUPPORTED, e.message ?: "JavaScriptSandbox is unsupported")
            } catch (e: Exception) {
                resetIsolateAndPreprocessedOnWorker()
                postError(result, ERROR_SOLVER, e.message ?: "Failed to prepare YouTube player")
            } finally {
                scheduleIdleTimerOnWorker()
            }
        }
    }

    private fun handleSolve(
        nChallenges: List<String>,
        sigChallenges: List<String>,
        result: MethodChannel.Result
    ) {
        submitToWorker(result) {
            cancelIdleTimerOnWorker()
            try {
                val prepared = ensurePlayerPreparedOnWorker()
                val uniqueN = nChallenges.distinct()
                val uniqueSig = sigChallenges.distinct()

                if (uniqueN.isEmpty() && uniqueSig.isEmpty()) {
                    postSuccess(
                        result,
                        mapOf(
                            "n" to emptyMap<String, String>(),
                            "sig" to emptyMap<String, String>(),
                            "signatureTimestamp" to prepared.signatureTimestamp
                        )
                    )
                    return@submitToWorker
                }

                val solved = solveChallengesInIsolateOnWorker(uniqueN, uniqueSig)
                postSuccess(
                    result,
                    mapOf(
                        "n" to solved.first,
                        "sig" to solved.second,
                        "signatureTimestamp" to prepared.signatureTimestamp
                    )
                )
            } catch (e: SolverUnsupportedException) {
                closeSandboxAndIsolateOnWorker()
                postError(result, ERROR_UNSUPPORTED, e.message ?: "JavaScriptSandbox is unsupported")
            } catch (e: Exception) {
                resetIsolateAndPreprocessedOnWorker()
                postError(result, ERROR_SOLVER, e.message ?: "Failed to solve YouTube challenges")
            } finally {
                scheduleIdleTimerOnWorker()
            }
        }
    }

    private fun handleReset(result: MethodChannel.Result) {
        submitToWorker(result) {
            cancelIdleTimerOnWorker()
            resetAllStateOnWorker()
            postSuccess(result, true)
        }
    }

    private fun submitToWorker(result: MethodChannel.Result, block: () -> Unit) {
        if (disposed || executor.isShutdown) {
            postError(result, ERROR_SOLVER, "Solver has been disposed")
            return
        }
        try {
            executor.execute {
                if (disposed) {
                    postError(result, ERROR_SOLVER, "Solver has been disposed")
                    return@execute
                }
                block()
            }
        } catch (_: Exception) {
            postError(result, ERROR_SOLVER, "Solver executor unavailable")
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }

    private fun cancelIdleTimerOnWorker() {
        idleCloseTask?.cancel(false)
        idleCloseTask = null
    }

    private fun scheduleIdleTimerOnWorker() {
        cancelIdleTimerOnWorker()
        if (disposed || executor.isShutdown) return
        if (isolate == null && sandbox == null) return
        idleCloseTask = executor.schedule(
            {
                if (!disposed) {
                    closeSandboxAndIsolateOnWorker()
                }
            },
            IDLE_CLOSE_TIMEOUT_MS,
            TimeUnit.MILLISECONDS
        )
    }

    private fun ensureSandboxOnWorker(): JavaScriptSandbox {
        if (!JavaScriptSandbox.isSupported()) {
            throw SolverUnsupportedException("JavaScriptSandbox is not supported on this device")
        }
        sandbox?.let { existing ->
            if (existing.isFeatureSupported(
                    JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT
                )
            ) {
                return existing
            }
            closeSandboxAndIsolateOnWorker()
        }

        val created = try {
            JavaScriptSandbox.createConnectedInstanceAsync(appContext)
                .get(SANDBOX_CONNECT_TIMEOUT_SEC, TimeUnit.SECONDS)
        } catch (e: Exception) {
            throw SolverUnsupportedException(
                "Failed to connect JavaScriptSandbox: ${e.message ?: e.javaClass.simpleName}"
            )
        }

        if (!created.isFeatureSupported(
                JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT
            )
        ) {
            try {
                created.close()
            } catch (_: Exception) {
            }
            throw SolverUnsupportedException(
                "JavaScriptSandbox lacks JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT"
            )
        }

        sandbox = created
        return created
    }

    private fun ensureIsolateOnWorker(): JavaScriptIsolate {
        isolate?.let { return it }

        val activeSandbox = ensureSandboxOnWorker()
        val params = IsolateStartupParameters()
        if (activeSandbox.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_ISOLATE_MAX_HEAP_SIZE)) {
            params.maxHeapSizeBytes = MAX_ISOLATE_HEAP_BYTES
        }

        val createdIsolate = activeSandbox.createIsolate(params)
        try {
            val libJs = cachedEjsLibJs ?: readAssetText(ASSET_EJS_LIB).also { cachedEjsLibJs = it }
            val coreJs = cachedEjsCoreJs ?: readAssetText(ASSET_EJS_CORE).also { cachedEjsCoreJs = it }

            // 1. Load yt-dlp/ejs 0.9.0 library bundle (defines `var lib = { __esModule: true, lib: { meriyah, astring } }`).
            evalJs(createdIsolate, libJs, BOOTSTRAP_EVAL_TIMEOUT_SEC)

            // 2. Expose `meriyah`, `astring`, `globalThis.require`, and a `structuredClone`
            //    polyfill for bare V8 isolates (meriyah invokes structuredClone on AST nodes).
            evalJs(
                createdIsolate,
                """
                if (typeof globalThis.structuredClone !== "function") {
                  globalThis.structuredClone = function(v) {
                    return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
                  };
                }
                var _ejsLib = (typeof lib !== "undefined" && lib && lib.lib) ? lib.lib : lib;
                if (!_ejsLib || !_ejsLib.meriyah || !_ejsLib.astring) {
                  throw new Error("EJS library bundle missing meriyah/astring exports");
                }
                var meriyah = _ejsLib.meriyah;
                var astring = _ejsLib.astring;
                globalThis.require = function(name) {
                  if (name === "meriyah") return meriyah;
                  if (name === "astring") return astring;
                  throw new Error('Dynamic require of "' + name + '" is not supported');
                };
                """.trimIndent(),
                BOOTSTRAP_EVAL_TIMEOUT_SEC
            )

            // 3. Load yt-dlp/ejs 0.9.0 core solver bundle (defines `var jsc = { __esModule: true, default: solverFn }`).
            evalJs(createdIsolate, coreJs, BOOTSTRAP_EVAL_TIMEOUT_SEC)

            // 4. Normalize `globalThis.jsc` to the callable solver function.
            evalJs(
                createdIsolate,
                """
                globalThis.jsc = (typeof jsc === "function")
                  ? jsc
                  : (jsc && typeof jsc.default === "function" ? jsc.default : null);
                if (typeof globalThis.jsc !== "function") {
                  throw new Error("EJS core bundle did not expose callable jsc function");
                }
                "ok";
                """.trimIndent(),
                BOOTSTRAP_EVAL_TIMEOUT_SEC
            )

            isolate = createdIsolate
            isolateLoadedPlayerId = null
            return createdIsolate
        } catch (e: Exception) {
            try {
                createdIsolate.close()
            } catch (_: Exception) {
            }
            throw e
        }
    }

    private fun ensurePlayerPreparedOnWorker(): PreparedPlayer {
        val activeIsolate = ensureIsolateOnWorker()
        val playerId = resolvePlayerIdOnWorker()

        var baseJsText: String? = null
        val playerFile = ensurePlayerJsFileOnWorker(playerId)

        val cachedStsForPlayer = cachedSts
        val sts: Int = if (cachedStsPlayerId == playerId && cachedStsForPlayer != null) {
            cachedStsForPlayer
        } else {
            val js = baseJsText ?: playerFile.readText(Charsets.UTF_8).also { baseJsText = it }
            requireSignatureTimestamp(js, playerId).also {
                cachedStsPlayerId = playerId
                cachedSts = it
            }
        }

        if (isolateLoadedPlayerId == playerId) {
            return PreparedPlayer(playerId = playerId, signatureTimestamp = sts)
        }

        val cachedPreprocessed =
            if (cachedPreprocessedPlayerId == playerId) cachedPreprocessedPlayer else null
        if (!cachedPreprocessed.isNullOrEmpty()) {
            // Re-hydrate `globalThis.__player` after an idle isolate close without repeating AST parse.
            evalJs(
                activeIsolate,
                "globalThis.__player = ${quoteJsString(cachedPreprocessed)}; \"ok\";",
                BOOTSTRAP_EVAL_TIMEOUT_SEC
            )
            isolateLoadedPlayerId = playerId
            return PreparedPlayer(playerId = playerId, signatureTimestamp = sts)
        }

        val js = baseJsText ?: playerFile.readText(Charsets.UTF_8)
        val preprocessScript = buildString(js.length + 512) {
            append("(() => {")
            append("const res = globalThis.jsc({")
            append("type: \"player\",")
            append("player: ")
            append(quoteJsString(js))
            append(",requests: [],")
            append("output_preprocessed: true")
            append("});")
            append("if (!res || res.type !== \"result\" || typeof res.preprocessed_player !== \"string\" || !res.preprocessed_player) {")
            append("throw new Error(\"EJS failed to preprocess player JS\");")
            append("}")
            append("globalThis.__player = res.preprocessed_player;")
            append("return res.preprocessed_player;")
            append("})()")
        }

        val preprocessed = evalJs(activeIsolate, preprocessScript, PREPROCESS_EVAL_TIMEOUT_SEC)
        if (preprocessed.isBlank()) {
            throw IOException("Preprocessed player JS output was empty")
        }

        cachedPreprocessedPlayerId = playerId
        cachedPreprocessedPlayer = preprocessed
        isolateLoadedPlayerId = playerId

        return PreparedPlayer(playerId = playerId, signatureTimestamp = sts)
    }

    private fun solveChallengesInIsolateOnWorker(
        nChallenges: List<String>,
        sigChallenges: List<String>
    ): Pair<Map<String, String>, Map<String, String>> {
        val activeIsolate = isolate
            ?: throw IllegalStateException("JS isolate is not initialized")

        val requestedTypes = ArrayList<String>(2)
        if (nChallenges.isNotEmpty()) requestedTypes.add("n")
        if (sigChallenges.isNotEmpty()) requestedTypes.add("sig")

        val requestsJson = buildRequestsJson(nChallenges, sigChallenges)
        val script = """
            (() => {
              if (typeof globalThis.__player !== "string" || !globalThis.__player) {
                throw new Error("Preprocessed player is not loaded");
              }
              const res = globalThis.jsc({
                type: "preprocessed",
                preprocessed_player: globalThis.__player,
                requests: $requestsJson
              });
              return JSON.stringify(res);
            })()
        """.trimIndent()

        val rawJson = evalJs(activeIsolate, script, SOLVE_EVAL_TIMEOUT_SEC)
        val root = JSONObject(rawJson)
        if (root.optString("type") != "result") {
            val err = root.optString("error").ifBlank { "Unexpected solver response type" }
            throw IllegalStateException(err)
        }

        val responses = root.optJSONArray("responses")
            ?: throw IllegalStateException("Solver response missing responses array")
        if (responses.length() != requestedTypes.size) {
            throw IllegalStateException(
                "Solver response count mismatch (expected ${requestedTypes.size}, got ${responses.length()})"
            )
        }

        val nResults = LinkedHashMap<String, String>()
        val sigResults = LinkedHashMap<String, String>()

        for (index in requestedTypes.indices) {
            val reqType = requestedTypes[index]
            val item = responses.optJSONObject(index)
                ?: throw IllegalStateException("Missing solver response object for $reqType")
            if (item.optString("type") != "result") {
                val err = item.optString("error").ifBlank { "Failed to solve $reqType challenge" }
                throw IllegalStateException(err)
            }
            val data = item.optJSONObject("data")
                ?: throw IllegalStateException("Missing solved data map for $reqType")
            val targetMap = if (reqType == "n") nResults else sigResults
            val keys = data.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val solvedVal = data.optString(key, "")
                if (solvedVal.isNotEmpty()) {
                    targetMap[key] = solvedVal
                }
            }
        }

        return Pair(nResults, sigResults)
    }

    private fun resolvePlayerIdOnWorker(): String {
        val now = System.currentTimeMillis()
        val cached = cachedPlayerId
        if (!cached.isNullOrEmpty() && (now - playerIdFetchedAtMs) < PLAYER_ID_TTL_MS) {
            return cached
        }

        val iframeJs = fetchUrlText(IFRAME_API_URL)
        val extracted = extractPlayerId(iframeJs)
            ?: throw IOException("Unable to extract YouTube player ID from iframe_api")
        cachedPlayerId = extracted
        playerIdFetchedAtMs = now
        return extracted
    }

    private fun ensurePlayerJsFileOnWorker(playerId: String): File {
        val cacheDir = File(appContext.cacheDir, PLAYER_CACHE_DIR_NAME)
        if (!cacheDir.exists() && !cacheDir.mkdirs()) {
            throw IOException("Unable to create player cache directory")
        }

        val target = File(cacheDir, "$playerId.js")
        if (target.exists() && target.isFile && target.length() > 0L) {
            pruneOldPlayerCacheFiles(cacheDir, playerId)
            return target
        }

        val playerUrl = String.format(PLAYER_JS_URL_TEMPLATE, playerId)
        val playerJs = fetchUrlText(playerUrl)
        if (playerJs.isBlank()) {
            throw IOException("Downloaded empty base.js for player $playerId")
        }

        val tmpFile = File(cacheDir, "$playerId.js.tmp")
        tmpFile.writeText(playerJs, Charsets.UTF_8)
        if (target.exists()) {
            target.delete()
        }
        if (!tmpFile.renameTo(target)) {
            tmpFile.delete()
            target.writeText(playerJs, Charsets.UTF_8)
        }
        pruneOldPlayerCacheFiles(cacheDir, playerId)
        return target
    }

    private fun fetchUrlText(urlString: String): String {
        val connection = (URL(urlString).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = HTTP_CONNECT_TIMEOUT_MS
            readTimeout = HTTP_READ_TIMEOUT_MS
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", HTTP_USER_AGENT)
            setRequestProperty("Accept", "*/*")
        }
        return try {
            val status = connection.responseCode
            if (status !in 200..299) {
                throw IOException("HTTP $status while fetching YouTube solver asset")
            }
            connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            connection.disconnect()
        }
    }

    private fun readAssetText(assetPath: String): String {
        return appContext.assets.open(assetPath).bufferedReader(Charsets.UTF_8).use { it.readText() }
    }

    private fun evalJs(targetIsolate: JavaScriptIsolate, script: String, timeoutSec: Long): String {
        return targetIsolate.evaluateJavaScriptAsync(script).get(timeoutSec, TimeUnit.SECONDS)
    }

    private fun closeIsolateOnWorker() {
        isolateLoadedPlayerId = null
        val current = isolate
        isolate = null
        if (current != null) {
            try {
                current.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun closeSandboxAndIsolateOnWorker() {
        closeIsolateOnWorker()
        val currentSandbox = sandbox
        sandbox = null
        if (currentSandbox != null) {
            try {
                currentSandbox.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun resetIsolateAndPreprocessedOnWorker() {
        closeSandboxAndIsolateOnWorker()
        cachedPreprocessedPlayerId = null
        cachedPreprocessedPlayer = null
    }

    private fun resetAllStateOnWorker() {
        resetIsolateAndPreprocessedOnWorker()
        cachedPlayerId = null
        playerIdFetchedAtMs = 0L
        cachedStsPlayerId = null
        cachedSts = null
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        channel?.setMethodCallHandler(null)
        channel = null
        try {
            executor.execute {
                cancelIdleTimerOnWorker()
                resetAllStateOnWorker()
            }
        } catch (_: Exception) {
        }
        executor.shutdown()
    }

    override fun close() {
        dispose()
    }
}
