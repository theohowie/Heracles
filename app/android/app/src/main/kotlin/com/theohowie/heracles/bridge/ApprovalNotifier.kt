package com.theohowie.heracles.bridge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import com.theohowie.heracles.MainActivity

/**
 * **审批/提问提醒通知**（2026-11-26，用户裁定）。
 *
 * ## 为什么需要它
 *
 * 小岛现在**只在操控手机时才出现**（用户反馈："我不是操控手机的任务，这个小岛也会出现"）。
 * 那么非手机任务（写代码/读文档）里模型要审批时，用户切到别的 App 就完全不知道
 * 有东西在等他 —— 任务就干等着直到 5 分钟超时。
 *
 * ⇒ 这类等待用**本地通知**提醒（`IMPORTANCE_HIGH`，会浮出横幅），点一下回到 App 审批。
 *
 * ## 为什么不用云推送
 *
 * 用户明确要求"不依靠手机厂商云推送"。本地通知由 App 自己发，
 * 但**后台被杀就发不出来** —— 所以配套要求「允许耗电无限制」（见
 * [BatteryExemption]），两者是同一件事的两半。
 */
object ApprovalNotifier {

    const val CHANNEL_ID = "heracles_approval"
    const val ACTION_DECISION = "com.theohowie.heracles.APPROVAL_DECISION"
    const val EXTRA_CALL_ID = "callId"
    const val EXTRA_DECISION = "decision"

    /** 固定通知 id：同一时刻只该有一条待审批提醒（新审批覆盖旧的）。 */
    private const val NOTIFY_ID = 3101

    /** 确保审批提醒高优先级通知渠道已创建。 */
    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "需要你审批",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "模型要执行敏感操作时提醒你回来批准"
                enableVibration(true)
            },
        )
    }

    /**
     * 发一条"需要你审批"的提醒。
     *
     * @param callId 审批调用 id（同一 id 覆盖，避免堆一串）
     * @param title  一句话标题（不含敏感原文）
     * @param body   说明（同样不复述密码/验证码/聊天正文）
     */
    @Suppress("MissingPermission")
    fun notifyNeeded(ctx: Context, callId: String, title: String, body: String): Boolean {
        return runCatching {
            ensureChannel(ctx)
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return false
            val open = PendingIntent.getActivity(
                ctx,
                callId.hashCode(),
                Intent(ctx, Class.forName("com.theohowie.heracles.MainActivity")).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    )
                },
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            /** 构造通知栏快捷审批按钮的广播 PendingIntent。 */
            fun actionIntent(decision: String, reqCode: Int): PendingIntent {
                val intent = Intent(ctx, ApprovalActionReceiver::class.java).apply {
                    action = ACTION_DECISION
                    putExtra(EXTRA_CALL_ID, callId)
                    putExtra(EXTRA_DECISION, decision)
                }
                return PendingIntent.getBroadcast(
                    ctx,
                    reqCode,
                    intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
            }

            val allowAction = Notification.Action.Builder(
                Icon.createWithResource(ctx, android.R.drawable.ic_menu_send),
                "允许一次",
                actionIntent("once", callId.hashCode() * 31 + 1),
            ).build()
            val denyAction = Notification.Action.Builder(
                Icon.createWithResource(ctx, android.R.drawable.ic_menu_close_clear_cancel),
                "拒绝",
                actionIntent("deny", callId.hashCode() * 31 + 2),
            ).build()

            val n = Notification.Builder(ctx, CHANNEL_ID)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setSmallIcon(android.R.drawable.stat_notify_chat)
                .setContentIntent(open)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_REMINDER)
                .addAction(allowAction)
                .addAction(denyAction)
                .build()
            nm.notify(NOTIFY_ID, n)
            true
        }.getOrDefault(false)
    }

    /** 审批已处理 / 任务结束 ⇒ 收掉提醒（别在通知栏留死入口）。 */
    fun clear(ctx: Context) {
        runCatching {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return
            nm.cancel(NOTIFY_ID)
        }
    }
}

/**
 * 通知栏快捷审批按钮接收器（允许一次 / 拒绝）。
 *
 * 用户在微信或其他应用里直接点通知栏按钮即可完成审批，无需切回 App；
 * 决策经 [MainActivity.dispatchIslandAction] 走现有 `gateDecision` 通道回传 Dart。
 */
class ApprovalActionReceiver : BroadcastReceiver() {
    /** 接收通知栏快捷审批广播并回传用户的审批决策。 */
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != ApprovalNotifier.ACTION_DECISION) return
        val callId = intent.getStringExtra(ApprovalNotifier.EXTRA_CALL_ID)?.trim().orEmpty()
        val decision = intent.getStringExtra(ApprovalNotifier.EXTRA_DECISION)?.trim().orEmpty()
        ApprovalNotifier.clear(context)
        if (callId.isEmpty() || decision.isEmpty()) return
        MainActivity.dispatchIslandAction(
            mapOf(
                "action" to "gateDecision",
                "gateId" to callId,
                "value" to decision,
            ),
        )
    }
}

/**
 * **电池优化白名单**（`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`）。
 *
 * ## 为什么它是"刚进 App 就要做的授权"
 *
 * 用户原话：「为了保证不被杀后台且不依靠手机厂商云推送通知，就需要允许耗电无限制。
 * 这也是用户刚进去就要开始的授权操作」。
 *
 * 逻辑链：后台长任务 + 本地通知提醒 ⇒ 进程被杀就全都失效 ⇒ 需要电池白名单。
 * 这是**本地通知方案的前提**，不是可选项。
 *
 * ## 诚实性
 *
 * `isIgnoringBatteryOptimizations` 是系统真值；申请用
 * `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`（带包名）。
 * 部分 ROM 会忽略该 intent —— 所以 [requestIntent] 返回 null 时调用方要
 * 引导用户去「电池 → 应用 → 无限制」手动开，**不许假装成功**。
 */
object BatteryExemption {

    /** 查询当前应用是否已加入系统电池优化白名单。 */
    fun isExempt(ctx: Context): Boolean = runCatching {
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
            ?: return false
        pm.isIgnoringBatteryOptimizations(ctx.packageName)
    }.getOrDefault(false)

    /** 系统"忽略电池优化"申请页（带本包名）。ROM 不支持时返回 null。 */
    fun requestIntent(ctx: Context): Intent? = runCatching {
        Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = android.net.Uri.parse("package:${ctx.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }.getOrNull()

    /** 退路：电池优化总列表（用户手动找本 App）。 */
    fun settingsIntent(): Intent =
        Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
}