package com.theohowie.heracles.bridge

import android.animation.ValueAnimator
import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.Drawable
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.StyleSpan
import android.graphics.Typeface

/**
 * **小岛皮肤**（2026-11-26，按用户两轮口述定稿）。
 *
 * 第一版我画了"白底 + 硬彩虹描边"，用户反馈：**「好丑的光效，能不能和输入框的一样，泛光！」**
 * ⇒ 改成和输入框（`app/lib/widgets/input_bar.dart` 的 `kRainbowGlow`）**同一套配方**：
 *
 * 1. 彩虹**线性渐变**（左上→右下，8 色环）；
 * 2. 铺在一个比白卡**外扩 margin** 的圆角矩形上；
 * 3. 做**高斯模糊**（模糊对四边一视同仁 ⇒ 晕带等宽，这正是当初输入框修过的坑）；
 * 4. **呼吸**透明度 0.55↔0.85；
 * 5. 白卡本身只有极淡的一圈灰边，**不再有彩色硬边**。
 *
 * 性能：模糊只在尺寸/圆角变化时**烘焙一次**到 Bitmap（软件 Canvas 上做 BlurMaskFilter），
 * 之后每帧只是 drawBitmap + 改 alpha —— 悬浮在别的 App 上不能每帧重算高斯。
 */
object IslandSkin {

    /** 状态词 → 颜色（用户裁定：前三个彩色，失败红色）。 */
    const val COLOR_RUNNING = 0xFF2B7FFF.toInt() // 正在执行
    const val COLOR_DONE = 0xFF16A34A.toInt() // 已完成
    const val COLOR_UPDATE = 0xFFF59E0B.toInt() // 更新任务
    const val COLOR_FAILED = 0xFFEF4444.toInt() // 执行失败
    const val COLOR_WAIT = 0xFFD97706.toInt() // 等待中 / 需要你确认

    /** 白底上的正文色（深灰，不用纯黑，和 App 正文观感一致）。 */
    const val COLOR_TEXT = 0xFF1F2124.toInt()
    const val COLOR_TEXT_DIM = 0xFF6B7075.toInt()

    /** 与 Flutter `kRainbowGlow` **逐字一致**的色环（输入框同款）。 */
    private val GLOW_COLORS = intArrayOf(
        0xFFFF3B30.toInt(),
        0xFFFF9500.toInt(),
        0xFFFFCC00.toInt(),
        0xFF34C759.toInt(),
        0xFF32ADE6.toInt(),
        0xFF007AFF.toInt(),
        0xFFAF52DE.toInt(),
        0xFFFF2D92.toInt(),
        0xFFFF3B30.toInt(),
    )

    /** 光晕向外扩散的宽度（dp）。视觉上决定"泛"的程度。 */
    const val GLOW_MARGIN_DP = 12

    /** 创建带有弥散彩虹泛光效果的小岛背景 Drawable。 */
    fun glow(marginPx: Float, cornerRadiusPx: Float): GlowBorderDrawable =
        GlowBorderDrawable(marginPx, cornerRadiusPx, GLOW_COLORS)

    /**
     * 给文案着色：每行开头的状态词上色 + 加粗，其余保持正文色。
     *
     * 这样一行里既有"彩色状态"，也有"具体任务"（用户要求后半句跟具体任务）。
     */
    fun colorize(text: String): CharSequence {
        val ss = SpannableString(text)
        val keywords = listOf(
            "执行失败" to COLOR_FAILED,
            "更新任务" to COLOR_UPDATE,
            "已完成" to COLOR_DONE,
            "正在执行" to COLOR_RUNNING,
            "处理中" to COLOR_RUNNING,
            "等待中" to COLOR_WAIT,
            "下一步" to COLOR_TEXT_DIM,
        )
        // 只给每行的前缀着色（避免正文里偶然出现同名词被染色）。
        var lineStart = 0
        while (lineStart < text.length) {
            val lineEnd = text.indexOf('\n', lineStart).let { if (it < 0) text.length else it }
            val line = text.substring(lineStart, lineEnd)
            for ((word, color) in keywords) {
                if (line.startsWith(word)) {
                    ss.setSpan(
                        ForegroundColorSpan(color),
                        lineStart,
                        lineStart + word.length,
                        Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                    )
                    ss.setSpan(
                        StyleSpan(Typeface.BOLD),
                        lineStart,
                        lineStart + word.length,
                        Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                    )
                    break
                }
            }
            lineStart = lineEnd + 1
        }
        return ss
    }

    /** 收起态那颗小圆点的颜色（跟着状态走）。 */
    fun dotColor(text: String): Int = when {
        text.contains("执行失败") -> COLOR_FAILED
        text.contains("等待中") -> COLOR_WAIT
        text.contains("更新任务") -> COLOR_UPDATE
        text.contains("已完成") -> COLOR_DONE
        else -> COLOR_RUNNING
    }
}

