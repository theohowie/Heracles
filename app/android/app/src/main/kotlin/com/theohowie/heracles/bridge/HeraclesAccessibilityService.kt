package com.theohowie.heracles.bridge

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.animation.ValueAnimator
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.theohowie.heracles.MainActivity
import java.util.Collections
import java.util.IdentityHashMap

/**
 * Heracles 的通用手机界面执行器。
 *
 * 只做 Android 只有无障碍服务才能做的能力：读取活动窗口、执行手势和文本输入、
 * 启动 launcher App，并管理后台期间显示的顶部小岛。Agent 决策与会话落盘仍在 Dart。
 */
class HeraclesAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile private var instance: HeraclesAccessibilityService? = null
        @Volatile private var appInForeground = false
        @Volatile private var islandVisibleRequested = false
        @Volatile private var islandText: String = "Heracles · 执行中"
        @Volatile private var islandSessionId: String = ""
        @Volatile private var islandWorkspacePath: String = ""
        @Volatile internal var lastOpenSessionForTest: String = ""
        private val takeoverGate = AutomationTakeoverGate()

        private const val RESUME_TIMEOUT_MS = 30L * 60L * 1000L

        const val SERVICE_CLASS =
            "com.theohowie.heracles.bridge.HeraclesAccessibilityService"

        /** 检查系统设置中是否已启用本无障碍服务。 */
        fun isEnabled(context: Context): Boolean {
            val raw = runCatching {
                Settings.Secure.getString(
                    context.contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
                )
            }.getOrNull().orEmpty()
            if (raw.isBlank()) return false
            val expectedFull = ComponentName(
                context,
                HeraclesAccessibilityService::class.java,
            ).flattenToString()
            val expectedShort = ComponentName(
                context.packageName,
                ".bridge.HeraclesAccessibilityService",
            ).flattenToString()
            return raw.split(':').any {
                it.equals(expectedFull, true) || it.equals(expectedShort, true)
            }
        }

        /** 检查无障碍服务实例当前是否已连接。 */
        fun isConnected(): Boolean = instance != null

        /** 更新应用前后台状态并同步悬浮小岛显示。 */
        fun setAppInForeground(value: Boolean) {
            appInForeground = value
            instance?.mainHandler?.post { instance?.syncIslandVisibility() }
        }

        /** 绑定会话信息并显示运行状态悬浮小岛。 */
        fun showIsland(
            sessionId: String,
            workspacePath: String,
            text: String,
        ): Boolean {
            val svc = instance ?: return false
            islandSessionId = sessionId
            islandWorkspacePath = workspacePath
            islandText = text.ifBlank { "Heracles · 执行中" }
            takeoverGate.reset()
            islandVisibleRequested = true
            svc.mainHandler.post {
                svc.updateIslandText()
                svc.syncIslandVisibility()
            }
            return true
        }

        /** 更新悬浮小岛当前展示的状态文案。 */
        fun updateIsland(text: String): Boolean {
            val svc = instance ?: return false
            islandText = text.ifBlank { "Heracles · 执行中" }
            svc.mainHandler.post { svc.updateIslandText() }
            return true
        }

        /** 请求隐藏悬浮小岛并同步窗口可见性。 */
        fun hideIsland(): Boolean {
            islandVisibleRequested = false
            instance?.mainHandler?.post { instance?.syncIslandVisibility() }
            return true
        }

        // ★ 2026-11-23（用户裁定）：确认/提问在**小岛上直接完成**。
        //    Dart 经 `phone.island.gate` 推待决策卡；用户点选后走
        //    `notifyDartGateDecision` → `islandAction{action:"gateDecision"}`
        //    → Dart 路由 replyApproval / replyAsk。文案纪律同岛屿状态：
        //    不复述敏感原文（密码/验证码/聊天正文）。
        @Volatile private var islandGate: IslandGate? = null

        /** 在悬浮小岛上展示待决策卡片并强制展开面板。 */
        fun showGate(
            gateId: String,
            kind: String,
            title: String,
            options: List<Map<String, String>>,
        ): Boolean {
            val svc = instance ?: return false
            if (options.isEmpty()) return false
            islandGate = IslandGate(gateId = gateId, kind = kind, title = title, options = options)
            islandVisibleRequested = true
            svc.mainHandler.post {
                svc.renderIslandGate()
                svc.syncIslandVisibility()
            }
            return true
        }

        /** 清除当前待决策卡片并重新同步小岛显示状态。 */
        fun clearGate(): Boolean {
            islandGate = null
            val svc = instance ?: return true
            svc.mainHandler.post {
                svc.renderIslandGate()
                // 卡片清掉后，若不再需要岛屿（App 已在前台且没在跑），顺手收起。
                svc.syncIslandVisibility()
            }
            return true
        }

        /**
         * Phone actions wait here while the user has taken over control.
         * Returns false when the user explicitly exits autonomous control.
         */
        fun awaitAutomationResume(timeoutMs: Long = RESUME_TIMEOUT_MS): Boolean =
            takeoverGate.awaitResume(timeoutMs)

        /** 设置用户接管暂停状态并刷新小岛界面。 */
        fun setTakeoverPaused(paused: Boolean) {
            if (paused) takeoverGate.pause() else takeoverGate.resume()
            instance?.mainHandler?.post { instance?.updateIslandUi() }
        }

        /** 返回当前是否处于用户接管暂停状态。 */
        fun isTakeoverPaused(): Boolean = takeoverGate.isPaused()

        /** 返回用户是否已请求退出自动操控。 */
        fun hasAutomationExited(): Boolean = takeoverGate.hasExited()

        /** 标记退出自动操控并从窗口移除悬浮小岛。 */
        fun requestExitAutomation() {
            takeoverGate.exit()
            islandVisibleRequested = false
            instance?.mainHandler?.post { instance?.removeIsland() }
        }

        /** 重置接管闸门的暂停与退出状态。 */
        fun resetAutomationState() {
            takeoverGate.reset()
        }

        /** 返回无障碍服务、前台应用及悬浮小岛的当前状态快照。 */
        fun status(context: Context): Map<String, Any?> {
            val svc = instance
            return mapOf(
                "ok" to true,
                "serviceEnabled" to isEnabled(context),
                "connected" to (svc != null),
                "foregroundPackage" to (svc?.lastForegroundPackage ?: ""),
                "windowTitle" to (svc?.lastWindowTitle ?: ""),
                "islandVisible" to (svc?.islandView != null),
                "takeoverPaused" to isTakeoverPaused(),
            )
        }

        /** 抓取当前活动应用窗口的无障碍树并序列化为 XML。 */
        fun observe(): Map<String, Any?> {
            val svc = instance ?: return failure(
                "E_PHONE_NO_SERVICE",
                "无障碍服务未启用或未连接。请到 Heracles 的「设备权限」开启无障碍服务。",
            )
            val root = svc.automationRoot() ?: return failure(
                "E_PHONE_NO_WINDOW",
                "当前没有可读取的活动窗口。请先打开目标 App，并保持屏幕解锁。",
            )
            val xml = runCatching { svc.serialize(root) }.getOrElse {
                return failure(
                    "E_PHONE_NO_WINDOW",
                    "读取界面失败：${it.javaClass.simpleName}: ${it.message}",
                )
            }
            val pkg = root.packageName?.toString().orEmpty()
            return mapOf(
                "ok" to true,
                "xml" to xml,
                "package" to pkg,
                "windowTitle" to (svc.lastWindowTitle.ifBlank { pkg }),
                "nodeCount" to svc.lastDumpNodeCount,
                "capturedAt" to System.currentTimeMillis(),
            )
        }

        /** 根据动作类型分发并执行对应的无障碍界面操作。 */
        fun act(action: String, args: Map<String, Any?>): Map<String, Any?> {
            val svc = instance
                ?: return failure("E_PHONE_NO_SERVICE", "无障碍服务未启用或未连接。")
            return when (action.trim().lowercase()) {
                "tap" -> svc.tap(args)
                "long_press" -> svc.longPress(args)
                "type" -> svc.typeText(args)
                "swipe" -> svc.swipe(args)
                "back" -> svc.globalAction(AccessibilityService.GLOBAL_ACTION_BACK, "back")
                "home" -> svc.globalAction(AccessibilityService.GLOBAL_ACTION_HOME, "home")
                "recents" -> svc.globalAction(AccessibilityService.GLOBAL_ACTION_RECENTS, "recents")
                "key" -> svc.keyAction(args)
                else -> failure("E_PHONE_BAD_ARG", "不支持的无障碍动作：$action")
            }
        }

        /** 按包名、组件名或应用名称查找并启动目标应用。 */
        fun launchApp(context: Context, target: String): Map<String, Any?> {
            val q = target.trim()
            if (q.isEmpty()) return failure("E_PHONE_BAD_ARG", "target 不能为空。")
            val pm = context.packageManager
            val base = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val candidates = runCatching {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(base, 0)
            }.getOrElse { emptyList() }
            val exact = candidates.firstOrNull {
                it.activityInfo.packageName.equals(q, true)
            }
            val byActivity = candidates.firstOrNull {
                "${it.activityInfo.packageName}/${it.activityInfo.name}".equals(q, true)
            }
            val byName = candidates.firstOrNull {
                runCatching { it.loadLabel(pm).toString().contains(q, ignoreCase = true) }
                    .getOrDefault(false)
            } ?: candidates.firstOrNull {
                it.activityInfo.packageName.contains(q, ignoreCase = true)
            }
            val hit = exact ?: byActivity ?: byName
                ?: return failure("E_PHONE_APP_NOT_FOUND", "找不到可启动的 App：$q")
            val launch = Intent(base)
                .setClassName(hit.activityInfo.packageName, hit.activityInfo.name)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            return runCatching {
                context.startActivity(launch)
                mapOf(
                    "ok" to true,
                    "package" to hit.activityInfo.packageName,
                    "label" to runCatching { hit.loadLabel(pm).toString() }
                        .getOrDefault(hit.activityInfo.packageName),
                    "activity" to hit.activityInfo.name,
                )
            }.getOrElse {
                failure(
                    "E_PHONE_ACTION_FAILED",
                    "启动 App 失败：${it.javaClass.simpleName}: ${it.message}",
                )
            }
        }

        /** 构造统一格式的失败响应映射。 */
        private fun failure(code: String, message: String): Map<String, Any?> =
            mapOf("ok" to false, "code" to code, "error" to message)
    }

    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var windowManager: WindowManager? = null
    private var islandView: View? = null
    private var islandCollapsed: View? = null
    private var islandExpandedContent: View? = null
    private var islandPillLabel: TextView? = null
    private var islandStatusLabel: TextView? = null
    private var islandTakeoverButton: TextView? = null
    private var islandCollapsedDot: TextView? = null
    private var islandDot: TextView? = null
    private var islandBackground: GlowBorderDrawable? = null
    private var islandLayoutParams: WindowManager.LayoutParams? = null
    private var islandAnimator: ValueAnimator? = null
    private var islandCollapsedWidth = 0
    private var islandCollapsedHeight = 0
    private var islandExpandedWidth = 0
    private var islandExpandedHeight = 0
    private var islandExpanded = false
    private var islandGateContainer: LinearLayout? = null
    private var lastForegroundPackage: String = ""
    private var lastWindowTitle: String = ""
    private var lastDumpNodeCount: Int = 0

    /** 服务连接成功时保存单例、获取窗口管理器并同步小岛显示。 */
    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        syncIslandVisibility()
    }

    /** 监听无障碍事件并记录非系统界面的前台包名。 */
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString().orEmpty()
        if (pkg.isNotEmpty() && !isSystemSurfacePackage(pkg)) {
            lastForegroundPackage = pkg
        }
        // 不从事件正文提取标题：事件 text 可能包含密码、验证码或聊天正文。
        // 状态接口只需要可核对的前台包名，敏感内容不得进入小岛/日志/工具结果。
        if (pkg.isNotEmpty() && !isSystemSurfacePackage(pkg)) {
            lastWindowTitle = pkg
        }
    }

    /** 无障碍服务被系统中断时的空实现回调。 */
    override fun onInterrupt() {}

    /** 服务销毁时清空单例引用并移除悬浮小岛。 */
    override fun onDestroy() {
        instance = null
        removeIsland()
        super.onDestroy()
    }

    /** 将 dp 数值按当前屏幕密度换算为像素值。 */
    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()

    /** 根据可见请求和待决策卡状态添加或移除悬浮小岛。 */
    private fun syncIslandVisibility() {
        // ★ 2026-11-25（用户裁定）：**运行期间小岛恒显示**，不再因为 App 在前台就收起。
        //   用户原话：「运行的时候岛屿没了，用户怎么监控做到哪了？」
        //   旧逻辑 `(!appInForeground || paused || gatePending)` 的后果是：用户盯着
        //   Heracles 界面看的时候岛永远不在，等于没有监控入口。
        val gatePending = islandGate != null
        if (islandVisibleRequested || gatePending) {
            addIslandIfNeeded()
        } else {
            removeIsland()
        }
    }

    /** 创建悬浮小岛视图层级并添加到无障碍悬浮窗中。 */
    private fun addIslandIfNeeded() {
        if (islandView != null) {
            updateIslandText()
            return
        }
        val wm = windowManager ?: return
        val context = this
        val availableWidth = resources.displayMetrics.widthPixels - dp(24)
        // ★ 2026-11-26：泛光要比白卡外扩一圈，所以窗口尺寸里含 glowMargin；
        //   内容整体加同宽 padding，避免文字压到光晕上。
        val glowMargin = dp(IslandSkin.GLOW_MARGIN_DP)
        // ★ 2026-11-26（用户第一条反馈）：收起态是用户最常看到的一行，
        //   加宽到 268dp 让「正在执行：点击 xxx」能完整显示（原 224dp 会截断目标名）。
        islandCollapsedWidth =
            minOf(dp(268), availableWidth - glowMargin * 2).coerceAtLeast(dp(180)) + glowMargin * 2
        islandCollapsedHeight = dp(38) + glowMargin * 2
        islandExpandedWidth =
            minOf(dp(320), availableWidth - glowMargin * 2).coerceAtLeast(dp(240)) + glowMargin * 2
        // 白底 + 弥散彩虹泛光（与输入框同款）
        val background = IslandSkin.glow(
            marginPx = glowMargin.toFloat(),
            cornerRadiusPx = dp(19).toFloat(),
        )
        val root = FrameLayout(context).apply {
            this.background = background
            setPadding(glowMargin, glowMargin, glowMargin, glowMargin)
            clipToOutline = false
            contentDescription = islandText
        }

        val collapsed = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), 0, dp(14), 0)
            isClickable = true
        }
        val dot = TextView(context).apply {
            text = "●"
            setTextColor(IslandSkin.COLOR_RUNNING)
            textSize = 10f
            setPadding(0, 0, dp(7), 0)
        }
        val pillLabel = TextView(context).apply {
            text = islandText
            // 白底 ⇒ 深色字
            setTextColor(IslandSkin.COLOR_TEXT)
            textSize = 12f
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setTypeface(android.graphics.Typeface.create("sans-serif-medium", 0))
        }
        // ★ 2026-11-26：用户明确要求去掉那个下拉箭头（"很丑"）。
        collapsed.addView(dot)
        collapsed.addView(
            pillLabel,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        installTap(collapsed) { setIslandExpanded(true) }

        // 收起态与展开态共用同一个悬浮表面；动画只改变窗口尺寸、圆角和内容
        // 透明度，视觉上是一块胶囊连续长成圆角控制卡。
        val expanded = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(17), dp(14), dp(17), dp(13))
            alpha = 0f
            translationY = dp(7).toFloat()
            visibility = View.GONE
        }
        val header = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val headerDot = TextView(context).apply {
            text = "●"
            setTextColor(IslandSkin.COLOR_RUNNING)
            textSize = 10f
            setPadding(0, 0, dp(8), 0)
        }
        val headerTitle = TextView(context).apply {
            text = "Heracles"
            setTextColor(IslandSkin.COLOR_TEXT)
            textSize = 13f
            setTypeface(android.graphics.Typeface.create("sans-serif-medium", 0))
        }
        val collapse = TextView(context).apply {
            text = "收起"
            setTextColor(IslandSkin.COLOR_TEXT_DIM)
            textSize = 11f
            setPadding(dp(12), dp(4), 0, dp(4))
            gravity = Gravity.END
        }
        header.addView(headerDot)
        header.addView(
            headerTitle,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        header.addView(collapse)
        installTap(header) { setIslandExpanded(false) }

        val status = TextView(context).apply {
            text = islandText
            setTextColor(IslandSkin.COLOR_TEXT)
            textSize = 12f
            // ★ 2026-11-25：展开面板要放「正在执行 / 已完成 / 下一步」多行信息。
            maxLines = 7
            ellipsize = android.text.TextUtils.TruncateAt.END
            minHeight = dp(43)
            gravity = Gravity.CENTER_VERTICAL
            setLineSpacing(dp(2).toFloat(), 1f)
            setPadding(0, dp(5), 0, dp(5))
        }
        val actions = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val takeover = actionButton(context, "自行接管", filled = true)
        val exit = actionButton(context, "退出自动操控", filled = false)
        // ★ 间距统一（2026-11-24 用户要求）：42dp 高、10dp 间隙，与决策卡的按钮同规格。
        actions.addView(
            takeover,
            LinearLayout.LayoutParams(0, dp(42), 1f).apply { marginEnd = dp(10) },
        )
        actions.addView(exit, LinearLayout.LayoutParams(0, dp(42), 1f))

        // ★ 2026-11-23：待决策卡容器（审批/提问直答），在状态行与接管/退出之间。
        //   有卡时由 [renderIslandGate] 填充并展开岛屿；无卡时 GONE。
        val gateContainer = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
        }

        val openApp = TextView(context).apply {
            text = "返回 Heracles"
            setTextColor(IslandSkin.COLOR_TEXT_DIM)
            textSize = 11f
            gravity = Gravity.CENTER
            setPadding(0, dp(10), 0, 0)
            isClickable = true
        }
        installTap(openApp) { openIslandSession() }
        takeover.setOnClickListener {
            if (isTakeoverPaused()) resumeAutomation() else takeOverAutomation()
        }
        exit.setOnClickListener { exitAutomation() }

        expanded.addView(header)
        expanded.addView(status)
        expanded.addView(gateContainer)
        // ★ 2026-11-24：动作行与上方内容留 12dp 呼吸（旧版紧贴，边界看不出来）。
        expanded.addView(
            actions,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(12) },
        )
        expanded.addView(openApp)
        // ★ 2026-11-26：测量的是**白卡内部**宽度（窗口宽含两侧泛光 margin）。
        expanded.measure(
            View.MeasureSpec.makeMeasureSpec(
                islandExpandedWidth - glowMargin * 2,
                View.MeasureSpec.EXACTLY,
            ),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        // 窗口高度 = 内容高度 + 上下泛光 margin。
        islandExpandedHeight = expanded.measuredHeight.coerceAtLeast(dp(154)) + glowMargin * 2
        root.addView(
            collapsed,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                dp(38),
                Gravity.TOP,
            ),
        )
        root.addView(
            expanded,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ),
        )

        val lp = WindowManager.LayoutParams(
            islandCollapsedWidth,
            islandCollapsedHeight,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = statusBarHeight() + dp(8)
        }
        runCatching { wm.addView(root, lp) }.onSuccess {
            islandView = root
            islandCollapsed = collapsed
            islandExpandedContent = expanded
            islandPillLabel = pillLabel
            islandStatusLabel = status
            islandTakeoverButton = takeover
            islandCollapsedDot = dot
            islandDot = headerDot
            islandBackground = background
            islandLayoutParams = lp
            islandGateContainer = gateContainer
            updateIslandUi()
            renderIslandGate()
        }
    }

    /** 将最新状态文案更新到小岛收起态与展开态文本控件。 */
    private fun updateIslandText() {
        // ★ 2026-11-25：文案可以是多行（已完成 / 现在 / 下一步）。
        //   收起态只显示第一行（胶囊放不下），展开态显示全部。
        val firstLine = islandText.substringBefore('\n').trim()
        islandPillLabel?.text = IslandSkin.colorize(firstLine)
        islandStatusLabel?.text = IslandSkin.colorize(islandText)
        islandView?.contentDescription = islandText.replace('\n', '；')
        updateIslandUi()
    }

    /** 根据接管暂停状态刷新小岛文案、按钮标签和状态点颜色。 */
    private fun updateIslandUi() {
        val paused = isTakeoverPaused()
        val firstLine = islandText.substringBefore('\n').trim()
        islandPillLabel?.text = IslandSkin.colorize(
            if (paused) "已由你接管 · 自动操作暂停" else firstLine,
        )
        islandStatusLabel?.text = IslandSkin.colorize(
            if (paused) {
                "你已接管控制权，Heracles 的自动点击已暂停。"
            } else {
                islandText
            },
        )
        islandTakeoverButton?.text = if (paused) "归还控制权" else "自行接管"
        val stateColor = if (paused) IslandSkin.COLOR_WAIT else IslandSkin.dotColor(islandText)
        islandCollapsedDot?.setTextColor(stateColor)
        islandDot?.setTextColor(stateColor)
    }

    /** 以属性动画切换悬浮小岛的收起与展开状态。 */
    private fun setIslandExpanded(expanded: Boolean) {
        if (islandExpanded == expanded) return
        val root = islandView ?: return
        val collapsed = islandCollapsed ?: return
        val expandedView = islandExpandedContent ?: return
        val lp = islandLayoutParams ?: return
        val wm = windowManager ?: return
        islandExpanded = expanded
        islandAnimator?.cancel()

        val startWidth = lp.width
        val startHeight = lp.height
        val endWidth = if (expanded) islandExpandedWidth else islandCollapsedWidth
        val endHeight = if (expanded) islandExpandedHeight else islandCollapsedHeight
        // ★ 2026-11-26：圆角是**白卡**的圆角（泛光区不算），收起=胶囊、展开=柔和圆角。
        val collapsedRadius = dp(19).toFloat()
        val expandedRadius = dp(20).toFloat()
        val startRadius = if (expanded) collapsedRadius else expandedRadius
        val endRadius = if (expanded) expandedRadius else collapsedRadius
        if (expanded) {
            collapsed.visibility = View.VISIBLE
            collapsed.alpha = 1f
            expandedView.visibility = View.VISIBLE
            expandedView.alpha = 0f
        } else {
            collapsed.visibility = View.VISIBLE
            collapsed.alpha = 0f
            expandedView.visibility = View.VISIBLE
            expandedView.alpha = 1f
        }

        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (expanded) 300L else 250L
            interpolator = android.view.animation.DecelerateInterpolator(1.7f)
            addUpdateListener { animation ->
                val p = animation.animatedValue as Float
                lp.width = (startWidth + (endWidth - startWidth) * p).toInt()
                lp.height = (startHeight + (endHeight - startHeight) * p).toInt()
                islandBackground?.cornerRadius =
                    startRadius + ((endRadius - startRadius) * p)
                if (expanded) {
                    collapsed.alpha = 1f - _smooth(0f, 0.42f, p)
                    expandedView.alpha = _smooth(0.18f, 0.78f, p)
                    expandedView.translationY = dp(7) * (1f - p)
                } else {
                    collapsed.alpha = _smooth(0.32f, 0.9f, p)
                    expandedView.alpha = 1f - _smooth(0f, 0.52f, p)
                    expandedView.translationY = dp(5) * p
                }
                runCatching { wm.updateViewLayout(root, lp) }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                /** 在动画结束时锁定小岛最终尺寸、圆角和可见性。 */
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (islandAnimator !== animation) return
                    lp.width = endWidth
                    // 展开态高度用**测量值**（内容实测），收起态用收起高度。
                    lp.height = endHeight
                    islandBackground?.cornerRadius =
                        if (expanded) dp(20).toFloat() else dp(19).toFloat()
                    expandedView.translationY = 0f
                    if (expanded) {
                        collapsed.visibility = View.GONE
                        expandedView.alpha = 1f
                    } else {
                        collapsed.alpha = 1f
                        expandedView.visibility = View.GONE
                    }
                    runCatching { wm.updateViewLayout(root, lp) }
                }
            })
        }
        islandAnimator = animator
        animator.start()
    }

    /** 计算指定区间内的三次平滑插值进度。 */
    private fun _smooth(start: Float, end: Float, value: Float): Float {
        val p = ((value - start) / (end - start)).coerceIn(0f, 1f)
        return p * p * (3f - 2f * p)
    }

    /** 创建悬浮小岛使用的圆角操作按钮。 */
    private fun actionButton(
        context: Context,
        label: String,
        filled: Boolean,
    ): TextView = TextView(context).apply {
        text = label
        textSize = 12f
        gravity = Gravity.CENTER
        isClickable = true
        // ★ 2026-11-26 白底改版：实心=深色底白字，描边=白底深字+灰描边。
        setTextColor(if (filled) Color.WHITE else IslandSkin.COLOR_TEXT)
        background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(19).toFloat()
            if (filled) {
                setColor(IslandSkin.COLOR_TEXT)
            } else {
                setColor(Color.WHITE)
                setStroke(dp(1), 0xFFD7DAE0.toInt())
            }
        }
    }

    /** 为指定视图绑定点击回调。 */
    private fun installTap(view: View, action: () -> Unit) {
        view.setOnClickListener { action() }
    }

    /** 暂停自动操控并通知 Dart 侧用户已接管控制权。 */
    private fun takeOverAutomation() {
        setTakeoverPaused(true)
        updateIslandUi()
        notifyDartIslandAction("takeover")
    }

    /** 恢复自动操控、同步小岛显示并通知 Dart 侧。 */
    private fun resumeAutomation() {
        setTakeoverPaused(false)
        updateIslandUi()
        notifyDartIslandAction("resume")
        syncIslandVisibility()
    }

    /** 通知 Dart 侧退出自动操控并关闭悬浮小岛。 */
    private fun exitAutomation() {
        notifyDartIslandAction("exit")
        requestExitAutomation()
    }

    /** 向主界面派发悬浮小岛操作事件到 Dart 侧。 */
    private fun notifyDartIslandAction(action: String) {
        MainActivity.dispatchIslandAction(
            mapOf(
                "action" to action,
                "sessionId" to islandSessionId,
                "workspacePath" to islandWorkspacePath,
            ),
        )
    }

    /** 拉起主界面并附带小岛关联的会话与工作区参数。 */
    private fun openIslandSession() {
        lastOpenSessionForTest = islandSessionId
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            putExtra("heracles_notify_session", islandSessionId)
            putExtra("heracles_notify_workspace", islandWorkspacePath)
        }
        runCatching { startActivity(intent) }
    }

    /** 取消动画、从窗口移除悬浮小岛并清空相关视图引用。 */
    private fun removeIsland() {
        val view = islandView ?: return
        islandAnimator?.cancel()
        islandAnimator = null
        islandView = null
        islandCollapsed = null
        islandExpandedContent = null
        islandPillLabel = null
        islandStatusLabel = null
        islandTakeoverButton = null
        islandCollapsedDot = null
        islandDot = null
        islandBackground = null
        islandLayoutParams = null
        islandGateContainer = null
        islandExpanded = false
        runCatching { windowManager?.removeView(view) }
    }

    /** 读取系统状态栏高度用于定位悬浮小岛顶部偏移。 */
    private fun statusBarHeight(): Int {
        val id = resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (id > 0) resources.getDimensionPixelSize(id) else dp(24)
    }

    /**
     * MIUI can expose its legacy System UI root as [rootInActiveWindow] while the
     * real app lives in another interactive window. Pick the front application
     * window and use it consistently for observation, lookup and actions.
     */
    private fun automationRoot(): AccessibilityNodeInfo? {
        val preferredPackage = lastForegroundPackage
        val candidates = windows.mapNotNull { window ->
            val root = runCatching { window.root }.getOrNull() ?: return@mapNotNull null
            val pkg = root.packageName?.toString().orEmpty()
            if (pkg.isEmpty() || isSystemSurfacePackage(pkg)) return@mapNotNull null
            val score = 0 +
                if (window.type == AccessibilityWindowInfo.TYPE_APPLICATION) 10_000 else 0 +
                if (window.isActive) 1_000 else 0 +
                if (window.isFocused) 500 else 0 +
                if (preferredPackage.isNotEmpty() && pkg == preferredPackage) 2_000 else 0 +
                runCatching { window.layer }.getOrDefault(0)
            WindowCandidate(window, root, pkg, score)
        }
        candidates.maxByOrNull { it.score }?.let { return it.root }

        // Some accessibility providers only expose the active root. Keep it as a
        // fallback only when it is an application package we can safely inspect.
        val fallback = rootInActiveWindow ?: return null
        val pkg = fallback.packageName?.toString().orEmpty()
        return fallback.takeUnless {
            pkg.isEmpty() || isSystemSurfacePackage(pkg)
        }
    }

    /** 判断包名是否属于需要忽略的系统界面进程。 */
    private fun isSystemSurfacePackage(pkg: String): Boolean =
        pkg == "com.android.systemui" ||
            pkg == "miui.systemui.plugin" ||
            pkg == "com.miui.securitycenter"

    /** 候选无障碍窗口及其优先级评分数据。 */
    private data class WindowCandidate(
        val window: AccessibilityWindowInfo,
        val root: AccessibilityNodeInfo,
        val packageName: String,
        val score: Int,
    )

    /** 将无障碍根节点树序列化为 XML 字符串。 */
    private fun serialize(root: AccessibilityNodeInfo): String {
        lastDumpNodeCount = 0
        val out = StringBuilder(8192)
        out.append("<hierarchy rotation=\"0\">")
        val seen = Collections.newSetFromMap(
            IdentityHashMap<AccessibilityNodeInfo, Boolean>(),
        )
        /** 递归遍历无障碍节点并输出其属性与子节点 XML。 */
        fun walk(node: AccessibilityNodeInfo?, depth: Int) {
            if (node == null || depth > 60 || lastDumpNodeCount >= 900 || !seen.add(node)) return
            val bounds = Rect()
            node.getBoundsInScreen(bounds)
            out.append("<node index=\"").append(lastDumpNodeCount++).append('"')
            // 密码框值绝不进入观察 XML；仍保留 password=true 供风险门禁识别。
            appendAttr(
                out,
                "text",
                if (node.isPassword) "" else node.text?.toString().orEmpty(),
            )
            appendAttr(out, "content-desc", node.contentDescription?.toString().orEmpty())
            appendAttr(out, "resource-id", node.viewIdResourceName.orEmpty())
            appendAttr(out, "class", node.className?.toString().orEmpty())
            appendAttr(out, "package", node.packageName?.toString().orEmpty())
            appendAttr(out, "clickable", node.isClickable.toString())
            appendAttr(out, "enabled", node.isEnabled.toString())
            appendAttr(out, "scrollable", node.isScrollable.toString())
            appendAttr(out, "checkable", node.isCheckable.toString())
            appendAttr(out, "checked", node.isChecked.toString())
            appendAttr(out, "editable", node.isEditable.toString())
            appendAttr(out, "password", node.isPassword.toString())
            appendAttr(out, "focused", node.isFocused.toString())
            appendAttr(out, "bounds", "[${bounds.left},${bounds.top}][${bounds.right},${bounds.bottom}]")
            out.append('>')
            for (i in 0 until node.childCount) {
                runCatching { node.getChild(i) }.getOrNull()?.let { walk(it, depth + 1) }
            }
            out.append("</node>")
        }
        walk(root, 0)
        out.append("</hierarchy>")
        return out.toString()
    }

    /** 将单个 XML 属性名与转义后的截断属性值写入缓冲区。 */
    private fun appendAttr(out: StringBuilder, name: String, raw: String) {
        val value = if (raw.length > 600) raw.substring(0, 600) + "…" else raw
        out.append(' ').append(name).append("=\"")
            .append(
                value.replace("&", "&amp;")
                    .replace("\"", "&quot;")
                    .replace("<", "&lt;")
                    .replace(">", "&gt;"),
            )
            .append('"')
    }

    /** 执行点击操作，优先按坐标手势点击，否则查找并触发节点点击。 */
    private fun tap(args: Map<String, Any?>): Map<String, Any?> {
        val x = numberArg(args, "x")
        val y = numberArg(args, "y")
        if (x != null && y != null) return gestureTap(x.toFloat(), y.toFloat(), 0L)
        val node = findNode(args)
            ?: return failure("E_PHONE_ACTION_FAILED", "找不到要点击的节点。建议先 observe。")
        if (node.isClickable && node.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
            return mapOf("ok" to true, "action" to "tap", "message" to "已通过无障碍节点点击。")
        }
        val rect = Rect()
        node.getBoundsInScreen(rect)
        return gestureTap(rect.exactCenterX(), rect.exactCenterY(), 0L)
    }

    /** 执行长按操作，优先取目标节点中心点，否则使用传入坐标。 */
    private fun longPress(args: Map<String, Any?>): Map<String, Any?> {
        val node = findNode(args)
        if (node != null) {
            val rect = Rect()
            node.getBoundsInScreen(rect)
            return gestureTap(rect.exactCenterX(), rect.exactCenterY(), 650L)
        }
        val x = numberArg(args, "x") ?: return failure("E_PHONE_BAD_ARG", "long_press 缺少 x。")
        val y = numberArg(args, "y") ?: return failure("E_PHONE_BAD_ARG", "long_press 缺少 y。")
        return gestureTap(x.toFloat(), y.toFloat(), 650L)
    }

    /** 向当前聚焦或首个可编辑输入框写入指定文本。 */
    private fun typeText(args: Map<String, Any?>): Map<String, Any?> {
        val text = (args["text"] as? String).orEmpty()
        if (text.isEmpty()) return failure("E_PHONE_BAD_ARG", "type 缺少 text。")
        val node = findFocusedEditable() ?: findEditable()
            ?: return failure("E_PHONE_ACTION_FAILED", "当前界面没有可编辑输入框。")
        val bundle = Bundle().apply {
            putCharSequence(
                AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                text,
            )
        }
        return if (node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, bundle)) {
            mapOf("ok" to true, "action" to "type", "message" to "已通过无障碍服务输入文本。")
        } else {
            failure("E_PHONE_ACTION_FAILED", "输入框拒绝了 ACTION_SET_TEXT。")
        }
    }

    /** 根据起止坐标与时长派发滑动手势。 */
    private fun swipe(args: Map<String, Any?>): Map<String, Any?> {
        val x1 = numberArg(args, "x") ?: return failure("E_PHONE_BAD_ARG", "swipe 缺少 x。")
        val y1 = numberArg(args, "y") ?: return failure("E_PHONE_BAD_ARG", "swipe 缺少 y。")
        val x2 = numberArg(args, "x2") ?: return failure("E_PHONE_BAD_ARG", "swipe 缺少 x2。")
        val y2 = numberArg(args, "y2") ?: return failure("E_PHONE_BAD_ARG", "swipe 缺少 y2。")
        val duration = (numberArg(args, "ms") ?: 300L).coerceIn(50L, 5000L)
        val path = Path().apply {
            moveTo(x1.toFloat(), y1.toFloat())
            lineTo(x2.toFloat(), y2.toFloat())
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, duration))
            .build()
        return if (dispatchGesture(gesture, null, null)) {
            mapOf("ok" to true, "action" to "swipe", "message" to "已发送滑动。")
        } else {
            failure("E_PHONE_ACTION_FAILED", "系统拒绝滑动手势。")
        }
    }

    /** 将按键参数映射为系统全局导航动作并执行。 */
    private fun keyAction(args: Map<String, Any?>): Map<String, Any?> {
        val key = (args["key"] as? String).orEmpty().trim().lowercase()
        return when (key) {
            "back", "4" -> globalAction(AccessibilityService.GLOBAL_ACTION_BACK, "back")
            "home", "3" -> globalAction(AccessibilityService.GLOBAL_ACTION_HOME, "home")
            "recents", "187" -> globalAction(AccessibilityService.GLOBAL_ACTION_RECENTS, "recents")
            else -> failure("E_PHONE_BAD_ARG", "当前无障碍通道支持 back/home/recents。")
        }
    }

    /** 调用无障碍服务执行系统级全局动作并返回结果。 */
    private fun globalAction(action: Int, name: String): Map<String, Any?> =
        if (performGlobalAction(action)) {
            mapOf("ok" to true, "action" to name, "message" to "已执行系统动作：$name")
        } else {
            failure("E_PHONE_ACTION_FAILED", "系统拒绝动作：$name")
        }

    /** 在指定屏幕坐标派发点击或长按手势。 */
    private fun gestureTap(x: Float, y: Float, holdMs: Long): Map<String, Any?> {
        val path = Path().apply { moveTo(x, y) }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, holdMs.coerceAtLeast(1)))
            .build()
        return if (dispatchGesture(gesture, null, null)) {
            mapOf(
                "ok" to true,
                "action" to if (holdMs > 0) "long_press" else "tap",
                "message" to "已发送点击。",
            )
        } else {
            failure("E_PHONE_ACTION_FAILED", "系统拒绝点击手势。")
        }
    }

    /** 按文本、包含子串、资源 ID 或序号广度优先查找匹配节点。 */
    private fun findNode(args: Map<String, Any?>): AccessibilityNodeInfo? {
        val root = automationRoot() ?: return null
        val text = (args["text"] as? String)?.trim().orEmpty()
        val contains = (args["contains"] as? String)?.trim().orEmpty()
        val id = (args["id"] as? String)?.trim().orEmpty()
        val index = numberArg(args, "index")?.toInt()
        val queue = ArrayDeque<AccessibilityNodeInfo>()
        queue.add(root)
        var seenCount = -1
        while (queue.isNotEmpty()) {
            val node = queue.removeFirst()
            seenCount++
            val label =
                "${node.text?.toString().orEmpty()} ${node.contentDescription?.toString().orEmpty()}"
            if ((text.isEmpty() || label.contains(text)) &&
                (contains.isEmpty() || label.contains(contains, ignoreCase = true)) &&
                (
                    id.isEmpty() ||
                        node.viewIdResourceName?.endsWith("/$id") == true ||
                        node.viewIdResourceName == id
                    ) &&
                (index == null || seenCount == index)
            ) {
                return node
            }
            for (i in 0 until node.childCount) {
                runCatching { node.getChild(i) }.getOrNull()?.let(queue::addLast)
            }
        }
        return null
    }

    /** 查找当前已获得焦点的可编辑输入节点。 */
    private fun findFocusedEditable(): AccessibilityNodeInfo? =
        findEditable(requireFocused = true)

    /** 广度优先查找界面中符合条件的可编辑输入节点。 */
    private fun findEditable(requireFocused: Boolean = false): AccessibilityNodeInfo? {
        val root = automationRoot() ?: return null
        val queue = ArrayDeque<AccessibilityNodeInfo>()
        queue.add(root)
        while (queue.isNotEmpty()) {
            val node = queue.removeFirst()
            if (node.isEditable && (!requireFocused || node.isFocused)) return node
            for (i in 0 until node.childCount) {
                runCatching { node.getChild(i) }.getOrNull()?.let(queue::addLast)
            }
        }
        return null
    }

    /** 从参数映射中解析指定键对应的长整型数值。 */
    private fun numberArg(args: Map<String, Any?>, key: String): Long? =
        when (val value = args[key]) {
            is Number -> value.toLong()
            is String -> value.toLongOrNull()
            else -> null
        }

    /** 构造实例方法使用的统一失败响应映射。 */
    private fun failure(code: String, message: String): Map<String, Any?> =
        mapOf("ok" to false, "code" to code, "error" to message)

    // ★ 2026-11-23：待决策卡（审批/提问直答）。Dart 经 `phone.island.gate` 推入，
    //   用户点选后 value 原样回传（Kotlin 不解释语义，路由在 Dart 侧）。
    /** 渲染小岛待决策卡片并按需强制展开小岛窗口。 */
    private fun renderIslandGate() {
        val container = islandGateContainer ?: return
        container.removeAllViews()
        val gate = islandGate
        if (gate == null) {
            container.visibility = View.GONE
            remeasureIslandExpanded()
            return
        }
        val title = TextView(this).apply {
            text = gate.title.ifBlank { "需要你确认" }
            setTextColor(IslandSkin.COLOR_UPDATE)
            textSize = 12f
            // ★ 间距明确（用户要求）：标题与按钮排之间 10dp，卡片与下方按钮行 12dp。
            setPadding(0, dp(10), 0, dp(10))
        }
        container.addView(title)
        var shown = 0
        for (option in gate.options) {
            val label = option["label"].orEmpty().ifBlank { option["value"].orEmpty() }
            if (label.isEmpty()) continue
            val value = option["value"].orEmpty()
            val btn = actionButton(this, label, filled = shown == 0)
            btn.setOnClickListener {
                android.util.Log.i(
                    "HeraclesIsland",
                    "gate tap gateId=${gate.gateId} value=$value",
                )
                notifyDartGateDecision(gate.gateId, value)
                islandGate = null
                renderIslandGate()
            }
            // ★ 2026-11-24（点击不生效根因）：**整宽堆叠**，不用「权重 0 宽 + 水平
            //   容器」——那是一类经典坑：父容器 WRAP_CONTENT 时权重子项会量到 0 宽，
            //   画得出来但命中区为 0（真机表现为按钮看得见、点不动）。
            //   间距明确：按钮之间 8dp，首项距标题 0，末项距动作行 12dp。
            container.addView(
                btn,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    dp(44),
                ).apply { if (shown > 0) topMargin = dp(8) },
            )
            shown++
        }
        container.visibility = if (shown > 0) View.VISIBLE else View.GONE
        remeasureIslandExpanded()
        // ★ 2026-11-24（点击不生效根因）：有决策卡时**直接强制展开到测量高度**，
        //   不走动画。窗口 dump 实证：旧路径下窗口 touchableRegion 仍是收起态
        //   那条 132px，展开内容画在窗口外 ⇒ 看得见、点不到。
        if (shown > 0) forceExpandedForGate()
    }

    /**
     * 强制把岛屿展开到「内容测量高度」，并把窗口尺寸/圆角一次对齐。
     *
     * 为什么不能只调 `setIslandExpanded(true)`：它依赖动画收尾才写最终尺寸，
     * 动画被后续调用打断（或与 `syncIslandVisibility` 的增删并发）时，
     * 窗口高度会停在收起值，触摸区域随之错位。决策卡必须一次到位。
     */
    private fun forceExpandedForGate() {
        val root = islandView ?: return
        val lp = islandLayoutParams ?: return
        val wm = windowManager ?: return
        islandAnimator?.cancel()
        islandAnimator = null
        islandExpanded = true
        islandCollapsed?.visibility = View.GONE
        val expandedView = islandExpandedContent ?: return
        expandedView.visibility = View.VISIBLE
        expandedView.alpha = 1f
        expandedView.translationY = 0f
        lp.width = islandExpandedWidth
        lp.height = islandExpandedHeight
        islandBackground?.cornerRadius = dp(20).toFloat()
        runCatching { wm.updateViewLayout(root, lp) }
    }

    /**
     * 决策卡变化后重测展开高度。
     *
     * ★ 2026-11-24（点击不生效修复）：展开态窗口高度统一交给 `WRAP_CONTENT`
     * 自动跟随内容 —— 不再用 `lp.height = 像素值` 手动同步。手动同步会让
     * 窗口触摸区与视图树错位，表现为「卡片看得见、点不动」。
     */
    private fun remeasureIslandExpanded() {
        val expandedView = islandExpandedContent ?: return
        expandedView.measure(
            View.MeasureSpec.makeMeasureSpec(
                islandExpandedWidth - dp(IslandSkin.GLOW_MARGIN_DP) * 2,
                View.MeasureSpec.EXACTLY,
            ),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        islandExpandedHeight = expandedView.measuredHeight.coerceAtLeast(dp(154)) +
            dp(IslandSkin.GLOW_MARGIN_DP) * 2
        // ⚠️ 这里**不**改窗口尺寸：尺寸由 [forceExpandedForGate]（有卡）或
        //    [setIslandExpanded] 的动画收尾统一写入，避免两处互相覆盖。
    }

    /** 将用户在小岛待决策卡片上的选择回传给 Dart 侧。 */
    private fun notifyDartGateDecision(gateId: String, value: String) {
        MainActivity.dispatchIslandAction(
            mapOf(
                "action" to "gateDecision",
                "gateId" to gateId,
                "value" to value,
                "sessionId" to islandSessionId,
                "workspacePath" to islandWorkspacePath,
            ),
        )
    }
}

/** 小岛待决策卡（审批/提问直答）。`kind` ∈ approval / ask；路由语义在 Dart 侧。 */
private data class IslandGate(
    val gateId: String,
    val kind: String,
    val title: String,
    val options: List<Map<String, String>>,
)
