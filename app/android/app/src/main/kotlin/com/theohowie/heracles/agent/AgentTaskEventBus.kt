package com.theohowie.heracles.agent

import android.util.Log

/**
 * **后台任务事件 → UI 进程内的广播**（2026-12-02，方案 §二.3 的"原生层中转"）。
 *
 * ## 为什么可以在内存里广播
 *
 * 方案提醒过：两个 FlutterEngine 的 BinaryMessenger 不同，通道**不能互相收到**。
 * 但**同一进程**里，Kotlin 是共同的中转站：后台 Engine 的 Dart 把事件发到
 * `heracles/agent_runtime`（Service 收），Service 再通过本对象广播出去，
 * UI Engine 的 `EventChannel('heracles/agent_bg_events')` 订阅即可。
 *
 * ## 为什么事件不直接推给 UI Engine
 *
 * UI Engine 可能还没起来（冷启动/后台执行）—— 订阅者为空时**静默丢弃**是正确的：
 * 权威状态在 `AgentTaskStore`（持久化），UI 起来后用 `agentBg.status` 拉一次即可。
 * 事件只是"实时进度"的增强，丢了不影响正确性。
 *
 * ⚠️ 只在**同一进程**内有效。若将来把 Service 拆到 `:agent` 进程，
 * 这层必须改成 Binder/AIDL 或本地广播。
 */
object AgentTaskEventBus {

    private const val TAG = "HERC-BGEVENTS"

    /** 订阅者（UI 的 EventChannel handler 会注册/注销）。 */
    private val listeners = mutableListOf<(Map<String, Any?>) -> Unit>()
    private val lock = Any()

    /** 注册后台任务事件的内存订阅者。 */
    fun addListener(listener: (Map<String, Any?>) -> Unit) {
        synchronized(lock) { listeners.add(listener) }
    }

    /** 注销后台任务事件的内存订阅者。 */
    fun removeListener(listener: (Map<String, Any?>) -> Unit) {
        synchronized(lock) { listeners.remove(listener) }
    }

    /** 广播一个任务事件（无订阅者时丢弃，不报错）。 */
    fun emit(event: Map<String, Any?>) {
        val snapshot = synchronized(lock) { listeners.toList() }
        if (snapshot.isEmpty()) {
            Log.d(TAG, "无 UI 订阅者，事件丢弃（权威状态在 AgentTaskStore）：${event["kind"]}")
            return
        }
        snapshot.forEach { l ->
            runCatching { l(event) }
                .onFailure { Log.w(TAG, "事件投递失败：${it.message}") }
        }
    }

    /** 当前订阅者数量（排障用）。 */
    fun listenerCount(): Int = synchronized(lock) { listeners.size }

    /**
     * **清空所有订阅者**（2026-12-02）。
     *
     * 为什么必须有：Flutter Engine 被销毁/重建时，`EventChannel` 的 `onCancel`
     * **不保证被调用**（FlutterJNI 整体 detach 时不会回一次 onCancel）。
     * 旧 sink 留在列表里，之后每次 emit 都会往一个已经 detach 的引擎发消息：
     * 真机日志是 `FlutterJNI: … detached … Could not send. Channel:
     * heracles/agent_bg_events` —— 看起来像"事件通道坏了"，其实是发给了死 sink。
     *
     * 调用时机：每次 `configureFlutterEngine`（新引擎）与 Activity `onDestroy`。
     */
    fun reset() {
        synchronized(lock) {
            if (listeners.isNotEmpty()) {
                Log.i(TAG, "清空 ${listeners.size} 个旧订阅者（引擎重建/销毁）")
            }
            listeners.clear()
        }
    }
}
