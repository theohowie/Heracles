package com.theohowie.heracles.bridge

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.view.View
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * 原生 WebView HTML 预览视图（2026-12-05）。
 *
 * 用于在文件预览页与工作区文件抽屉中直接渲染 `.html` / `.htm` 文件，
 * 无需额外引入外部 Flutter WebView 插件。
 */
class HtmlPreviewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val map = args as? Map<String, Any?> ?: emptyMap()
        val html = (map["html"] as? String).orEmpty()
        val baseUrl = (map["baseUrl"] as? String)?.trim()
        val dark = map["dark"] == true
        return HtmlPreviewPlatformView(context, html, baseUrl, dark)
    }
}

private class HtmlPreviewPlatformView(
    context: Context,
    html: String,
    baseUrl: String?,
    dark: Boolean,
) : PlatformView {

    private val webView: WebView = WebView(context).apply {
        setBackgroundColor(if (dark) Color.parseColor("#0A0A0B") else Color.WHITE)
        @SuppressLint("SetJavaScriptEnabled")
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.loadWithOverviewMode = true
        settings.useWideViewPort = true
        settings.builtInZoomControls = true
        settings.displayZoomControls = false
        settings.allowFileAccess = true
        settings.allowContentAccess = true
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
        webViewClient = WebViewClient()
        loadDataWithBaseURL(baseUrl, html, "text/html", "utf-8", null)
    }

    override fun getView(): View = webView

    override fun dispose() {
        webView.stopLoading()
        webView.destroy()
    }
}
