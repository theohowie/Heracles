package com.theohowie.heracles.bridge

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import java.io.FileOutputStream
import kotlin.coroutines.resume
import kotlin.math.roundToInt

/**
 * 离屏 Chromium HTML → PNG / JPG 渲染器（2026-12-07）。
 *
 * 直接将工作区 HTML 文件渲染为干净的高清 PNG/JPG 图片（不含手机状态栏/系统界面，
 * 非屏幕截图），供 Agent 视觉自检（view_image）以及正文内联展示给用户验收。
 */
object HtmlToImageRenderer {

    private const val MAX_HEIGHT_PX = 4800
    private const val MIN_DIM_PX = 320
    private const val MAX_WIDTH_PX = 2160
    private const val TIMEOUT_MS = 15_000L

    /** 将指定路径的 HTML 文件离屏渲染并保存为 PNG 或 JPG 图片。 */
    suspend fun renderToImage(
        context: Context,
        htmlPath: String,
        outputPath: String,
        widthPx: Int = 1080,
        heightPx: Int = 1920,
        fullPage: Boolean = true,
        delayMs: Long = 600L,
    ): Map<String, Any?> {
        val srcFile = File(htmlPath)
        if (!srcFile.exists() || !srcFile.isFile) {
            return mapOf("ok" to false, "error" to "HTML 文件不存在：$htmlPath")
        }
        val htmlContent = runCatching { srcFile.readText(Charsets.UTF_8) }.getOrElse {
            return mapOf("ok" to false, "error" to "读取 HTML 失败：${it.message}")
        }
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()

        val lowerOut = outputPath.lowercase()
        val isJpeg = lowerOut.endsWith(".jpg") || lowerOut.endsWith(".jpeg")
        val formatLabel = if (isJpeg) "jpg" else "png"
        val targetW = widthPx.coerceIn(MIN_DIM_PX, MAX_WIDTH_PX)
        val initialH = heightPx.coerceIn(MIN_DIM_PX, MAX_HEIGHT_PX)
        val settleDelay = delayMs.coerceIn(150L, 4000L)
        val baseUrl = srcFile.parentFile?.let { "file://${it.absolutePath}/" }

        return suspendCancellableCoroutine { cont ->
            val mainHandler = Handler(Looper.getMainLooper())
            var finished = false
            var webViewRef: WebView? = null

            /** 结束本次渲染流程，销毁临时 WebView 并恢复协程返回结果。 */
            fun finish(payload: Map<String, Any?>) {
                if (finished) return
                finished = true
                mainHandler.post {
                    runCatching {
                        webViewRef?.stopLoading()
                        webViewRef?.destroy()
                    }
                    webViewRef = null
                }
                if (cont.isActive) cont.resume(payload)
            }

            val timeoutRunnable = Runnable {
                finish(mapOf("ok" to false, "error" to "HTML 渲染超时（15 秒）"))
            }
            mainHandler.postDelayed(timeoutRunnable, TIMEOUT_MS)

            cont.invokeOnCancellation {
                mainHandler.removeCallbacks(timeoutRunnable)
                finish(mapOf("ok" to false, "error" to "渲染已取消"))
            }

            mainHandler.post {
                try {
                    runCatching { WebView.enableSlowWholeDocumentDraw() }
                    val wv = WebView(context.applicationContext)
                    webViewRef = wv
                    wv.setBackgroundColor(Color.WHITE)
                    // 离屏绘制必须用软件层，保证无 Window 附着时 Canvas.draw 完整出图
                    wv.setLayerType(View.LAYER_TYPE_SOFTWARE, null)

                    @SuppressLint("SetJavaScriptEnabled")
                    wv.settings.javaScriptEnabled = true
                    wv.settings.domStorageEnabled = true
                    wv.settings.loadWithOverviewMode = true
                    wv.settings.useWideViewPort = true
                    wv.settings.allowFileAccess = true
                    wv.settings.allowContentAccess = true
                    wv.settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE

                    /** 按指定宽高精确测量并布局离屏 WebView。 */
                    fun layoutWebView(w: Int, h: Int) {
                        val wSpec = View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY)
                        val hSpec = View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY)
                        wv.measure(wSpec, hSpec)
                        wv.layout(0, 0, w, h)
                    }

                    layoutWebView(targetW, initialH)

                    /** 将当前已布局的 WebView 内容绘制到位图并写入目标图片文件。 */
                    fun captureNow(finalH: Int) {
                        if (finished) return
                        try {
                            layoutWebView(targetW, finalH)
                            val bmp = Bitmap.createBitmap(targetW, finalH, Bitmap.Config.ARGB_8888)
                            try {
                                val canvas = Canvas(bmp)
                                canvas.drawColor(Color.WHITE)
                                wv.draw(canvas)
                                FileOutputStream(outFile).use { fos ->
                                    val fmt = if (isJpeg) {
                                        Bitmap.CompressFormat.JPEG
                                    } else {
                                        Bitmap.CompressFormat.PNG
                                    }
                                    bmp.compress(fmt, if (isJpeg) 92 else 100, fos)
                                }
                            } finally {
                                bmp.recycle()
                            }
                            mainHandler.removeCallbacks(timeoutRunnable)
                            finish(
                                mapOf(
                                    "ok" to true,
                                    "path" to outFile.absolutePath,
                                    "width" to targetW,
                                    "height" to finalH,
                                    "bytes" to outFile.length(),
                                    "format" to formatLabel,
                                ),
                            )
                        } catch (e: Throwable) {
                            mainHandler.removeCallbacks(timeoutRunnable)
                            finish(mapOf("ok" to false, "error" to "绘制或保存图片失败：${e.message}"))
                        }
                    }

                    var pageLoaded = false
                    wv.webViewClient = object : WebViewClient() {
                        /** 页面加载完成后等待渲染稳定，计算整页高度并触发截图保存。 */
                        override fun onPageFinished(view: WebView?, url: String?) {
                            super.onPageFinished(view, url)
                            if (pageLoaded || finished) return
                            pageLoaded = true
                            mainHandler.postDelayed({
                                if (finished) return@postDelayed
                                if (!fullPage) {
                                    captureNow(initialH)
                                    return@postDelayed
                                }
                                wv.evaluateJavascript(
                                    "(function(){var b=document.body,d=document.documentElement;" +
                                        "return Math.max(b?b.scrollHeight:0,d?d.scrollHeight:0," +
                                        "b?b.offsetHeight:0,d?d.offsetHeight:0);})();",
                                ) { rawJs ->
                                    if (finished) return@evaluateJavascript
                                    val density = context.resources.displayMetrics.density
                                        .coerceAtLeast(1f)
                                    val jsCssH = rawJs?.trim()?.toDoubleOrNull()
                                    val computedH = when {
                                        jsCssH != null && jsCssH > 0 ->
                                            (jsCssH * density).roundToInt()
                                        wv.contentHeight > 0 ->
                                            (wv.contentHeight * density).roundToInt()
                                        else -> initialH
                                    }
                                    val finalH = computedH.coerceIn(MIN_DIM_PX, MAX_HEIGHT_PX)
                                    layoutWebView(targetW, finalH)
                                    mainHandler.postDelayed({ captureNow(finalH) }, 160L)
                                }
                            }, settleDelay)
                        }
                    }

                    wv.loadDataWithBaseURL(baseUrl, htmlContent, "text/html", "utf-8", null)
                } catch (e: Throwable) {
                    mainHandler.removeCallbacks(timeoutRunnable)
                    finish(mapOf("ok" to false, "error" to "初始化离屏渲染器失败：${e.message}"))
                }
            }
        }
    }
}
