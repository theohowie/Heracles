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
    /** 解析参数并创建 HTML 预览 PlatformView 实例。 */
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val map = args as? Map<String, Any?> ?: emptyMap()
        val html = (map["html"] as? String).orEmpty()
        val baseUrl = (map["baseUrl"] as? String)?.trim()
        val dark = map["dark"] == true
        return HtmlPreviewPlatformView(context, html, baseUrl, dark)
    }
}

/** 基于原生 WebView 承载离线或在线 HTML 预览内容的 PlatformView 封装。 */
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

    /** 返回用于展示预览内容的原生 WebView 实例。 */
    override fun getView(): View = webView

    /** 停止页面加载并销毁 WebView 以释放原生资源。 */
    override fun dispose() {
        webView.stopLoading()
        webView.destroy()
    }
}
