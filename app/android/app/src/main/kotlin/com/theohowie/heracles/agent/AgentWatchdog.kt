package com.theohowie.heracles.agent

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.util.Log
import com.theohowie.heracles.MainActivity
import com.theohowie.heracles.bridge.AgentChatService

/**
 * **恢复补偿调度**（2026-12-02，Phase 5 的"第二层"）。
 *
 * ## 它补的是哪一层
 *
 * 第一层（已实现）：进程被回收 ⇒ `START_STICKY` 重建服务 ⇒ 读存档恢复任务。
 * 但第一层**不保证发生**：系统可能不再重建服务（内存压力、厂商策略），
 * 或者重建发生在很久以后。方案 §六要求第二层"持久化补偿"：
 * 定期检查"还有没有没跑完的任务"，必要时**提醒用户**。
 *
 * ## 为什么用 AlarmManager 而不是 WorkManager
 *
 * WorkManager 要新增 `androidx.work` 依赖（本仓库加依赖要走决策记录），
 * 而自动化调度已经用 AlarmManager（`AutomationScheduler`）——
 * 单次 RTC_WAKEUP 闹钟足够表达"15 分钟后检查一次"，零新依赖。
 *
 * ## 为什么是"提醒"而不是"自己在后台把服务拉起来"
 *
 * Android 12+ 禁止后台静默启动前台服务。能做的是**用户点一下**：
 * 通知里的动作是 `startService`（用户交互 ⇒ 合法），点开即恢复。
 * 这正是方案里写的"必要时通知用户点击恢复"。
 */
object AgentWatchdog {

    private const val TAG = "HERC-WATCHDOG"
    private const val CHANNEL_ID = "heracles_agent_watchdog"
    private const val NOTIFICATION_ID = 2002
    private const val REQUEST_CODE = 71

    /** 检查动作（Receiver 识别用）。 */
    const val ACTION_CHECK = "heracles.agent.WATCHDOG_CHECK"

    /** 默认检查延迟：15 分钟（系统闹钟允许的最小量级之上，避免频繁唤醒）。 */
    const val DEFAULT_DELAY_MS = 15L * 60L * 1000L

    /** 安排一次性检查（幂等：重复调用会替换上一个）。 */
    fun schedule(context: Context, delayMs: Long = DEFAULT_DELAY_MS) {
        runCatching {
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val at = SystemClock.elapsedRealtime() + delayMs
            val pi = checkIntent(context)
            // 用 setAndAllowWhileIdle：Doze 下也能响（补偿检查本身就该越过 Doze）
            am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi)
            Log.i(TAG, "已安排恢复补偿检查：${delayMs / 1000}s 后")
        }.onFailure { Log.w(TAG, "安排补偿检查失败：${it.message}") }
    }

    /** 取消已安排的恢复补偿检查闹钟。 */
    fun cancel(context: Context) {
        runCatching {
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.cancel(checkIntent(context))
            Log.i(TAG, "已取消恢复补偿检查")
        }
    }

    /** 构造触发补偿检查广播接收器的 PendingIntent。 */
    private fun checkIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        REQUEST_CODE,
        Intent(context, AgentWatchdogReceiver::class.java).setAction(ACTION_CHECK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /**
     * **执行一次检查**（Receiver 与排障入口都调这里）。
     *
     * 规则（方案 §六"任务恢复时的规则"）：
     * · 服务在跑 ⇒ 什么都不做（第一层正在工作）；
     * · 没有 pending 任务 ⇒ 什么都不做；
     * · 有 pending 任务且服务没跑 ⇒ 发通知提醒用户点按恢复（**不假装已经恢复**）。
     *
     * 返回 true = 发出了一条通知。
     */
    fun check(context: Context): Boolean {
        if (AgentChatService.isRunning()) {
            Log.i(TAG, "检查：服务在跑，不需要补偿")
            return false
        }
        val store = AgentTaskStore(context)
        val pending = runCatching { store.pending() }.getOrDefault(emptyList())
        // ★ 2026-12-02：副作用工具被拦下的任务（needs_review）也要提醒 ——
        //   它不是"还该跑"，而是"等你确认才能继续"。
        val needsReview = runCatching {
            store.all().filter { it.status == "needs_review" }
        }.getOrDefault(emptyList())
        if (pending.isEmpty() && needsReview.isEmpty()) {
            Log.i(TAG, "检查：没有待恢复任务")
            return false
        }
        val t = pending.firstOrNull() ?: needsReview.first()
        Log.i(TAG, "检查：有未完成任务 task=${t.taskId} status=${t.status} step=${t.step}")
        return runCatching { notify(context, t) }.getOrDefault(false)
    }

    /** 发送待恢复或待确认任务的系统通知提醒。 */
    private fun notify(context: Context, task: AgentTaskStore.StoredTask): Boolean {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "任务恢复提醒", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        // 用户点按 ⇒ startService（用户交互 ⇒ 合法恢复前台服务）
        val resume = PendingIntent.getService(
            context,
            REQUEST_CODE + 1,
            Intent(context, AgentChatService::class.java)
                .setAction(AgentChatService.ACTION_RESUME),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = PendingIntent.getActivity(
            context,
            REQUEST_CODE + 2,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stepText = if (task.step > 0) "（进行到第 ${task.step} 步）" else ""
        // ★ 2026-12-02：副作用被拦下的任务（needs_review）文案不同 ——
        //   它不是"还差一步没跑完"，而是"等你确认才能继续"。
        val isReview = task.status == "needs_review"
        val title = if (isReview) "有操作需要你确认" else "有任务还没跑完"
        val body = if (isReview) {
            task.error ?: task.message ?: "上次中断前的操作可能已经生效，确认后再继续。"
        } else {
            "上次执行被系统中断$stepText，点这里继续"
        }
        val n: Notification = Notification.Builder(context, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentIntent(open)
            .setAutoCancel(true)
            .addAction(0, if (isReview) "查看" else "继续", resume)
            .build()
        nm.notify(NOTIFICATION_ID, n)
        return true
    }

    /** 清掉恢复提醒（任务已经跑起来时调用）。 */
    fun clearNotification(context: Context) {
        runCatching {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(NOTIFICATION_ID)
        }
    }
}

/** 闹钟触发的 Receiver：只做一次检查（进程可能因此按需冷启动）。 */
class AgentWatchdogReceiver : BroadcastReceiver() {
    /** 接收定时检查广播并触发待恢复任务检查。 */
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != AgentWatchdog.ACTION_CHECK) return
        runCatching { AgentWatchdog.check(context) }
            .onFailure { Log.w("HERC-WATCHDOG", "补偿检查异常：${it.message}") }
    }
}
