package com.theohowie.heracles.bridge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import com.theohowie.heracles.MainActivity
import com.theohowie.heracles.agent.AgentBackgroundEngine
import com.theohowie.heracles.agent.AgentTaskStore
import com.theohowie.heracles.agent.UnlockGate
import com.theohowie.heracles.agent.AgentTaskEventBus
import com.theohowie.heracles.agent.AgentWatchdog

/**
 * **聊天任务前台服务**（2026-10-19；**2026-11-02 V0.4 补保活**）。
 *
 * ## 解决什么（真机实测发现，不是推演）
 *
 * 上一轮的「任务完成通知」在真机上**从未触发**：发一个 `sleep 40` 的任务、
 * 按 Home 切后台，70 秒后会话仍停在 turn 1 —— **MIUI 把后台 App 冻结了**，
 * 协程与网络全停。任务根本没跑完，自然没有"完成"可言。
 *
 * ⇒ 「后台继续跑」的前提是**前台服务**（构建任务早就有 `AgentBuildService`，
 * 聊天任务却没有）。本服务与它同模式：
 *
 * · run 开始 ⇒ `start()`（此时 App 在前台，满足 FGS 启动限制）
 * · 每个步骤结束 ⇒ `update(标题)`（通知栏文案跟着真实步骤走）
 * · run 结束（成功/失败/取消）⇒ `stop()`
 *
 * ## 2026-11-02 保活补强（V0.4 T0-2）
 *
 * | 项 | 为什么 |
 * |---|---|
 * | `START_STICKY` | 系统杀掉后尽量重建服务；配合 [stop] 的显式停止 |
 * | `onTaskRemoved` | 用户从最近任务划掉 App 时**不静默死**：写"进程被停止"标记并如实告知 |
 * | `PARTIAL_WAKE_LOCK` | 熄屏后 CPU 仍可跑（**run 结束必须释放**，否则是耗电事故） |
 * | `stopWithTask=false` | 划掉任务不连带停服务（清单里也要配） |
 *
 * ## 与 [AgentBuildService] 的分工
 *
 * 那个是**构建专用**（引擎生命周期耦合），本服务只管"聊天 run 别被系统冻结"。
 * 两者渠道/id 都不同，可以同时存在（构建时聊天通知不会顶掉构建通知）。
 */
