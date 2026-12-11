package com.theohowie.heracles.bridge

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import com.theohowie.heracles.MainActivity

/**
 * **免无障碍的小岛**（2026-11-25，用户裁定「两个都要」）。
 *
 * ## 为什么需要它
 *
 * 原来的小岛是 `TYPE_ACCESSIBILITY_OVERLAY`，**必须靠无障碍服务**才能画出来。
 * 真机实测：`enabled_accessibility_services` 里只有 dsh-go 的服务，Heracles 的没开
 * ⇒ `HeraclesAccessibilityService.instance == null` ⇒ `phone.island.show` 返回 false
 * ⇒ 运行中全程没有小岛，用户无法监控进度。
 *
 * 本类用 `TYPE_APPLICATION_OVERLAY`（悬浮窗）画同一套信息，**不依赖无障碍**，
 * 只需要用户授予「显示在其他应用上层」。
 *
 * ## 与无障碍小岛的关系
 *
 * - 两者**外观与文案一致**（同样是「现在 / 已完成 / 下一步」三行 + 决策卡）；
 * - 路由优先无障碍（它还能读取界面），不可用时自动退回本类 —— 见 [PhoneIsland]；
 * - 决策卡按钮回传同一套 `islandAction{action:"gateDecision"}`，Dart 侧无需区分来源。
 */
object IslandOverlay {

    private val main = Handler(Looper.getMainLooper())

    private var view: View? = null
    private var pill: TextView? = null
    private var status: TextView? = null
    private var gateBox: LinearLayout? = null
    private var expandedBox: View? = null
    private var root: LinearLayout? = null

    private var text: String = "Heracles · 执行中"
    private var expanded = false
    private var sessionId: String = ""
    private var workspacePath: String = ""
    private var gate: Gate? = null

    /** 小岛上展示的待用户确认决策卡数据模型。 */
    private data class Gate(
        val gateId: String,
        val kind: String,
        val title: String,
        val options: List<Map<String, String>>,
    )

    /** 悬浮窗权限是否已授予。 */
    fun canDraw(context: Context): Boolean = Settings.canDrawOverlays(context)

    /** 引导用户去开「显示在其他应用上层」。**不代替用户点同意**。 */
    fun requestPermission(context: Context): Boolean = runCatching {
        context.startActivity(
            Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        true
    }.getOrDefault(false)

    /** 返回当前悬浮窗小岛视图是否正在显示。 */
    fun isVisible(): Boolean = view != null

    /** 检查权限并在桌面悬浮层显示运行状态小岛。 */
    fun show(context: Context, sessionId: String, workspacePath: String, text: String): Boolean {
        if (!canDraw(context)) {
            android.util.Log.i("HeraclesIsland", "overlay.show DENIED canDraw=false")
            return false
        }
        this.sessionId = sessionId
        this.workspacePath = workspacePath
        this.text = text.ifBlank { "Heracles · 执行中" }
        main.post { ensureView(context) }
        android.util.Log.i("HeraclesIsland", "overlay.show queued text=${this.text.take(30)}")
        return true
    }

    /** 更新悬浮窗小岛的展示文案并触发界面重绘。 */
    fun update(text: String): Boolean {
        val ctx = appContext ?: return false
        this.text = text.ifBlank { "Heracles · 执行中" }
        // 排障/验收用：把岛上真实渲染的文案写进 logcat（截图很难抢到某一瞬间）。
        android.util.Log.i("HeraclesIsland", "overlay.update <<${this.text.replace('\n', '｜')}>>")
        main.post {
            ensureView(ctx)
            render()
        }
        return true
    }

    /** 从窗口管理器移除并隐藏悬浮窗小岛。 */
    fun hide(): Boolean {
        main.post { removeView() }
        return true
    }

    /** 在悬浮窗小岛中展示需要用户确认的决策卡及选项列表。 */
    fun showGate(
        context: Context,
        gateId: String,
        kind: String,
        title: String,
        options: List<Map<String, String>>,
    ): Boolean {
        if (!canDraw(context)) return false
        if (options.isEmpty()) return false
        gate = Gate(gateId, kind, title, options)
        main.post {
            ensureView(context)
            expanded = true
            render()
        }
        return true
    }

    /** 清除当前待处理的决策卡并刷新悬浮窗小岛视图。 */
    fun clearGate(): Boolean {
        gate = null
        main.post {
            if (view != null) render()
        }
        return true
    }

    // ------------------------------------------------------------ 视图

    private var appContext: Context? = null

    /** 确保悬浮窗根视图已创建并挂载到 WindowManager，若已存在则直接刷新。 */
    private fun ensureView(context: Context) {
        appContext = context.applicationContext
        if (view != null) {
            render()
            return
        }
        val ctx = appContext ?: return
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return

        val container = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.TRANSPARENT)
            // 泛光区不吃内容：整体内缩同样的 margin。
            val m = dp(ctx, IslandSkin.GLOW_MARGIN_DP)
            setPadding(m, m, m, m)
        }
        // ★ 2026-11-26（用户第二轮反馈「好丑的光效，要泛光」）：白卡 + 弥散彩虹泛光，
        //   与输入框（kRainbowGlow + 高斯模糊 + 呼吸）同一套配方。
        val background = IslandSkin.glow(
            marginPx = dp(ctx, IslandSkin.GLOW_MARGIN_DP).toFloat(),
            cornerRadiusPx = dp(ctx, 19).toFloat(),
        )
        container.background = background

