package com.theohowie.heracles.bridge

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/**
 * **自动化任务调度器**（V0.4 T1-5，2026-11-02）—— 用 **AlarmManager**（Android 内置，
 * 无新依赖）做真实定时；触发后**不假装跑了 agent**，而是：
 *
 * 1. 发一条"任务到点了"通知（用户可点进来）；
 * 2. 写 `pending_automation` 标记（App 打开时由 Dart 侧真正发起 run）。
 *
 * ## 为什么不直接在这里跑 agent
 *
 * agent 在 **Dart/Flutter 侧**（`LocalAgentExecutor`），Kotlin 服务里没有它。
 * 硬在 Receiver 里跑等于再造一个执行栈（两套真相）。所以这里只做**可靠触发**，
 * 执行由 App 前台完成 —— 与 T0-2 的"进程被杀 → checkpoint 恢复"同一思路：
 * **不假装**、可恢复。
 *
 * ## 进程死可恢复
 *
 * 任务清单持久化在 SharedPreferences（JSON）；AlarmManager 的 `setRepeating`
 * 在重启后失效 ⇒ 开机时 `BootReceiver` 重新注册（见 [BootReceiver]）。
 */
object AutomationScheduler {
    private const val PREFS = "heracles_automation"
    private const val KEY_TASKS = "tasks"
    private const val KEY_PENDING = "pending"

