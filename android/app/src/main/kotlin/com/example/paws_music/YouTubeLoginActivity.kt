package com.example.paws_music

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

class YouTubeLoginActivity : Activity() {
    companion object {
        const val EXTRA_COOKIE = "cookie"
        const val EXTRA_VISITOR_DATA = "visitorData"
        const val EXTRA_DATA_SYNC_ID = "dataSyncId"
        const val EXTRA_AUTH_USER = "authUser"

        private const val TAG = "YouTubeLogin"
        private const val YTM_ORIGIN = "https://music.youtube.com"
        private const val YOUTUBE_ORIGIN = "https://youtube.com"
        private const val LOGIN_URL =
            "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=false&continue=https%3A%2F%2Fmusic.youtube.com%2F&hl=en"
        private val ALLOWED_HOSTS = setOf(
            "google.com",
            "www.google.com",
            "accounts.google.com",
            "gds.google.com",
            "myaccount.google.com",
            "consent.google.com",
            "ogs.google.com",
            "signin.google.com",
            "play.google.com",
            "families.google.com",
            "youtube.com",
            "www.youtube.com",
            "m.youtube.com",
            "music.youtube.com",
            "accounts.youtube.com",
            "consent.youtube.com",
            "gstatic.com",
            "ssl.gstatic.com",
            "accounts.gstatic.com"
        )
        private val GOOGLE_CCTLD_HOST_REGEX =
            Regex("^(accounts|www|consent|myaccount|gds)\\.google\\.([a-z]{2}|co\\.[a-z]{2}|com\\.[a-z]{2})$")
        private val YTM_FALLBACK_REDIRECT_HOSTS = setOf(
            "youtube.com",
            "www.youtube.com",
            "m.youtube.com",
            "myaccount.google.com",
            "accounts.youtube.com"
        )

        internal fun isAllowedLoginHost(host: String?): Boolean {
            val normalized = host?.trim()?.lowercase() ?: return false
            if (normalized.isEmpty()) return false
            return ALLOWED_HOSTS.contains(normalized) ||
                GOOGLE_CCTLD_HOST_REGEX.matches(normalized)
        }

        internal fun mergeCookieHeaders(primary: String?, secondary: String?): String {
            val merged = LinkedHashMap<String, String>()
            fun addPairs(raw: String?, overwrite: Boolean) {
                if (raw.isNullOrBlank()) return
                for (part in raw.split(";")) {
                    val eqIdx = part.indexOf('=')
                    if (eqIdx <= 0) continue
                    val name = part.substring(0, eqIdx).trim()
                    val value = part.substring(eqIdx + 1).trim()
                    if (name.isEmpty() || value.isEmpty()) continue
                    if (overwrite || !merged.containsKey(name)) {
                        merged[name] = value
                    }
                }
            }
            addPairs(primary, overwrite = true)
            addPairs(secondary, overwrite = false)
            return merged.entries.joinToString("; ") { "${it.key}=${it.value}" }
        }

        internal fun hasRequiredAuthCookies(cookieHeader: String?): Boolean {
            if (cookieHeader.isNullOrBlank()) return false
            return cookieHeader.split(";").any { part ->
                val eqIdx = part.indexOf('=')
                if (eqIdx <= 0) return@any false
                val name = part.substring(0, eqIdx).trim()
                val value = part.substring(eqIdx + 1).trim()
                value.isNotEmpty() && (
                    name == "SAPISID" ||
                        name == "__Secure-3PAPISID" ||
                        name == "__Secure-1PAPISID"
                    )
            }
        }

        internal fun normalizeAuthUser(raw: String?): String {
            val trimmed = raw?.trim() ?: ""
            return if (trimmed.isNotEmpty() && trimmed.all { it.isDigit() }) {
                trimmed
            } else {
                "0"
            }
        }
    }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar
    private var completed = false
    private var redirectedToYtm = false
    private val artifactsCleared = AtomicBoolean(false)
    private var backInvokedCallback: OnBackInvokedCallback? = null

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val callback = OnBackInvokedCallback {
                handleBackNavigation()
            }
            backInvokedCallback = callback
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                callback
            )
        }

        val density = resources.displayMetrics.density
        fun dp(value: Int): Int = (value * density).toInt()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#121212"))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        // Top toolbar
        val toolbar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#1E1E1E"))
            setPadding(dp(8), dp(8), dp(12), dp(8))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }

        val closeBtn = Button(this).apply {
            text = "✕"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            textSize = 18f
            minWidth = dp(44)
            minimumWidth = dp(44)
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }

        val titleView = TextView(this).apply {
            text = "Sign in to YouTube Music"
            setTextColor(Color.WHITE)
            textSize = 16f
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(8), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        val doneBtn = Button(this).apply {
            text = "Done"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.parseColor("#D32F2F"))
            textSize = 13f
            setPadding(dp(14), dp(6), dp(14), dp(6))
            setOnClickListener {
                tryCompleteLogin(webView.url, forceToastOnMissing = true)
            }
        }

        toolbar.addView(closeBtn)
        toolbar.addView(titleView)
        toolbar.addView(doneBtn)

        progressBar = ProgressBar(
            this,
            null,
            android.R.attr.progressBarStyleHorizontal
        ).apply {
            max = 100
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(3)
            )
        }

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
        }

        val cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        cookieManager.setAcceptThirdPartyCookies(webView, true)

        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            javaScriptCanOpenWindowsAutomatically = true
            setSupportMultipleWindows(false)
            allowFileAccess = false
            allowContentAccess = false
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            useWideViewPort = true
            loadWithOverviewMode = true
            // Remove WebView marker so Google OAuth accepts the session cleanly
            val ua = userAgentString ?: ""
            userAgentString = ua.replace("; wv", "").replace("Version/4.0 ", "")
        }

        webView.resumeTimers()

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
            }

            override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean {
                if (consoleMessage != null &&
                    consoleMessage.messageLevel() == ConsoleMessage.MessageLevel.ERROR
                ) {
                    val safeMsg = (consoleMessage.message() ?: "")
                        .replace(Regex("https?://[^\\s]+"), "[URL]")
                        .replace(Regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+"), "[EMAIL]")
                    Log.w(TAG, "JS_ERROR line=${consoleMessage.lineNumber()}: $safeMsg")
                }
                return super.onConsoleMessage(consoleMessage)
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                val uri = request?.url ?: return true
                val scheme = uri.scheme?.lowercase() ?: ""
                val host = uri.host ?: ""
                val path = uri.path ?: ""
                val isMain = request.isForMainFrame
                val allowed = scheme == "https" && isAllowedLoginHost(host)
                if (!allowed) {
                    Log.w(TAG, "NAV_BLOCKED scheme=$scheme host=$host path=$path main=$isMain")
                    if (isMain && host.isNotEmpty()) {
                        Toast.makeText(
                            this@YouTubeLoginActivity,
                            "Blocked redirect to $host",
                            Toast.LENGTH_SHORT
                        ).show()
                    }
                    return true
                }
                if (isMain) {
                    Log.w(TAG, "NAV_ALLOWED scheme=$scheme host=$host path=$path main=true")
                }
                return false
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?
            ) {
                super.onReceivedError(view, request, error)
                if (request?.isForMainFrame == true) {
                    val uri = request.url
                    Log.w(
                        TAG,
                        "HTTP_CLIENT_ERR code=${error?.errorCode} host=${uri?.host} path=${uri?.path}"
                    )
                }
            }

            override fun onReceivedHttpError(
                view: WebView?,
                request: WebResourceRequest?,
                errorResponse: WebResourceResponse?
            ) {
                super.onReceivedHttpError(view, request, errorResponse)
                if (request?.isForMainFrame == true) {
                    val uri = request.url
                    Log.w(
                        TAG,
                        "HTTP_STATUS_ERR status=${errorResponse?.statusCode} host=${uri?.host} path=${uri?.path}"
                    )
                }
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                tryCompleteLogin(url, forceToastOnMissing = false)
            }

            override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
                super.doUpdateVisitedHistory(view, url, isReload)
                tryCompleteLogin(url, forceToastOnMissing = false)
            }
        }

        root.addView(toolbar)
        root.addView(progressBar)
        root.addView(webView)
        setContentView(root)

        webView.loadUrl(LOGIN_URL)
    }

    override fun onResume() {
        super.onResume()
        if (::webView.isInitialized) {
            webView.onResume()
            webView.resumeTimers()
        }
    }

    override fun onPause() {
        if (::webView.isInitialized) {
            webView.onPause()
        }
        super.onPause()
    }

    private fun tryCompleteLogin(currentUrl: String?, forceToastOnMissing: Boolean) {
        if (completed) return
        val url = currentUrl ?: ""
        val parsedUri = if (url.isNotEmpty()) Uri.parse(url) else null
        val host = parsedUri?.host?.lowercase() ?: ""
        val onYtm = parsedUri?.scheme?.lowercase() == "https" && host == "music.youtube.com"
        if (!onYtm && !forceToastOnMissing && !YTM_FALLBACK_REDIRECT_HOSTS.contains(host)) {
            return
        }

        val cookieManager = CookieManager.getInstance()
        try {
            cookieManager.flush()
        } catch (_: Exception) {
        }
        val cookie = mergeCookieHeaders(
            cookieManager.getCookie(YTM_ORIGIN),
            cookieManager.getCookie(YOUTUBE_ORIGIN)
        )
        val hasSapisid = hasRequiredAuthCookies(cookie)
        Log.i(TAG, "PAGE host=$host onYtm=$onYtm hasSapisid=$hasSapisid")

        if (hasSapisid && !onYtm) {
            if (forceToastOnMissing && redirectedToYtm) {
                // User tapped Done after fallback redirect; accept valid merged cookies directly.
            } else if (!redirectedToYtm &&
                (YTM_FALLBACK_REDIRECT_HOSTS.contains(host) || forceToastOnMissing)
            ) {
                redirectedToYtm = true
                Log.i(TAG, "Redirecting to YTM origin after auth cookies detected")
                webView.loadUrl(YTM_ORIGIN)
                return
            } else if (!forceToastOnMissing) {
                return
            }
        }

        if (!hasSapisid || (!onYtm && !(forceToastOnMissing && redirectedToYtm))) {
            if (forceToastOnMissing) {
                Toast.makeText(
                    this,
                    "Please finish signing in to YouTube Music first.",
                    Toast.LENGTH_SHORT
                ).show()
            }
            return
        }

        completed = true

        val js = """
            (function() {
              try {
                var ytcfgObj = window.ytcfg;
                var visitorData = ytcfgObj && ytcfgObj.get ? (ytcfgObj.get('VISITOR_DATA') || '') : '';
                var dataSyncId = ytcfgObj && ytcfgObj.get ? (ytcfgObj.get('DATASYNC_ID') || '') : '';
                var rawSessionIndex = ytcfgObj && ytcfgObj.get ? ytcfgObj.get('SESSION_INDEX') : '';
                var authUser = (rawSessionIndex !== null && rawSessionIndex !== undefined) ? String(rawSessionIndex) : '';
                return JSON.stringify({ visitorData: visitorData, dataSyncId: dataSyncId, authUser: authUser });
              } catch (e) {
                return JSON.stringify({ visitorData: '', dataSyncId: '', authUser: '' });
              }
            })();
        """.trimIndent()

        webView.evaluateJavascript(js) { rawResult ->
            var visitorData = ""
            var dataSyncId = ""
            var authUser = "0"
            if (!rawResult.isNullOrBlank() && rawResult != "null") {
                try {
                    val decoded = JSONArray("[$rawResult]").getString(0)
                    val obj = JSONObject(decoded)
                    visitorData = obj.optString("visitorData", "")
                    dataSyncId = obj.optString("dataSyncId", "")
                    authUser = normalizeAuthUser(obj.optString("authUser", ""))
                } catch (_: Exception) {
                }
            }

            val resultIntent = Intent().apply {
                putExtra(EXTRA_COOKIE, cookie)
                putExtra(EXTRA_VISITOR_DATA, visitorData)
                putExtra(EXTRA_DATA_SYNC_ID, dataSyncId)
                putExtra(EXTRA_AUTH_USER, authUser)
            }
            setResult(RESULT_OK, resultIntent)
            clearWebViewArtifacts {
                if (!isFinishing && !isDestroyed) {
                    finish()
                }
            }
        }
    }

    private fun handleBackNavigation() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            setResult(RESULT_CANCELED)
            finish()
        }
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            setResult(RESULT_CANCELED)
            super.onBackPressed()
        }
    }

    private fun clearWebViewArtifacts(onComplete: (() -> Unit)? = null) {
        val mainHandler = Handler(Looper.getMainLooper())
        val callbackInvoked = AtomicBoolean(false)
        val finishCallback = {
            if (callbackInvoked.compareAndSet(false, true) && onComplete != null) {
                mainHandler.post { onComplete() }
            }
        }

        if (!artifactsCleared.compareAndSet(false, true)) {
            finishCallback()
            return
        }

        val timeoutRunnable = Runnable { finishCallback() }
        if (onComplete != null) {
            mainHandler.postDelayed(timeoutRunnable, 1500L)
        }

        try {
            WebStorage.getInstance().deleteAllData()
        } catch (_: Exception) {
        }
        if (::webView.isInitialized) {
            try {
                webView.stopLoading()
                webView.clearCache(true)
                webView.clearHistory()
                webView.clearFormData()
                (webView.parent as? ViewGroup)?.removeView(webView)
                webView.destroy()
            } catch (_: Exception) {
            }
        }
        try {
            val cm = CookieManager.getInstance()
            cm.removeSessionCookies(null)
            cm.removeAllCookies {
                try {
                    cm.flush()
                } catch (_: Exception) {
                }
                mainHandler.removeCallbacks(timeoutRunnable)
                finishCallback()
            }
        } catch (_: Exception) {
            mainHandler.removeCallbacks(timeoutRunnable)
            finishCallback()
        }
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            backInvokedCallback?.let { callback ->
                onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback)
            }
            backInvokedCallback = null
        }
        clearWebViewArtifacts()
        super.onDestroy()
    }
}