class AgentChatService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null

    // ★ 2026-12-02（双 Engine 架构）：后台 Agent Engine 由本服务统一持有
    private var backgroundEngine: AgentBackgroundEngine? = null

    // ★ 2026-12-02（Phase 4）：任务状态的持久化存档（进程重建后据此恢复）
    private lateinit var taskStore: AgentTaskStore

    /** 处理前台服务超时回调，记录标记、释放唤醒锁并停止服务。 */
    override fun onTimeout(startId: Int, foregroundServiceType: Int) {
        try {
            handleForegroundTimeout(
                context = this,
                service = SERVICE_NAME,
                startId = startId,
                foregroundServiceType = foregroundServiceType,
                sessionId = activeSessionId(this),
            )
        } finally {
            running = false
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf(startId)
        }
    }

    /** 创建服务时初始化通知渠道、任务存档并启动后台引擎。 */
    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        instance = this
        taskStore = AgentTaskStore(this)
        // ★ 后台 Engine 由服务统一创建（UI 进程被杀也不影响它）
        ensureBackgroundEngine()
    }

    /** 保持前台服务运行，处理系统重建恢复及通知栏动作指令。 */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(EXTRA_TEXT).orEmpty()
        intent?.getStringExtra(EXTRA_SESSION_ID)?.trim()?.takeIf { it.isNotEmpty() }?.let {
            setActiveSessionId(this, it)
        }
        // ★ 每次 onStartCommand 都要 startForeground：服务被系统重建时
        //   如果不调，5 秒后就是 ANR（Android 的硬性要求）。
        val foregroundStarted = runCatching {
            startForeground(NOTIFICATION_ID, buildNotification(text))
            true
        }.getOrDefault(false)
        if (!foregroundStarted) {
            running = false
            releaseWakeLock()
            stopSelf(startId)
            return START_NOT_STICKY
        }
        running = true
        acquireWakeLock()
        // ★ 2026-12-02（Phase 4）：intent 为 null = 系统重建（进程被回收过）。
        //   旧行为是"记一笔被杀然后停服务"。现在先查持久化存档：
        //   只有**还该跑**的任务才恢复（running/waiting_*），并如实打日志；
        //   没有可恢复任务时才走原来的"如实停止"。
        if (intent == null) {
            val pending = runCatching { taskStore.pending() }.getOrDefault(emptyList())
            val t = pending.firstOrNull()
            if (t != null) {
                android.util.Log.i(
                    "HERC-BGENGINE",
                    "系统重建服务：恢复任务 task=${t.taskId} status=${t.status} step=${t.step}",
                )
                // 交给「Engine 就绪时派发」的静态槽位：
                // 进程重建时服务实例可能被快速创建/销毁一次（真机实测），
                // 把回调挂在实例上会随销毁丢失 ⇒ 恢复任务永远发不出去。
                pendingRestore = t
                ensureBackgroundEngine()
                // 恢复中：保持前台服务（通知文案说明是"恢复"）
                runCatching {
                    startForeground(
                        NOTIFICATION_ID,
                        buildNotification("正在恢复被系统中断的任务…"),
                    )
                }
                return START_STICKY
            }
            // 没有可恢复任务 ⇒ 记录真实中断并立刻撤掉空转通知（不假装还在跑）
            markProcessKilled()
            running = false
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        // ★ 通知栏动作（Phase 3）：暂停 / 停止 —— 不依赖 Flutter 页面，
        //   用户不打开 App 也能控制后台任务。
        when (intent.action) {
            ACTION_PAUSE -> {
                val withChildren = subAgentCount > 0
                runCatching { startForeground(NOTIFICATION_ID, buildNotification("正在暂停…")) }
                backgroundEngine?.call("pauseTask", null) { res ->
                    if (!withChildren && instance === this && running) {
                        val paused = (res as? Map<*, *>)?.get("ok") == true
                        update(this, if (paused) "已暂停" else "暂停失败，请打开会话查看")
                    }
                }
                if (withChildren) {
                    subAgentCommand(mapOf("action" to "pauseAll")) { res ->
                        if ((res as? Map<*, *>)?.get("ok") != true) {
                            update(this, "部分子任务未能暂停，请打开会话查看")
                        }
                    }
                }
            }
            ACTION_STOP -> {
                if (subAgentCount > 0) subAgentCommand(mapOf("action" to "cancelAll")) {}
                backgroundEngine?.call("cancelTask", null) { res ->
                    android.util.Log.i("HERC-BGENGINE", "通知栏停止结果：$res")
                }
                runCatching { startForeground(NOTIFICATION_ID, buildNotification("正在停止…")) }
            }
            ACTION_RESUME -> {
                // ★ 2026-12-02：恢复提醒/通知栏"继续"点进来时，服务可能是**刚被启动**
                //   （没有在跑的任务）。此时不该只发 resumeTask，而要走"读存档→派发"。
                val pending = runCatching { taskStore.pending() }.getOrDefault(emptyList())
                if (pending.isNotEmpty()) {
                    // 服务刚起、引擎还没跑任务 ⇒ 交给静态槽位派发
                    pendingRestore = pending.first()
                    ensureBackgroundEngine()
                    runCatching {
                        startForeground(
                            NOTIFICATION_ID,
                            buildNotification("正在恢复被系统中断的任务…"),
                        )
                    }
                } else {
                    backgroundEngine?.call("resumeTask", null) { res ->
                        android.util.Log.i("HERC-BGENGINE", "通知栏恢复结果：$res")
                    }
                }
            }
        }
        return START_STICKY
    }

    /**
     * 用户从「最近任务」划掉 App 时调用。
     *
     * **不静默死**：记录 `process_killed` 标记（宿主下次打开时如实提示
     * "上次任务被系统停止"，而不是假装继续）。同时释放 wakelock。
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        markProcessKilled()
        releaseWakeLock()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    /** 销毁服务时释放唤醒锁、注销解锁监听并销毁后台引擎。 */
    override fun onDestroy() {
        if (instance === this) {
            work.reset()
            running = false
        }
        releaseWakeLock()
        // 解锁监听是进程级单例，服务停时要注销，避免泄漏
        runCatching { UnlockGate.unregister(this) }
        // ★ Engine 生命周期由服务统一管理：服务停 ⇒ 后台 Engine 也停
        //   （**不碰任务数据**：会话 JSONL 与检查点仍在，下次可恢复）
        runCatching { backgroundEngine?.destroy() }
        backgroundEngine = null
        if (instance === this) instance = null
        super.onDestroy()
    }

    /** 不提供绑定接口，返回 null。 */
    override fun onBind(intent: Intent?): IBinder? = null

    // ---------------------------------------------------------------- wakelock

    /**
     * 拿 **PARTIAL** wake lock（熄屏也能跑 CPU；不亮屏、不耗电在屏幕上）。
     *
     * ⚠️ 纪律：**必须**在 [stop] / [onTaskRemoved] / [onDestroy] 释放 ——
     * 常驻不释放的 wakelock 是真实的耗电事故，比"任务没跑完"更糟。
     */
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        runCatching {
            val pm = getSystemService(POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "heracles:chat-run",
            ).apply {
                setReferenceCounted(false)
                acquire(WAKE_LOCK_TIMEOUT_MS)
            }
        }
    }

    /** 释放持有的部分唤醒锁。 */
    private fun releaseWakeLock() {
        runCatching {
            wakeLock?.let { if (it.isHeld) it.release() }
        }
        wakeLock = null
    }

    /** 写"进程被系统停止"标记（宿主下次打开时读，如实提示）。 */
    private fun markProcessKilled() {
        runCatching {
            getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                .putBoolean(KEY_PROCESS_KILLED, true)
                .putLong(KEY_KILLED_AT, System.currentTimeMillis())
                .apply()
        }
    }

    /** 确保聊天任务执行通知渠道已创建。 */
    private fun ensureChannel() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "任务执行中",
                // LOW：状态提示，不该响铃/震动（完成时才提醒 —— 见 MainActivity 的完成通知）
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "聊天任务在后台执行时的常驻提示（关掉它不会中断任务）"
                setShowBadge(false)
            }
        )
    }

    /** 构造带暂停、恢复、停止动作按钮的聊天任务常驻通知。 */
    private fun buildNotification(text: String): Notification {
        val open = PendingIntent.getActivity(
            this,
            2,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Heracles 正在执行任务")
            .setContentText(text.ifBlank { "正在处理…" })
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            // API 31+：前台服务的通知默认会被延迟约 10 秒；
            // 用户切走的头几秒正是最需要"它在干活"的时候。
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            // ★ 2026-12-02（Phase 3）：暂停 / 停止 不依赖 Flutter 页面 ——
            //   用户不打开 App 也能控制后台任务（PendingIntent → Service）。
            .addAction(0, if (subAgentCount > 0) "全部暂停" else "暂停", serviceAction(ACTION_PAUSE, 3))
            .apply {
                // HSR resumes individual tasks from their cards, where a user
                // can reconcile uncertain writes before granting permission.
                if (subAgentCount == 0) addAction(0, "恢复", serviceAction(ACTION_RESUME, 4))
            }
            .addAction(0, "停止", serviceAction(ACTION_STOP, 5))
            .build()
    }

    /** 通知栏动作 → `PendingIntent.getService`（不经过 Flutter 页面）。 */
    private fun serviceAction(action: String, requestCode: Int): PendingIntent =
        PendingIntent.getService(
            this,
            requestCode,
            Intent(this, AgentChatService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    /**
     * **启动/复用后台 Agent Engine**（2026-12-02，双 Engine 架构）。
     *
     * 由服务统一创建：UI 进程被杀时 Engine 仍在服务进程里（同进程内由 FGS 保活）。
     * 就绪后 ping 一次 —— 日志里能看到 `HERC-BGENGINE` 的往返，这是"后台执行面
     * 真的活了"的证据（而不是"引擎对象建出来了"）。
     */
    private fun ensureBackgroundEngine() {
        // onCreate and the subsequent restoration intent can both arrive
        // before the asynchronous Flutter loader finishes.
        val engine = backgroundEngine ?: AgentBackgroundEngine(this).also { backgroundEngine = it }
        engine.onTaskEvent = { payload ->
            val kind = payload["kind"]?.toString().orEmpty()
            val taskId = payload["taskId"]?.toString().orEmpty()
            val step = payload["step"]?.toString().orEmpty()
            val msg = payload["message"]?.toString().orEmpty()
            // ★ 2026-12-02：广播给 UI（同进程 EventChannel）；无订阅者时丢弃
            //   （权威状态在 AgentTaskStore，UI 起来用 agentBg.status 拉一次）
            AgentTaskEventBus.emit(payload)
            // ★ 先落盘再更新通知：任务状态以持久化为准
            runCatching { taskStore.applyEvent(payload) }
            android.util.Log.i(
                "HERC-BGENGINE",
                "服务收到任务事件 kind=$kind task=$taskId step=$step msg=$msg",
            )
            // 通知栏跟着真实步骤走（Phase 3 的最小形态：只更新文案）
            val text = when (kind) {
                "started" -> "后台执行中…"
                "step" -> if (msg.isNotEmpty()) "正在：$msg" else "执行第 $step 步"
                "finished" -> "任务完成"
                "failed" -> "任务失败：$msg"
                "paused" -> "任务已暂停"
                "cancelled" -> "任务已取消"
                // ★ 2026-12-02：网络中断不是失败 —— 如实说"在等网络重试"
                "network_wait" -> if (msg.isNotEmpty()) msg else "网络中断，等待重试…"
                "network_retry" -> "正在重试…"
                "needs_review" -> "有操作需要你确认"
                else -> null
            }
            if (text != null) runCatching { update(this, text) }

            // ★ 2026-12-02（Phase 5 第二层）：任务在跑 ⇒ 续期补偿检查；

            //   终态 ⇒ 撤掉补偿检查与恢复提醒（别让用户点一个已完成的任务）。

            when (kind) {

                "finished", "failed", "cancelled" -> {

                    AgentWatchdog.cancel(this)

                    AgentWatchdog.clearNotification(this)

                }

                else -> AgentWatchdog.schedule(this)

            }
        }
        engine.ensureStarted {
            engine.ping { res ->
                android.util.Log.i("HERC-BGENGINE", "后台 Engine ping 回包：$res")
            }
            // ★ 有「待恢复任务」就在这一刻下发（不依赖任何服务实例的回调，
            //   进程重建时实例可能已经被换掉了）。
            pendingRestore?.let { t ->
                pendingRestore = null
                // ★ 2026-12-03（方案 §四.2 / WAITING_FOR_UNLOCK）：
                //   屏幕锁着 + 账本里有过 phone.* 工具 ⇒ 不硬跑，标成等待解锁，
                //   注册 ACTION_USER_PRESENT 监听，解锁后重新走 ACTION_RESUME 派发。
                if (UnlockGate.shouldWait(this, t)) {
                    runCatching {
                        taskStore.markWaitingForUnlock(
                            t.taskId,
                            "任务需要屏幕操作，等你解锁后继续",
                        )
                    }
                    UnlockGate.registerUnlockListener(this) {
                        runCatching {
                            startForegroundService(
                                Intent(this, AgentChatService::class.java)
                                    .setAction(ACTION_RESUME),
                            )
                        }
                    }
                    runCatching {
                        startForeground(
                            NOTIFICATION_ID,
                            buildNotification("任务需要屏幕操作，解锁后继续"),
                        )
                    }
                    return@ensureStarted
                }
                android.util.Log.i(
                    "HERC-BGENGINE",
                    "派发恢复任务 task=${t.taskId} step=${t.step}",
                )
                dispatchChat(
                    engine,
                    mapOf(
                        "id" to t.taskId,
                        "instruction" to t.instruction,
                        // ★ 2026-12-03：已执行工具账本（恢复时先核对再继续）
                        "completedSteps" to t.completedSteps(),
                        "workspacePath" to t.workspacePath,
                        "sessionId" to t.sessionId,
                        // ★ 2026-12-02：把中断点交给 Dart —— 恢复不是盲跑，
                        //   模型会先核对上次已产生的效果（方案 §5 的硬要求）。
                        "resumeFromStep" to t.step,
                        "resumeLastTool" to t.message,
                    ),
                ) { r ->
                    android.util.Log.i("HERC-BGENGINE", "恢复任务下发结果：$r")
                }
            }
        }
    }

    companion object {
        const val SERVICE_NAME = "chat"
        private const val CHANNEL_ID = "heracles_chat_running"

        /** 与完成通知（2001）不同的 id —— 两者可以同时存在 */
        private const val NOTIFICATION_ID = 2000
        private const val EXTRA_TEXT = "text"

        // ★ 通知栏动作（Phase 3）：暂停 / 恢复 / 停止
        const val ACTION_PAUSE = "heracles.agent.PAUSE"
        const val ACTION_RESUME = "heracles.agent.RESUME"
        const val ACTION_STOP = "heracles.agent.STOP"
        private const val EXTRA_SESSION_ID = "sessionId"

        /** wakelock 上限（毫秒）：2 小时。超时自动释放，防止"忘了释放"变成耗电事故。 */
        private const val WAKE_LOCK_TIMEOUT_MS = 2L * 60L * 60L * 1000L

        private const val PREFS = "heracles_chat_service"
        private const val KEY_PROCESS_KILLED = "process_killed"
        private const val KEY_KILLED_AT = "killed_at"
        private const val KEY_ACTIVE_SESSION_ID = "active_session_id"

        /**
         * **待恢复任务**（2026-12-02，Phase 4）。
         *
         * 为什么放在 companion：进程重建时服务实例可能被快速创建/销毁一次
         * （真机实测日志：onCreate → onStartCommand(恢复) → onDestroy → 再 onCreate），
         * 把回调挂在**实例**上会随销毁丢失 ⇒ 恢复任务永远发不出去。
         * 挂在类上，由每次 Engine 就绪时统一派发。
         */
        @Volatile
        private var pendingRestore: AgentTaskStore.StoredTask? = null

        /** ★ 2026-12-02：当前存活的实例（供 MainActivity 通道下发后台任务）。 */
        @Volatile
        private var instance: AgentChatService? = null

        private val work = AgentServiceWork()
        private val subAgentCount get() = work.children

        fun startUiRun(context: Context, sessionId: String): Boolean {
            if (!start(context, sessionId)) return false
            work.startUi()
            return true
        }

        fun finishUiRun(context: Context) {
            work.finishUi()
            if (subAgentCount > 0) setSubAgentCount(subAgentCount)
            else stop(context)
        }

        fun setSubAgentCount(count: Int) {
            val service = instance ?: return
            val previous = subAgentCount
            work.children = count
            if (subAgentCount > 0) {
                update(service, "Heracles 正在后台处理 ${subAgentCount} 个子任务")
            } else if (previous > 0) {
                stopAfterReply(service)
            }
        }

        fun subAgentCommand(args: Any?, reply: (Any?) -> Unit) {
            val service = instance
            val engine = service?.backgroundEngine
            if (service == null || engine == null) {
                reply(mapOf("ok" to false, "offline" to true, "error" to "后台服务未启动"))
                return
            }
            val finish = work.begin()
            engine.call("subAgent.command", args) { response ->
                if (!finish()) return@call
                val action = (args as? Map<*, *>)?.get("action")
                val accepted = (response as? Map<*, *>)?.get("ok") == true
                try {
                    reply(response)
                } finally {
                    // A successful delegation is followed by suspend, which
                    // hands off the service lifetime to the child count.
                    if (action != "meta" || !accepted) stopAfterReply(service)
                }
            }
        }

        private fun stopAfterReply(service: AgentChatService) {
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                if (instance === service && running && work.idle && pendingRestore == null) {
                    stop(service)
                }
            }
        }

        private fun dispatchChat(
            engine: AgentBackgroundEngine,
            task: Map<String, Any?>,
            reply: (Any?) -> Unit,
        ) {
            val service = instance ?: return
            val finish = work.begin()
            engine.call("startTask", task) { result ->
                if (!finish()) return@call
                try {
                    reply(result)
                } finally {
                    if (subAgentCount > 0) setSubAgentCount(subAgentCount)
                    else stopAfterReply(service)
                }
            }
        }

        /**
         * **App 启动时补一次恢复**（2026-12-03）。
         *
         * 为什么需要：`am crash`/系统回收后，`START_STICKY` 不一定立刻把服务拉起来；
         * 用户重新打开 App 时如果没人触发 restore，任务就永远停在"执行中"的假象里。
         * 这里在主进程**前台**时（启动瞬间）检查存档，有待恢复任务就起服务 ——
         * 前台启动服务是合法的，不违反后台启动限制。
         */
        fun resumePendingIfAny(context: android.content.Context) {
            val pending = runCatching { AgentTaskStore(context).pending() }.getOrDefault(emptyList())
            if (pending.isEmpty()) return
            android.util.Log.i(
                "HERC-BGENGINE",
                "启动时发现待恢复任务 ${pending.size} 个：${pending.joinToString { it.taskId + "(" + it.status + ")" }}",
            )
            // ★ 必须用 ACTION_RESUME：`start()` 发的是"普通 intent"，
            //   而恢复派发只在 `intent == null`（系统重建）或 ACTION_RESUME 分支里，
            //   真机第一次接这个逻辑时就是因为用了 start() ⇒ 服务起来了但没人派发。
            runCatching {
                context.startForegroundService(
                    android.content.Intent(context, AgentChatService::class.java)
                        .setAction(ACTION_RESUME),
                )
            }
        }
        /** 暂停/恢复后台任务（UI 与通知栏共用）。 */
        fun pauseBackgroundTask() {
            instance?.backgroundEngine?.call("pauseTask", null)
        }

        /** 恢复后台任务执行（UI 与通知栏共用）。 */
        fun resumeBackgroundTask() {
            instance?.backgroundEngine?.call("resumeTask", null)
        }
        /**
         * 任务存档快照（诊断 + 任务中心）。
         *
         * **服务未跑时返回 null** —— 调用方回退到 `AgentTaskStore.snapshot()`，
         * 因为任务状态是持久化的，服务停着也必须能看历史（否则任务中心
         * 会在服务停止后显示"没有任务"，是假空）。
         */
        fun taskStoreSnapshot(): List<Map<String, Any?>>? {
            val svc = instance ?: return null
            return runCatching { svc.taskStore.snapshot() }.getOrDefault(emptyList())
        }
        /**
         * **用户确认后继续**（`needs_review` 的任务）（2026-12-03）。
         *
         * 语义：这是"我不知道上次那步有没有生效，你看过了，继续吧" ——
         * 因此仍然带上 `resumeFromStep/resumeLastTool` 让模型**先核对再继续**，
         * 但**绕过副作用安全门**（用户已经确认过）。
         *
         * 返回 false = 没交出去（服务没跑/任务不存在），如实失败。
         */
        fun resumeTaskById(taskId: String): Boolean {
            val svc = instance ?: return false
            val t = runCatching { svc.taskStore.find(taskId) }.getOrNull() ?: return false
            val taskJson = mapOf(
                "id" to t.taskId,
                "instruction" to t.instruction,
                "workspacePath" to t.workspacePath,
                "sessionId" to t.sessionId,
                "resumeFromStep" to t.step,
                "resumeLastTool" to t.message,
                "completedSteps" to t.completedSteps(),
                // 用户已确认 ⇒ 不再被副作用门拦下
                "userConfirmedResume" to true,
            )
            runCatching { svc.taskStore.markRunning(t.taskId) }
            return startBackgroundTask(taskJson)
        }
        /** 取消后台任务（交给后台 Engine 的 cancelTask）。 */
        fun cancelBackgroundTask() {
            instance?.backgroundEngine?.call("cancelTask", null)
        }
        /** 后台 Engine 是否就绪（排障/UI 显示用）。 */
        fun backgroundEngineReady(): Boolean = instance?.backgroundEngine?.dartReady == true

        /**
         * **把任务交给后台 Engine 执行**（2026-12-02）。
         *
         * 前提：Service 已经在跑（`running=true`）；调用方负责先启动 FGS。
         * 返回 false 表示"没交出去"（Engine 未就绪/服务没起），**不假装成功**。
         */
        fun startBackgroundTask(taskJson: Map<String, Any?>, onResult: ((Map<String, Any?>) -> Unit)? = null): Boolean {
            val svc = instance ?: run {
                onResult?.invoke(mapOf("ok" to false, "error" to "服务未运行"))
                return false
            }
            val engine = svc.backgroundEngine
            if (!running || engine == null || !engine.dartReady) {
                onResult?.invoke(mapOf("ok" to false, "error" to "后台 Engine 未就绪"))
                stopAfterReply(svc)
                return false
            }
            // ★ 先持久化再执行（方案 §5.2：关键状态先落盘，再执行有副作用的动作）
            val taskId = taskJson["id"]?.toString()?.trim().orEmpty()
            if (taskId.isEmpty()) {
                onResult?.invoke(mapOf("ok" to false, "error" to "任务缺少 id"))
                stopAfterReply(svc)
                return false
            }
            // ★ 2026-12-02（Phase 5 第二层）：任务一开始就排一次补偿检查
            //   —— 若服务后来被杀，15 分钟后会提醒用户点按恢复
            runCatching { AgentWatchdog.schedule(svc) }
            runCatching {
                svc.taskStore.upsertStart(
                    taskId = taskId,
                    instruction = taskJson["instruction"]?.toString().orEmpty(),
                    workspacePath = taskJson["workspacePath"]?.toString().orEmpty(),
                    sessionId = taskJson["sessionId"]?.toString(),
                )
            }
            dispatchChat(engine, taskJson) { res ->
                val result = (res as? Map<*, *>)?.entries?.associate { it.key.toString() to it.value }
                onResult?.invoke(result ?: mapOf("ok" to false))
            }
            return true
        }

        @Volatile
        var running: Boolean = false
            private set

        /** 返回聊天任务前台服务当前是否处于运行状态。 */
        fun isRunning(): Boolean = running

        /** run 开始时调用（App 在前台 ⇒ 允许启动 FGS）。 */
        fun start(context: Context, sessionId: String): Boolean {
            val sid = sessionId.trim()
            if (sid.isEmpty()) return false
            return try {
                // 新 run 开始 ⇒ 清掉上次"被系统停止"的标记（那次提示已经消费过）。
                runCatching {
                    context.getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                        .remove(KEY_PROCESS_KILLED)
                        .putString(KEY_ACTIVE_SESSION_ID, sid)
                        .apply()
                }
                context.startForegroundService(
                    Intent(context, AgentChatService::class.java)
                        .putExtra(EXTRA_TEXT, "正在处理你的请求…")
                        .putExtra(EXTRA_SESSION_ID, sid)
                )
                true
            } catch (_: Exception) {
                running = false
                false
            }
        }

        /** 每个步骤结束时更新通知文案（真实步骤，不是假进度）。 */
        fun update(context: Context, text: String): Boolean {
            if (!running) return false
            return runCatching {
                context.startService(
                    Intent(context, AgentChatService::class.java)
                        .putExtra(EXTRA_TEXT, text)
                )
                true
            }.getOrDefault(false)
        }

        /** run 结束（成功/失败/取消）时调用。 */
        fun stop(context: Context) {
            if (!work.idle || pendingRestore != null) return
            running = false
            runCatching {
                context.getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                    .remove(KEY_ACTIVE_SESSION_ID)
                    .apply()
            }
            runCatching { context.stopService(Intent(context, AgentChatService::class.java)) }
        }

        /** 读取当前正在后台执行任务的会话 id。 */
        fun activeSessionId(context: Context): String? = runCatching {
            context.getSharedPreferences(PREFS, MODE_PRIVATE)
                .getString(KEY_ACTIVE_SESSION_ID, null)
        }.getOrNull()

        /** 保存当前活跃的会话 id 到 SharedPreferences。 */
        private fun setActiveSessionId(context: Context, sessionId: String) {
            runCatching {
                context.getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                    .putString(KEY_ACTIVE_SESSION_ID, sessionId)
                    .apply()
            }
        }

        /**
         * **上次 run 是否被系统停止**（宿主打开 App 时读；读完应调 [consumeProcessKilled]）。
         *
         * 用于如实提示「上次任务被系统停止，可从进度继续」，**不假装任务还在跑**。
         */
        fun processKilled(context: Context): Boolean = runCatching {
            context.getSharedPreferences(PREFS, MODE_PRIVATE)
                .getBoolean(KEY_PROCESS_KILLED, false)
        }.getOrDefault(false)

        /** 被停止的时间戳（0 = 无记录）。 */
        fun processKilledAt(context: Context): Long = runCatching {
            context.getSharedPreferences(PREFS, MODE_PRIVATE).getLong(KEY_KILLED_AT, 0L)
        }.getOrDefault(0L)

        /** 提示消费后清标记（避免每次打开都提示）。 */
        fun consumeProcessKilled(context: Context) {
            runCatching {
                context.getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                    .remove(KEY_PROCESS_KILLED)
                    .apply()
            }
        }

        /**
         * **忽略电池优化引导**（只引导，不改系统设置）。
         *
         * 返回 false = 系统不支持该 Intent（调用方应显示人话说明，而不是静默失败）。
         */
        fun requestIgnoreBatteryOptimizations(context: Context): Boolean = runCatching {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
            val pm = context.getSystemService(POWER_SERVICE) as PowerManager
            if (pm.isIgnoringBatteryOptimizations(context.packageName)) return true
            context.startActivity(
                Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(android.net.Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        }.getOrDefault(false)

        /**
         * **OEM 自启引导数据**（只给数据，不自动跳转）。
         *
         * 返回 `厂商 → 人话路径`；宿主设置页按厂商显示对应文案。
         * 认不出厂商 ⇒ 返回通用文案（**不编造具体路径**）。
         */
        fun autostartGuide(): Pair<String, String> = oemGuide("autostart")
            ?: ("通用" to "设置 → 电池 → 找到 Heracles → 允许后台运行/不受限制（不同机型路径不同）")

        /**
         * **MIUI 保活三件套引导**（2026-11-02，V0.4 配套；`docs/INTERFACE.md` §N18.2）。
         *
         * [kind]：`autostart`（自启动）/ `backgroundPopup`（后台弹出界面）/
         * `lockScreenShow`（锁屏显示）。
         *
         * ## 只给数据，不自动跳转（契约红线）
         *
         * 返回 `厂商 → 人话路径`，UI 原样上屏。查不到的品牌给**通用兜底文案**
         * （明说"本品牌没有公开统一入口"），**不编造具体路径**；
         * 未知 [kind] ⇒ null（调用方给 `{ok:false}`）。
         */
        fun oemGuide(kind: String): Pair<String, String>? = when (kind) {
            "autostart" -> autostartGuideByBrand()
            "backgroundPopup" -> backgroundPopupGuide()
            "lockScreenShow" -> lockScreenShowGuide()
            else -> null
        }

        /** 设备品牌关键字（小写，BRAND + MANUFACTURER 双保险）。 */
        private fun brandKey(): String =
            (Build.BRAND + " " + Build.MANUFACTURER).lowercase()

        /** 判断当前设备是否为小米或 Redmi 品牌。 */
        private fun isXiaomi(): Boolean =
            brandKey().contains("xiaomi") || brandKey().contains("redmi")

        /** 按设备品牌返回对应的自启动设置引导路径文案。 */
        private fun autostartGuideByBrand(): Pair<String, String> {
            val brand = brandKey()
            return when {
                brand.contains("xiaomi") || brand.contains("redmi") ->
                    "小米/Redmi" to "设置 → 应用设置 → 应用管理 → Heracles → 自启动（允许）"
                brand.contains("huawei") || brand.contains("honor") ->
                    "华为/荣耀" to "设置 → 应用 → 应用启动管理 → Heracles → 手动管理（允许自启动）"
                brand.contains("oppo") || brand.contains("realme") ->
                    "OPPO/realme" to "设置 → 电池 → 应用耗电管理 → Heracles → 允许后台运行"
                brand.contains("vivo") || brand.contains("iqoo") ->
                    "vivo/iQOO" to "设置 → 电池 → 后台耗电管理 → Heracles → 允许后台高耗电"
                brand.contains("samsung") ->
                    "三星" to "设置 → 电池 → 后台使用限制 → 把 Heracles 加入「永不休眠」"
                else -> "通用" to "设置 → 电池 → 找到 Heracles → 允许后台运行/不受限制（不同机型路径不同）"
            }
        }

        /**
         * 「后台弹出界面」引导 —— **只有小米公开了统一入口**。
         *
         * 其它品牌各走各的（有的根本没有这个开关）⇒ 给通用兜底并**明说**，
         * 不编一条看似具体的路径把用户带丢。
         */
        private fun backgroundPopupGuide(): Pair<String, String> =
            if (isXiaomi()) {
                "小米/Redmi" to "设置 → 应用设置 → 应用管理 → Heracles → 其他权限 → 后台弹出界面（允许）"
            } else {
                "通用" to "本品牌没有公开统一的「后台弹出界面」入口；" +
                    "请到 系统设置 → 应用 → Heracles → 权限/其他权限 里查找" +
                    "（找不到说明该品牌不需要此开关）"
            }

        /** 「锁屏显示」引导 —— 同上，只有小米公开了统一入口。 */
        private fun lockScreenShowGuide(): Pair<String, String> =
            if (isXiaomi()) {
                "小米/Redmi" to "设置 → 应用设置 → 应用管理 → Heracles → 其他权限 → 锁屏显示（允许）"
            } else {
                "通用" to "本品牌没有公开统一的「锁屏显示」入口；" +
                    "请到 系统设置 → 应用 → Heracles → 权限/其他权限 里查找" +
                    "（多数品牌无需此开关）"
            }

        /**
         * **保活状态聚合查询**（2026-11-02，V0.4 配套；`docs/INTERFACE.md` §N18.1）。
         *
         * ## 查不到就 false/null + note，不编数据
         *
         * · `foregroundServiceRunning`：[running] 真实位；读取异常 ⇒ false + note；
         * · `batteryIgnored`：`PowerManager.isIgnoringBatteryOptimizations` 真实值；
         *   异常 ⇒ false + note（**不把"读不到"当"没忽略"** —— note 里写明原因）；
         * · `batteryNote`：小米/Redmi 且已忽略时必须提醒 **MIUI 口径差异** ——
         *   省电策略「无限制」≠ 系统电池优化白名单（真机实测：MIUI 显示"无限制"
         *   但 isIgnoring=false），防止用户以为开了无限制就等于进了白名单；
         * · `autostart`：当前品牌自启动路径（通用兜底，不编路径）。
         */
        fun keepaliveStatus(context: Context): Map<String, Any?> {
            var note: String? = null

            val fs = runCatching { running }.getOrElse {
                note = "无法读取前台服务状态（${it.javaClass.simpleName}）"
                false
            }

            val battery = runCatching {
                val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
                pm.isIgnoringBatteryOptimizations(context.packageName)
            }.getOrElse {
                note = "无法读取电池优化状态（${it.javaClass.simpleName}）"
                false
            }

            if (battery && isXiaomi() && note == null) {
                note = "MIUI 口径提醒：省电策略里的「无限制」≠ 系统电池优化白名单，" +
                    "两者是不同开关；本状态只反映后者。"
            }

            val (brand, path) = autostartGuideByBrand()
            return mapOf(
                "ok" to true,
                "foregroundServiceRunning" to fs,
                "batteryIgnored" to battery,
                "batteryNote" to note,
                "autostart" to mapOf("brand" to brand, "path" to path),
            )
        }
    }
}

