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

    /** 解析初始参数并创建内置浏览器 PlatformView 实例。 */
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

/** 封装内置 WebView 与 MethodChannel 通信逻辑的浏览器 PlatformView。 */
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
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        settings.mediaPlaybackRequiresUserGesture = false

        runCatching {
            val cm = CookieManager.getInstance()
            cm.setAcceptCookie(true)
            cm.setAcceptThirdPartyCookies(this, true)
        }

        webViewClient = object : WebViewClient() {
            /** 拦截非 http、https、about 协议的跳转请求以保障浏览器安全。 */
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean {
                val scheme = request?.url?.scheme?.lowercase().orEmpty()
                // 仅允许 http / https / about 在内置浏览器中打开，禁止远程页面跳转到 file:// 或 data:
                return !(scheme == "http" ||
                    scheme == "https" ||
                    scheme == "about")
            }

            /** 页面开始加载时标记加载状态并同步推送最新浏览器状态。 */
            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                loading = true
                pushState(urlOverride = url)
            }

            /** 页面加载结束时重置进度为完成并推送状态给 Flutter 侧。 */
            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                loading = false
                lastProgress = 100
                pushState(urlOverride = url)
            }

            /** 捕获 HTTP 4xx/5xx 响应错误，供 Agent 通过 console_logs 排查接口问题。 */
            override fun onReceivedHttpError(
                view: WebView?,
                request: WebResourceRequest?,
                errorResponse: android.webkit.WebResourceResponse?,
            ) {
                super.onReceivedHttpError(view, request, errorResponse)
                val code = errorResponse?.statusCode ?: return
                if (code >= 400) {
                    val url = request?.url?.toString().orEmpty()
                    val payload = mapOf(
                        "level" to "network",
                        "message" to "HTTP $code $url",
                    )
                    mainHandler.post {
                        if (!disposed) {
                            runCatching { channel.invokeMethod("console", payload) }
                        }
                    }
                }
            }

            /** 浏览历史更新时同步刷新 URL 与前进后退状态。 */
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
            /** 监听加载进度变化并实时向 Flutter 侧推送状态。 */
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                super.onProgressChanged(view, newProgress)
                lastProgress = newProgress
                loading = newProgress in 1..99
                pushState()
            }

            /** 收到网页标题时更新缓存标题并推送最新浏览器状态。 */
            override fun onReceivedTitle(view: WebView?, title: String?) {
                super.onReceivedTitle(view, title)
                lastTitle = title?.trim().orEmpty()
                pushState()
            }

            /** 捕获 JS console 错误/警告并回传给 Flutter 控制台缓冲供 Agent 自修复。 */
            override fun onConsoleMessage(consoleMessage: android.webkit.ConsoleMessage?): Boolean {
                val cm = consoleMessage ?: return super.onConsoleMessage(consoleMessage)
                val level = cm.messageLevel()?.name?.lowercase() ?: "log"
                if (level == "error" || level == "warning") {
                    val loc = if (cm.lineNumber() > 0) " (line ${cm.lineNumber()})" else ""
                    val payload = mapOf(
                        "level" to level,
                        "message" to "${cm.message()}$loc",
                    )
                    mainHandler.post {
                        if (!disposed) {
                            runCatching { channel.invokeMethod("console", payload) }
                        }
                    }
                }
                return super.onConsoleMessage(consoleMessage)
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

    /** 将当前 URL、标题、导航能力和加载进度通过 MethodChannel 推送至 Flutter。 */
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

    /** 处理来自 Flutter 侧的加载网址、加载 HTML、前进、后退、刷新和停止指令。 */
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
            "evalJs" -> {
                val script = call.argument<String>("script") ?: ""
                if (script.isEmpty()) {
                    result.success("")
                } else {
                    mainHandler.post {
                        if (disposed) {
                            result.success("")
                        } else {
                            runCatching {
                                webView.evaluateJavascript(script) { value ->
                                    result.success(value ?: "")
                                }
                            }.onFailure { e ->
                                result.success("ERR:${e.message}")
                            }
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    /** 返回承载网页浏览的原生 WebView 实例。 */
    override fun getView(): View = webView

    /** 标记已销毁、解绑通道处理器并释放 WebView 资源。 */
    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        webView.stopLoading()
        webView.destroy()
    }
}