        val pillRow = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(ctx, 14), dp(ctx, 10), dp(ctx, 14), dp(ctx, 10))
            isClickable = true
            setOnClickListener { toggleExpanded(ctx) }
        }
        val dot = TextView(ctx).apply {
            text = "●"
            textSize = 10f
            setTextColor(IslandSkin.COLOR_RUNNING)
            setPadding(0, 0, dp(ctx, 8), 0)
        }
        pill = TextView(ctx).apply {
            textSize = 12f
            // 白底 ⇒ 深色字
            setTextColor(IslandSkin.COLOR_TEXT)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        pillRow.addView(dot)
        pillRow.addView(pill, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        // ★ 2026-11-26：用户明确要求去掉下拉箭头（"很丑"）——这里本来就没有，
        //   保持只显示状态文字；点按整条胶囊即可展开。
        container.addView(pillRow)

        val expandedLayout = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 14), 0, dp(ctx, 14), dp(ctx, 10))
            visibility = View.GONE
        }
        val headerRow = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        headerRow.addView(
            TextView(ctx).apply {
                text = "Heracles"
                textSize = 12f
                setTextColor(IslandSkin.COLOR_TEXT)
                typeface = Typeface.DEFAULT_BOLD
            },
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        headerRow.addView(
            TextView(ctx).apply {
                text = "收起"
                textSize = 11f
                setTextColor(IslandSkin.COLOR_TEXT_DIM)
                setPadding(dp(ctx, 8), dp(ctx, 2), 0, dp(ctx, 2))
                isClickable = true
                setOnClickListener { toggleExpanded(ctx) }
            },
        )
        expandedLayout.addView(headerRow)

        status = TextView(ctx).apply {
            textSize = 12f
            setTextColor(IslandSkin.COLOR_TEXT)
            maxLines = 7
            ellipsize = android.text.TextUtils.TruncateAt.END
            setLineSpacing(dp(ctx, 2).toFloat(), 1f)
            setPadding(0, dp(ctx, 8), 0, dp(ctx, 6))
        }
        expandedLayout.addView(status)

        gateBox = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
        }
        expandedLayout.addView(gateBox)

        expandedLayout.addView(
            TextView(ctx).apply {
                text = "返回 Heracles"
                textSize = 11f
                gravity = Gravity.CENTER
                setTextColor(IslandSkin.COLOR_TEXT_DIM)
                setPadding(0, dp(ctx, 8), 0, 0)
                isClickable = true
                setOnClickListener {
                    runCatching {
                        ctx.startActivity(
                            Intent(ctx, com.theohowie.heracles.MainActivity::class.java).addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP,
                            ),
                        )
                    }
                }
            },
        )
        expandedBox = expandedLayout
        container.addView(expandedLayout)

        val lp = WindowManager.LayoutParams(
            // 宽度含两侧泛光 margin（内容自己再内缩同样的值）。
            dp(ctx, 300) + dp(ctx, IslandSkin.GLOW_MARGIN_DP) * 2,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            // 泛光要露出来，往下挪一点（原来 48dp，减 4dp 让晕带不被状态栏压住）
            y = dp(ctx, 52)
        }

        val added = runCatching { wm.addView(container, lp) }
        if (added.isFailure) {
            // 权限在调用与执行之间被撤销 ⇒ 静默放弃（不崩、不刷屏），但记一条便于排障。
            android.util.Log.i(
                "HeraclesIsland",
                "overlay.addView FAILED ${added.exceptionOrNull()?.message}",
            )
            return
        }
        view = container
        root = container
        android.util.Log.i("HeraclesIsland", "overlay.addView OK, text=${text.take(30)}")
        render()
    }

    /** 切换悬浮窗小岛的展开与收起状态并重绘内容。 */
    private fun toggleExpanded(context: Context) {
        expanded = !expanded
        render()
        if (!expanded && gate == null) {
            // 收起且没有待决策卡 ⇒ 保留胶囊（用户可以随时点开监控）。
        }
    }

    /** 根据当前文案、展开状态与决策卡数据刷新小岛各子视图。 */
    private fun render() {
        val ctx = appContext ?: return
        val firstLine = text.substringBefore('\n').trim()
        val restLines = text.substringAfter('\n', "").trim()
        pill?.text = IslandSkin.colorize(firstLine)
        // ★ 2026-11-25：展开面板**不再重复首行** —— 胶囊已经显示了"现在做什么"，
        //   面板里只需要"已完成 / 下一步"（真机截图里那一行重复很碍眼）。
        status?.text = IslandSkin.colorize(restLines.ifEmpty { firstLine })
        (expandedBox)?.visibility = if (expanded) View.VISIBLE else View.GONE

        val box = gateBox ?: return
        box.removeAllViews()
        val g = gate
        if (g == null) {
            box.visibility = View.GONE
        } else {
            box.visibility = View.VISIBLE
            box.addView(
                TextView(ctx).apply {
                    text = g.title.ifBlank { "需要你确认" }
                    textSize = 12f
                    setTextColor(IslandSkin.COLOR_UPDATE)
                    setPadding(0, dp(ctx, 6), 0, dp(ctx, 6))
                },
            )
            g.options.forEachIndexed { index, option ->
                val label = option["label"].orEmpty().ifBlank { option["value"].orEmpty() }
                if (label.isEmpty()) return@forEachIndexed
                box.addView(
                    TextView(ctx).apply {
                        text = label
                        textSize = 13f
                        gravity = Gravity.CENTER
                        isClickable = true
                        setTextColor(if (index == 0) Color.WHITE else IslandSkin.COLOR_TEXT)
                        background = GradientDrawable().apply {
                            shape = GradientDrawable.RECTANGLE
                            cornerRadius = dp(ctx, 19).toFloat()
                            if (index == 0) {
                                setColor(IslandSkin.COLOR_TEXT)
                            } else {
                                setColor(Color.WHITE)
                                setStroke(dp(ctx, 1), 0xFFD7DAE0.toInt())
                            }
                        }
                        setOnClickListener {
                            MainActivity.dispatchIslandAction(
                                mapOf(
                                    "action" to "gateDecision",
                                    "gateId" to g.gateId,
                                    "value" to option["value"].orEmpty(),
                                    "sessionId" to sessionId,
                                    "workspacePath" to workspacePath,
                                ),
                            )
                            gate = null
                            render()
                        }
                    },
                    LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        dp(ctx, 44),
                    ).apply { if (index > 0) topMargin = dp(ctx, 8) },
                )
            }
        }
    }

    /** 从 WindowManager 摘除悬浮窗视图并清空本地引用。 */
    private fun removeView() {
        val v = view ?: return
        val ctx = appContext
        val wm = ctx?.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
        runCatching { wm?.removeView(v) }
        view = null
        root = null
        pill = null
        status = null
        gateBox = null
        expandedBox = null
        expanded = false
    }

    /** 将 dp 数值按当前屏幕密度换算为像素值。 */
    private fun dp(context: Context, value: Int): Int =
        (value * context.resources.displayMetrics.density).toInt()
}

