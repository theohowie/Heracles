package com.theohowie.heracles.agent

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant

/**
 * **后台 Agent 的独立 FlutterEngine**（2026-12-02，双 Engine 架构 Phase 2）。
 *
 * ## 为什么需要第二个 Engine
 *
 * 现有执行循环跑在 **UI Engine** 的 Dart Isolate 里：用户切后台、系统回收 UI
 * 进程时，任务跟着一起没了（真机实验：切后台本身没断，但长请求被网关掐断 /
 * 进程被回收后任务就废了）。
 *
 * 目标架构：
 * ```
 * FlutterEngine #1（UI）      FlutterEngine #2（本类，后台执行）
 *        │                               │
 *        └── Kotlin FrontService（生命周期 + 通知）──┘
 * ```
 *
 * 关键点（全部来自用户带来的方案）：
 * 1. 后台 **不复用 UI 的 `main()`**，用独立 entrypoint：`agentBackgroundMain`
 *    （见 `lib/background/agent_background_entry.dart`）；
 * 2. 两个 Engine 各有独立 Isolate，**普通 Dart 对象不能共享** ⇒ 只走通道；
 * 3. 任务状态以**持久化**为准（现有会话 JSONL + 检查点行），不以任一 Engine
 *    的内存为准；
 * 4. Engine 的创建/销毁**只由 Service 统一管理**（本类不自己决定生死）。
 *
 * ## 插件注册
 *
 * 后台 Isolate 也要读设置、写文件 ⇒ 必须注册插件（`shared_preferences` /
 * secure storage 等）。用 `GeneratedPluginRegistrant` 一次性注册，
 * **不要**在主 Engine 与后台 Engine 上各自手工 add 同一个插件。
 *
 * ## 通道
 *
 * | 通道 | 方向 | 用途 |
 * |---|---|---|
 * | `heracles/agent_runtime` | 本类 → 后台 Dart | ping / startTask / pause / resume / cancel / restore |
 * | `heracles/agent_runtime` | 后台 Dart → 本类 | backgroundEngineReady / taskEvent |
 *
 * ⚠️ 两个 Engine 的 BinaryMessenger **不同**：UI Engine 里注册的通道，
 * 后台 Engine 收不到；反之亦然。所以本类必须自己注册一份。
 */
class AgentBackgroundEngine(private val context: Context) {

    companion object {
        private const val TAG = "HERC-BGENGINE"
        const val CHANNEL = "heracles/agent_runtime"
        private const val ENTRYPOINT = "agentBackgroundMain"
    }

    private var engine: FlutterEngine? = null
    private var starting = false
    private var destroyed = false
    private var channel: MethodChannel? = null

    /// 后台 Engine 自己的原生桥接（fs/exec/memory/sandbox）—— 与 UI Engine 各一套
    private var bridges: BackgroundBridgeRegistrar? = null

    /** Engine 是否已创建（不代表 Dart 入口已就绪）。 */
    val isCreated: Boolean get() = engine != null

    /** 后台 Dart 是否报告过 `backgroundEngineReady`（真·就绪）。 */
    @Volatile
    var dartReady: Boolean = false
        private set

    /** 任务事件监听（Service 用它更新通知/数据库）。 */
    var onTaskEvent: ((Map<String, Any?>) -> Unit)? = null

    /**
     * 创建并启动后台 Engine（幂等：重复调用直接返回）。
     *
     * [onReady] 在 Dart 入口报告 ready 后回调（主线程）。
     */
    fun ensureStarted(onReady: (() -> Unit)? = null) {
        if (destroyed) return
        if (engine != null) {
            if (dartReady) onReady?.invoke() else if (onReady != null) pendingReady.add(onReady)
            return
        }
        if (onReady != null) pendingReady.add(onReady)
        if (starting) return
        starting = true

        // Flutter 的初始化是异步的：必须先 ensureInitializationComplete 再建 Engine，
        // 否则 release 下 findAppBundlePath 会拿到空值 ⇒ Engine 起来但入口找不到。
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(context)
        loader.ensureInitializationCompleteAsync(
            context,
            null,
            Handler(Looper.getMainLooper()),
        ) {
            starting = false
            if (destroyed) return@ensureInitializationCompleteAsync
            runCatching { startEngine(loader.findAppBundlePath()) }
                .onFailure {
                    Log.e(TAG, "后台 Engine 启动失败：${it.message}", it)
                }
        }
    }

