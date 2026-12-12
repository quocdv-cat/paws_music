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
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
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

        private const val YTM_ORIGIN = "https://music.youtube.com"
        private const val LOGIN_URL =
            "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fmusic.youtube.com%2F&hl=en"
        private val ALLOWED_HOSTS = setOf(
            "accounts.google.com",
            "music.youtube.com",
            "youtube.com",
            "www.youtube.com",
            "m.youtube.com",
            "myaccount.google.com",
            "consent.google.com",
            "consent.youtube.com",
            "accounts.youtube.com"
        )

        internal fun isAllowedLoginHost(host: String?): Boolean {
            val normalized = host?.trim()?.lowercase() ?: return false
            if (normalized.isEmpty()) return false
            return ALLOWED_HOSTS.contains(normalized)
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
    }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar
    private var completed = false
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

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                val uri = request?.url ?: return true
                val scheme = uri.scheme?.lowercase() ?: ""
                // Allow only trusted Google/YouTube HTTPS hosts inside the WebView
                val allowed = scheme == "https" && isAllowedLoginHost(uri.host)
                return !allowed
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

    private fun tryCompleteLogin(currentUrl: String?, forceToastOnMissing: Boolean) {
        if (completed) return
        val url = currentUrl ?: ""
        val parsedUri = if (url.isNotEmpty()) Uri.parse(url) else null
        val onYtm = parsedUri?.scheme?.lowercase() == "https" &&
            parsedUri.host?.lowercase() == "music.youtube.com"
        if (!onYtm && !forceToastOnMissing) return

        val cookieManager = CookieManager.getInstance()
        val cookie = cookieManager.getCookie(YTM_ORIGIN) ?: ""
        val hasSapisid = hasRequiredAuthCookies(cookie)

        if (!hasSapisid || !onYtm) {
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
                return JSON.stringify({ visitorData: visitorData, dataSyncId: dataSyncId });
              } catch (e) {
                return JSON.stringify({ visitorData: '', dataSyncId: '' });
              }
            })();
        """.trimIndent()

        webView.evaluateJavascript(js) { rawResult ->
            var visitorData = ""
            var dataSyncId = ""
            if (!rawResult.isNullOrBlank() && rawResult != "null") {
                try {
                    val decoded = JSONArray("[$rawResult]").getString(0)
                    val obj = JSONObject(decoded)
                    visitorData = obj.optString("visitorData", "")
                    dataSyncId = obj.optString("dataSyncId", "")
                } catch (_: Exception) {
                }
            }

            val resultIntent = Intent().apply {
                putExtra(EXTRA_COOKIE, cookie)
                putExtra(EXTRA_VISITOR_DATA, visitorData)
                putExtra(EXTRA_DATA_SYNC_ID, dataSyncId)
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
