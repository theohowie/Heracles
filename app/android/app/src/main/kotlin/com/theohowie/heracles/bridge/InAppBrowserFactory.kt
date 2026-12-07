package com.theohowie.heracles.bridge

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * App 内置 Chromium 浏览器 PlatformView（2026-12-07）。
 *
 * 复用 Android 系统自带的 Google Chromium WebView 内核，
 * 支持在线网页（http/https）与本地 HTML 文件浏览，提供前进/后退/刷新/地址跳转与加载进度回传。
 */
class InAppBrowserFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val map = args as? Map<String, Any?> ?: emptyMap()
        val url = (map["url"] as? String)?.trim().orEmpty()
        val html = (map["html"] as? String).orEmpty()
        val baseUrl = (map["baseUrl"] as? String)?.trim()
        val dark = map["dark"] == true
        return InAppBrowserPlatformView(
            context = context,
            messenger = messenger,
            viewId = viewId,
            initialUrl = url,
            initialHtml = html,
            initialBaseUrl = baseUrl,
            dark = dark,
        )
    }
}

private class InAppBrowserPlatformView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    initialUrl: String,
    initialHtml: String,
    initialBaseUrl: String?,
    dark: Boolean,
) : PlatformView, MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "heracles/in_app_browser/$viewId")
    private var lastTitle: String = ""
    private var lastProgress: Int = 0
    private var loading: Boolean = false
    private var disposed: Boolean = false

    private val webView: WebView = WebView(context).apply {
        setBackgroundColor(if (dark) Color.parseColor("#0A0A0B") else Color.WHITE)
        @SuppressLint("SetJavaScriptEnabled")
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.databaseEnabled = true
        settings.loadWithOverviewMode = true
        settings.useWideViewPort = true
        settings.builtInZoomControls = true
        settings.displayZoomControls = false
        settings.allowFileAccess = true
        settings.allowContentAccess = true
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
        settings.mediaPlaybackRequiresUserGesture = false

        runCatching {
            val cm = CookieManager.getInstance()
            cm.setAcceptCookie(true)
            cm.setAcceptThirdPartyCookies(this, true)
        }

        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean {
                val scheme = request?.url?.scheme?.lowercase().orEmpty()
                // http / https / file / about / data 全部留在内置浏览器中打开
                return !(scheme == "http" ||
                    scheme == "https" ||
                    scheme == "file" ||
                    scheme == "about" ||
                    scheme == "data")
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                loading = true
                pushState(urlOverride = url)
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                loading = false
                lastProgress = 100
                pushState(urlOverride = url)
            }

            override fun doUpdateVisitedHistory(
                view: WebView?,
                url: String?,
                isReload: Boolean,
            ) {
                super.doUpdateVisitedHistory(view, url, isReload)
                pushState(urlOverride = url)
            }
        }

        webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                super.onProgressChanged(view, newProgress)
                lastProgress = newProgress
                loading = newProgress in 1..99
                pushState()
            }

            override fun onReceivedTitle(view: WebView?, title: String?) {
                super.onReceivedTitle(view, title)
                lastTitle = title?.trim().orEmpty()
                pushState()
            }
        }
    }

    init {
        channel.setMethodCallHandler(this)
        if (initialHtml.isNotEmpty()) {
            webView.loadDataWithBaseURL(
                initialBaseUrl,
                initialHtml,
                "text/html",
                "utf-8",
                null,
            )
        } else if (initialUrl.isNotEmpty()) {
            webView.loadUrl(initialUrl)
        }
    }

    private fun pushState(urlOverride: String? = null) {
        if (disposed) return
        val payload = mapOf(
            "url" to (urlOverride ?: webView.url ?: ""),
            "title" to (webView.title?.trim().takeUnless { it.isNullOrEmpty() } ?: lastTitle),
            "canGoBack" to webView.canGoBack(),
            "canGoForward" to webView.canGoForward(),
            "loading" to loading,
            "progress" to lastProgress,
        )
        mainHandler.post {
            if (!disposed) {
                runCatching { channel.invokeMethod("state", payload) }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadUrl" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                if (url.isNotEmpty()) webView.loadUrl(url)
                result.success(true)
            }
            "loadHtml" -> {
                val html = call.argument<String>("html") ?: ""
                val baseUrl = call.argument<String>("baseUrl")
                webView.loadDataWithBaseURL(baseUrl, html, "text/html", "utf-8", null)
                result.success(true)
            }
            "goBack" -> {
                if (webView.canGoBack()) webView.goBack()
                result.success(true)
            }
            "goForward" -> {
                if (webView.canGoForward()) webView.goForward()
                result.success(true)
            }
            "reload" -> {
                webView.reload()
                result.success(true)
            }
            "stopLoading" -> {
                webView.stopLoading()
                loading = false
                pushState()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun getView(): View = webView

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        webView.stopLoading()
        webView.destroy()
    }
}
