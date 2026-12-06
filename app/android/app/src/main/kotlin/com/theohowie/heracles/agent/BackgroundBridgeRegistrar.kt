package com.theohowie.heracles.agent

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import com.theohowie.heracles.bridge.BuildTaskProgress
import com.theohowie.heracles.bridge.DeviceChannel
import com.theohowie.heracles.bridge.DeviceFs
import com.theohowie.heracles.bridge.DeviceHealth
import com.theohowie.heracles.bridge.DeviceShell
import com.theohowie.heracles.bridge.MemoryStore
import com.theohowie.heracles.bridge.SandboxBridge
import com.theohowie.heracles.bridge.WorkspaceRegistry

/**
 * **后台 Engine 的原生桥接注册**（2026-12-02，双 Engine 架构 Phase 2 收尾）。
 *
 * ## 为什么后台 Engine 需要自己的一套通道
 *
 * Flutter 的每个 Engine 有**独立的 BinaryMessenger**：UI Engine 里注册的
 * `heracles/device`、`heracles/sandbox`，后台 Engine **收不到**。而现有执行器
 * （`LocalAgentExecutor`）跑真实任务时必须能：读会话文件、执行命令、读写记忆、
 * 用沙箱 —— 这些都走那两个通道。所以后台 Engine 必须注册**同一套实现**。
 *
 * ## 与 UI Engine 的差别（刻意为之）
 *
 * | 能力 | UI Engine | 后台 Engine |
 * |---|---|---|
 * | fs / exec / health / memory / sandbox | ✅ | ✅ |
 * | 文件/文件夹选择器 | ✅ | ❌（无人可点，明确失败） |
 * | 拉起系统页 / 小岛 / 审批通知 UI | ✅ | 部分（走 `NEW_TASK` 或如实失败） |
 *
 * `DeviceChannel` 的 `activity` 传 null：需要界面的分支会如实返回
 * 「后台执行不支持需要界面的操作」，绝不假装成功。
 *
 * ⚠️ 每个 Engine 各自 new 一套 `DeviceFs`/`MemoryStore` 等是**安全的**：
 * 它们都是无状态的门面（真实数据在文件/SharedPreferences 里），
 * 且运行在**同一进程**（当前方案未拆 `:agent` 进程）。
 */
class BackgroundBridgeRegistrar(private val context: Context) {

    companion object {
        private const val TAG = "HERC-BGBRIDGE"
    }

    private var scope: CoroutineScope? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    /** 在后台 Engine 上注册 Agent 执行所需的全部原生通道。 */
    fun register(engine: FlutterEngine) {
        val reg = scope ?: CoroutineScope(SupervisorJob() + Dispatchers.Default).also {
            scope = it
        }
        runCatching {
            val registry = WorkspaceRegistry(context)
            val fs = DeviceFs(context, registry)
            DeviceChannel(
                // 后台**没有界面**（这是整个双 Engine 设计的关键约束）
                activity = null,
                context = context,
                registry = registry,
                fs = fs,
                shell = DeviceShell(),
                health = DeviceHealth(context),
                build = BuildTaskProgress(context),
                memory = MemoryStore(context),
                // 选择器需要 Activity result，后台没有 ⇒ null（调用会如实失败）
                filePicker = null,
                folderPicker = null,
                scope = reg,
                mainHandler = mainHandler,
            ).register(engine)
            Log.i(TAG, "后台 Engine 已注册 heracles/device（activity=null）")
        }.onFailure { Log.e(TAG, "注册 heracles/device 失败：${it.message}", it) }

        runCatching {
            SandboxBridge(context = context, scope = reg, mainHandler = mainHandler)
                .also { it.register(engine) }
            Log.i(TAG, "后台 Engine 已注册 heracles/sandbox")
        }.onFailure { Log.e(TAG, "注册 heracles/sandbox 失败：${it.message}", it) }
    }

    /** Engine 销毁时释放协程作用域（不碰任务数据）。 */
    fun dispose() {
        scope?.cancel()
        scope = null
    }
}