/**
 * **小岛路由**：优先无障碍（能读界面、有接管按钮），不可用时退回悬浮窗。
 *
 * 存在的意义：真机实测无障碍没开时，`phone.island.*` 会**静默失败**（返回 false），
 * 用户看到的现象就是"运行中却没有小岛"。有了这层兜底，只要给了悬浮窗权限，
 * 岛就一定能画出来。
 */
object PhoneIsland {
    /** 判断无障碍小岛或悬浮窗小岛是否至少有一种可用。 */
    fun available(context: Context): Boolean =
        HeraclesAccessibilityService.isConnected() || IslandOverlay.canDraw(context)

    /** 路由并显示运行小岛，优先使用无障碍服务否则退回悬浮窗。 */
    fun show(context: Context, sessionId: String, workspacePath: String, text: String): Boolean {
        if (HeraclesAccessibilityService.isConnected()) {
            android.util.Log.i("HeraclesIsland", "route=accessibility")
            return HeraclesAccessibilityService.showIsland(sessionId, workspacePath, text)
        }
        android.util.Log.i("HeraclesIsland", "route=overlay (a11y not connected)")
        return IslandOverlay.show(context, sessionId, workspacePath, text)
    }

    /** 路由并更新当前激活通道上的运行小岛文案。 */
    fun update(context: Context, text: String): Boolean {
        if (HeraclesAccessibilityService.isConnected()) {
            return HeraclesAccessibilityService.updateIsland(text)
        }
        return IslandOverlay.update(text)
    }

    /** 同时关闭悬浮窗小岛与无障碍小岛。 */
    fun hide(context: Context): Boolean {
        IslandOverlay.hide()
        return HeraclesAccessibilityService.hideIsland()
    }

    /** 路由并在当前可用的小岛通道上弹出决策卡。 */
    fun showGate(
        context: Context,
        gateId: String,
        kind: String,
        title: String,
        options: List<Map<String, String>>,
    ): Boolean {
        if (HeraclesAccessibilityService.isConnected()) {
            return HeraclesAccessibilityService.showGate(gateId, kind, title, options)
        }
        return IslandOverlay.showGate(context, gateId, kind, title, options)
    }

    /** 同时清除悬浮窗小岛与无障碍小岛上的决策卡。 */
    fun clearGate(context: Context): Boolean {
        IslandOverlay.clearGate()
        return HeraclesAccessibilityService.clearGate()
    }
}
