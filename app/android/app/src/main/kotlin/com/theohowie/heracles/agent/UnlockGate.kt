package com.theohowie.heracles.agent

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.PowerManager
import android.util.Log

/**
 * **锁屏等待 / 解锁恢复**（2026-12-03，方案 §四.2、§五状态表里的 `WAITING_FOR_UNLOCK`）。
 *
 * ## 为什么用"账本"判断，而不是猜任务类型
 *
 * 方案要求：Accessibility 自动化 / 需要屏幕交互的操作在锁屏时应标 `WAITING_FOR_UNLOCK`，
 * 等解锁后再继续 —— 不要为了跑任务去绕过锁屏。
 *
 * 但我们**不能**从 instruction 猜"这个任务是不是要点屏幕"（猜错会把纯 LLM 任务也停掉，
 * 而锁屏继续跑正是用户要的）。所以这里用**已发生的事实**判断：
 * 账本（`AgentTaskStore.stepsJson`）里出现过 `phone.*` 工具 ⇒ 这个任务确实在操作屏幕。
 *
 * ## 触发点
 *
 * 只在**恢复**时才拦：新任务首跑时账本为空（前面通常是 LLM 调用，锁屏也能跑），
 * 等它真的走到 phone.* 工具时再触发停/等成本更高；恢复时拦最划算，也最安全。
 *
 * 解锁后：`ACTION_USER_PRESENT` → 回调让 Service 走 ACTION_RESUME 重新派发
 * （仍然带中断点与账本，模型会先核对再继续）。
 */
object UnlockGate {
    private const val TAG = "HERC-BGUNLOCK"
    private var receiver: BroadcastReceiver? = null

    /** 台账里出现过的、需要屏幕的工具前缀。 */
    private val SCREEN_TOOLS = listOf("phone.")

    /** 屏幕是否**锁着**（不可交互）。 */
    fun isLocked(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return !pm.isInteractive
    }

    /**
     * 这份账本是否说明"任务需要屏幕"。
     *
     * 只看工具名前缀（`phone.tap/phone.swipe/phone.type/phone.open_app/...`）——
     * 与 Dart 侧 `kSideEffectfulTools` 的 phone.* 口径一致。
     */
    fun needsScreen(task: AgentTaskStore.StoredTask): Boolean {
        val steps = runCatching { task.completedSteps() }.getOrDefault(emptyList())
        return steps.any { s ->
            val tool = (s["tool"] as? String).orEmpty().lowercase()
            SCREEN_TOOLS.any { tool.startsWith(it) }
        }
    }

    /**
     * 是否应当**停下等解锁**：屏幕锁着 + 任务需要屏幕。
     *
     * 返回 true 时调用方应把任务标成 `waiting_for_unlock`（不再派发）。
     */
    fun shouldWait(context: Context, task: AgentTaskStore.StoredTask): Boolean {
        val locked = isLocked(context)
        val needs = needsScreen(task)
        if (locked && needs) {
            Log.i(TAG, "任务 ${task.taskId} 需要屏幕但设备已锁屏 ⇒ 等待解锁")
        }
        return locked && needs
    }

    /**
     * 注册解锁监听（幂等）。收到 `ACTION_USER_PRESENT` 后回调一次并自动注销。
     */
    fun registerUnlockListener(context: Context, onUnlocked: () -> Unit) {
        if (receiver != null) return
        val r = object : BroadcastReceiver() {
            /** 监听设备解锁广播，注销自身并触发恢复回调。 */
            override fun onReceive(ctx: Context?, intent: Intent?) {
                if (intent?.action != Intent.ACTION_USER_PRESENT) return
                Log.i(TAG, "设备已解锁 ⇒ 继续被暂停的任务")
                unregister(context)
                runCatching { onUnlocked() }
            }
        }
        val filter = IntentFilter(Intent.ACTION_USER_PRESENT)
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(r, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(r, filter)
            }
            receiver = r
            Log.i(TAG, "已注册解锁监听")
        }.onFailure { Log.w(TAG, "注册解锁监听失败：${it.message}") }
    }

    /** 注销已注册的设备解锁广播接收器。 */
    fun unregister(context: Context) {
        val r = receiver ?: return
        receiver = null
        runCatching { context.unregisterReceiver(r) }
            .onFailure { Log.w(TAG, "注销解锁监听失败：${it.message}") }
    }
}