/**
 * **白卡 + 弥散彩虹泛光**（与输入框同款配方）。
 *
 * Drawable 的 bounds **包含**泛光区：白卡画在 `bounds` 内缩 [marginPx] 的位置，
 * 泛光由 [marginPx] 宽的模糊彩虹填充。使用方必须给内容加 `marginPx` 的 padding，
 * 否则文字会压到泛光区上。
 */
class GlowBorderDrawable(
    private val marginPx: Float,
    cornerRadiusPx: Float,
    private val colors: IntArray,
) : Drawable() {

    private val whitePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = Color.WHITE
    }
    private val edgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 1.2f
        color = 0x1A1F2124
    }
    private val bitmapPaint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG)
    private var glow: Bitmap? = null
    private val cardRect = RectF()

    /** 白卡圆角（随展开动画变化）。 */
    var cornerRadius: Float = cornerRadiusPx
        set(value) {
            if (field == value) return
            field = value
            glow = null
            invalidateSelf()
        }

    private var breath = 0.75f

    private val animator = ValueAnimator.ofFloat(0.55f, 0.85f).apply {
        duration = 1600
        repeatCount = ValueAnimator.INFINITE
        repeatMode = ValueAnimator.REVERSE
        interpolator = android.view.animation.AccelerateDecelerateInterpolator()
        addUpdateListener {
            breath = it.animatedValue as Float
            invalidateSelf()
        }
    }

    init {
        animator.start()
    }

    /** 停止呼吸透明度动画以释放动画资源。 */
    fun stop() {
        runCatching { animator.cancel() }
    }

    /** 边界尺寸变化时重置已烘焙的泛光位图缓存以便重新生成。 */
    override fun onBoundsChange(bounds: Rect) {
        super.onBoundsChange(bounds)
        glow = null
    }

    /** 按泛光位图、白色卡片和极淡边框的顺序绘制小岛背景。 */
    override fun draw(canvas: Canvas) {
        val b = bounds
        if (b.width() <= 0 || b.height() <= 0) return
        cardRect.set(
            b.left + marginPx,
            b.top + marginPx,
            b.right - marginPx,
            b.bottom - marginPx,
        )
        // 1) 泛光（烘焙好的模糊位图，每帧只改透明度 ⇒ 呼吸）
        val bmp = glow ?: buildGlow(b.width(), b.height()).also { glow = it }
        bitmapPaint.alpha = (255 * breath).toInt()
        canvas.drawBitmap(bmp, null, RectF(b), bitmapPaint)
        // 2) 白卡
        canvas.drawRoundRect(cardRect, cornerRadius, cornerRadius, whitePaint)
        // 3) 极淡边界（不是彩色；只是让白卡在浅色壁纸上仍有轮廓）
        canvas.drawRoundRect(cardRect, cornerRadius, cornerRadius, edgePaint)
    }

    /** 把"彩虹圆角矩形 + 高斯模糊"烘焙进一张 Bitmap。 */
    private fun buildGlow(width: Int, height: Int): Bitmap {
        val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        // ★ 关键（第一版泛光被裁成"硬彩边"的原因）：铺色范围必须**正好是白卡**，
        //   模糊再从卡边向 margin 区域自然衰减；若把铺色矩形外扩、模糊又大，
        //   模糊还没衰减到 0 就撞上 Bitmap 边界 ⇒ 被硬切出一道彩边。
        //   sigma 取 margin 的 0.55：约 2σ ≈ margin，边界处只剩极淡的余晕。
        val card = RectF(
            marginPx,
            marginPx,
            width - marginPx,
            height - marginPx,
        )
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                card.left,
                card.top,
                card.right,
                card.bottom,
                colors,
                null,
                Shader.TileMode.CLAMP,
            )
            style = Paint.Style.FILL
            maskFilter = BlurMaskFilter(marginPx * 0.55f, BlurMaskFilter.Blur.NORMAL)
        }
        c.drawRoundRect(card, cornerRadius, cornerRadius, paint)
        return bmp
    }

    /** 同步更新白卡与边框画笔的透明度并请求重绘。 */
    override fun setAlpha(alpha: Int) {
        whitePaint.alpha = alpha
        edgePaint.alpha = (alpha * 0.1f).toInt()
        invalidateSelf()
    }

    /** 为白卡画笔应用颜色过滤器并触发重绘。 */
    override fun setColorFilter(colorFilter: android.graphics.ColorFilter?) {
        whitePaint.colorFilter = colorFilter
        invalidateSelf()
    }

    /** 返回半透明像素格式以支持外围泛光渐变渲染。 */
    @Deprecated("Deprecated in Java")
    override fun getOpacity(): Int = android.graphics.PixelFormat.TRANSLUCENT
}