    /** 初始化并创建后台 FlutterEngine，注册插件与桥接通道后执行后台 Dart 入口。 */
    private fun startEngine(bundlePath: String?) {
        if (engine != null) return
        val e = FlutterEngine(context)
        // 插件：后台 Isolate 也要能读设置/写文件。
        runCatching { GeneratedPluginRegistrant.registerWith(e) }
            .onFailure { Log.w(TAG, "插件注册失败（后台能力会受限）：${it.message}") }

        // ★ 后台 Engine 的独立 BinaryMessenger：必须自己注册设备通道，
        //   否则执行器读会话/跑命令/用沙箱全都会 MissingPluginException。
        bridges = BackgroundBridgeRegistrar(context).also { it.register(e) }

        val ch = MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler(::handleDartCall)
        channel = ch

        val entrypoint = DartExecutor.DartEntrypoint(bundlePath ?: "", ENTRYPOINT)
        Log.i(TAG, "调用 executeDartEntrypoint：$ENTRYPOINT bundle=$bundlePath")
        e.dartExecutor.executeDartEntrypoint(entrypoint)
        Log.i(TAG, "executeDartEntrypoint 返回")
        engine = e
        Log.i(TAG, "后台 Engine 已创建，entrypoint=$ENTRYPOINT")
        // 排障：1.5 秒后强制 ping 一次（不依赖 Dart 主动报告 ready）
        Handler(Looper.getMainLooper()).postDelayed({
            if (destroyed || channel !== ch) return@postDelayed
            Log.i(TAG, "1.5s 后状态：dartReady=$dartReady")
            ch.invokeMethod("ping", null, object : MethodChannel.Result {
                /** 处理强制 ping 调用成功的结果并输出日志。 */
                override fun success(res: Any?) { Log.i(TAG, "强制 ping 成功：$res") }
                /** 处理强制 ping 调用失败的错误并输出告警日志。 */
                override fun error(code: String, msg: String?, d: Any?) { Log.w(TAG, "强制 ping 失败：$code $msg") }
                /** 处理后台未实现 ping 方法的回调并输出告警日志。 */
                override fun notImplemented() { Log.w(TAG, "强制 ping notImplemented") }
            })
        }, 1500)
    }

    private val pendingReady = mutableListOf<(() -> Unit)?>()

    /** 处理来自后台 Dart 入口的方法调用（就绪通知与任务事件）。 */
    private fun handleDartCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "subAgent.directory" -> result.success(context.filesDir.absolutePath)
            "subAgent.active" -> {
                val count = call.argument<Int>("count") ?: 0
                com.theohowie.heracles.bridge.AgentChatService.setSubAgentCount(count)
                result.success(true)
            }
            "backgroundEngineReady" -> {
                dartReady = true
                Log.i(TAG, "后台 Dart 入口就绪：${call.arguments}")
                val cbs = pendingReady.toList()
                pendingReady.clear()
                cbs.forEach { it?.invoke() }
                result.success(true)
            }

            "taskEvent" -> {
                val payload = (call.arguments as? Map<*, *>)
                    ?.entries
                    ?.associate { (k, v) -> k.toString() to v }
                    ?: emptyMap()
                Log.i(TAG, "任务事件：${payload["kind"]} task=${payload["taskId"]}")
                runCatching { onTaskEvent?.invoke(payload) }
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    /** 向后台 Dart 发命令（未就绪时**如实失败**，不排队假装成功）。 */
    fun call(method: String, args: Any?, result: ((Any?) -> Unit)? = null) {
        val ch = channel
        if (ch == null || !dartReady) {
            Log.w(TAG, "后台 Engine 未就绪，拒绝 $method")
            result?.invoke(mapOf("ok" to false, "error" to "后台 Engine 未就绪"))
            return
        }
        ch.invokeMethod(method, args, object : MethodChannel.Result {
            /** 将后台方法调用成功的结果透传给调用方回调。 */
            override fun success(res: Any?) = result?.invoke(res) ?: Unit
            /** 记录方法调用失败并返回统一错误结果给调用方回调。 */
            override fun error(code: String, msg: String?, details: Any?) {
                Log.w(TAG, "$method 失败：$code $msg")
                result?.invoke(mapOf("ok" to false, "error" to (msg ?: code)))
            }

            /** 在后台未实现目标方法时向调用方返回未实现错误。 */
            override fun notImplemented() {
                result?.invoke(mapOf("ok" to false, "error" to "后台未实现 $method"))
            }
        })
    }

    /** 排障：ping 一次（返回 Dart 侧的自述）。 */
    fun ping(result: ((Any?) -> Unit)? = null) = call("ping", null, result)

    /** 销毁 Engine（Service 停止时调用；**不碰任务数据**）。 */
    fun destroy() {
        destroyed = true
        runCatching { channel?.setMethodCallHandler(null) }
        runCatching { bridges?.dispose() }
        bridges = null
        runCatching { engine?.destroy() }
        engine = null
        channel = null
        dartReady = false
        pendingReady.clear()
        Log.i(TAG, "后台 Engine 已销毁（任务数据保留）")
    }
}