    /** 保存/更新任务清单（JSON 字符串，由 Dart 侧生成）。 */
    fun saveTasks(context: Context, tasksJson: String): Boolean = runCatching {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY_TASKS, tasksJson).apply()
        rescheduleAll(context)
        true
    }.getOrDefault(false)

    /** 读取已保存的自动化任务清单 JSON 字符串。 */
    fun loadTasks(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_TASKS, "[]") ?: "[]"

    /** 取出并清空"到点待执行"的标记（App 打开时调用）。 */
    fun consumePending(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_PENDING, "[]") ?: "[]"
        prefs.edit().remove(KEY_PENDING).apply()
        return raw
    }

    /** 按已保存的任务清单重新注册所有闹钟。 */
    fun rescheduleAll(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val tasks = runCatching { JSONArray(loadTasks(context)) }.getOrElse { JSONArray() }
        for (i in 0 until tasks.length()) {
            val t = tasks.optJSONObject(i) ?: continue
            if (!t.optBoolean("enabled", true)) continue
            val id = t.optString("id", "")
            if (id.isBlank()) continue
            // ★ 2026-11-17：Dart 已按 cron/interval 算好**未来 N 次**触发时间。
            //   有 nextRunAtsMs 就按它注册一次性闹钟；没有才回落到旧的周期闹钟。
            val nextAts = t.optJSONArray("nextRunAtsMs")
            if (nextAts != null && nextAts.length() > 0) {
                registerOneShots(context, am, id, nextAts)
                continue
            }
            val minutes = t.optInt("intervalMinutes", 0)
            if (t.optString("schedule", "interval") != "interval" || minutes <= 0) {
                // 既没有时间表也不是合法 interval ⇒ 不注册（不假装支持）
                continue
            }
            registerInterval(context, am, id, minutes)
        }
    }

    /** 每个任务最多排多少个一次性闹钟（与 Dart 侧 horizon 对齐，留余量）。 */
    private const val ONE_SHOT_SLOTS = 8

    /** 计算指定任务与槽位对应的一次性闹钟请求码。 */
    private fun requestCodeFor(id: String, slot: Int): Int = id.hashCode() * 31 + slot

    /**
     * 按 Dart 算好的时间戳注册**一次性**闹钟。
     *
     * · 未来时间 ⇒ `setAndAllowWhileIdle`（无需精确闹钟权限）；
     * · **已过期**时间（设备关机/App 久未打开）⇒ 只补一次"立即触发"，不把过去的
     *   每一拍都堆出来（那会一次炸出多条 pending）。
     */
    private fun registerOneShots(
        context: Context,
        am: AlarmManager,
        id: String,
        ats: JSONArray,
    ) {
        val now = System.currentTimeMillis()
        var catchUpScheduled = false
        for (i in 0 until ats.length()) {
            val ts = ats.optLong(i, 0L)
            if (ts <= 0L) continue
            val whenMs = if (ts <= now) {
                if (catchUpScheduled) continue
                catchUpScheduled = true
                now + 1_000L
            } else {
                ts
            }
            val pi = PendingIntent.getBroadcast(
                context,
                requestCodeFor(id, i),
                Intent(context, AutomationReceiver::class.java)
                    .putExtra("taskId", id)
                    .setAction(ACTION_FIRE),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenMs, pi)
        }
    }

    /** 按固定分钟间隔注册不精确周期闹钟。 */
    private fun registerInterval(
        context: Context,
        am: AlarmManager,
        id: String,
        minutes: Int,
    ) {
        val pi = PendingIntent.getBroadcast(
            context,
            id.hashCode(),
            Intent(context, AutomationReceiver::class.java)
                .putExtra("taskId", id)
                .setAction(ACTION_FIRE),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val intervalMs = minutes.toLong() * 60_000L
        // ★ setInexactRepeating：不需要精确到毫秒，且省电（Android 官方推荐用于周期任务）；
        //   精确闹钟需要 SCHEDULE_EXACT_ALARM 权限，不该为一个后台提醒去要。
        am.setInexactRepeating(
            AlarmManager.RTC_WAKEUP,
            System.currentTimeMillis() + intervalMs,
            intervalMs,
            pi,
        )
    }

    /** 取消所有已持久化自动化任务对应的闹钟。 */
    fun cancelAll(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val tasks = runCatching { JSONArray(loadTasks(context)) }.getOrElse { JSONArray() }
        for (i in 0 until tasks.length()) {
            val id = tasks.optJSONObject(i)?.optString("id", "") ?: continue
            if (id.isBlank()) continue
            // 一次性闹钟按槽位注册 ⇒ 取消时要把所有槽位一起撤掉
            for (slot in 0 until ONE_SHOT_SLOTS) {
                val piSlot = PendingIntent.getBroadcast(
                    context,
                    requestCodeFor(id, slot),
                    Intent(context, AutomationReceiver::class.java).setAction(ACTION_FIRE),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                am.cancel(piSlot)
            }
            val pi = PendingIntent.getBroadcast(
                context,
                id.hashCode(),
                Intent(context, AutomationReceiver::class.java).setAction(ACTION_FIRE),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            am.cancel(pi)
        }
    }

    const val ACTION_FIRE = "com.theohowie.heracles.AUTOMATION_FIRE"
}

/** **到点触发**：发通知 + 写 pending 标记（**不假装跑了 agent**）。 */
class AutomationReceiver : BroadcastReceiver() {
    /** 接收定时任务到点广播，记录待执行标记并弹出提醒通知。 */
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AutomationScheduler.ACTION_FIRE) return
        val taskId = intent.getStringExtra("taskId").orEmpty()
        if (taskId.isBlank()) return
        runCatching {
            val prefs = context.getSharedPreferences("heracles_automation", Context.MODE_PRIVATE)
            val old = prefs.getString("pending", "[]") ?: "[]"
            val arr = runCatching { JSONArray(old) }.getOrElse { JSONArray() }
            arr.put(taskId)
            prefs.edit().putString("pending", arr.toString()).apply()
        }
        // 通知：告诉用户"有个定时任务到点了"，点进来由 App 执行
        runCatching {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as android.app.NotificationManager
            if (nm.getNotificationChannel("heracles_automation") == null) {
                nm.createNotificationChannel(
                    android.app.NotificationChannel(
                        "heracles_automation",
                        "定时任务",
                        android.app.NotificationManager.IMPORTANCE_DEFAULT,
                    )
                )
            }
            val open = PendingIntent.getActivity(
                context,
                4,
                Intent(context, com.theohowie.heracles.MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val n = android.app.Notification.Builder(context, "heracles_automation")
                .setContentTitle("定时任务到点了")
                .setContentText("打开 Heracles 继续执行（任务 id: $taskId）")
                .setSmallIcon(android.R.drawable.stat_notify_sync)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            nm.notify(2003, n)
        }
    }
}

/** **开机重注册**：AlarmManager 的周期闹钟在重启后失效。 */
class AutomationBootReceiver : BroadcastReceiver() {
    /** 监听设备开机完成广播并重新注册所有自动化任务闹钟。 */
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        runCatching { AutomationScheduler.rescheduleAll(context) }
    }
}
