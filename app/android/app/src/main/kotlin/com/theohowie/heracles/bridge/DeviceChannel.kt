package com.theohowie.heracles.bridge

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Handler
import android.os.ParcelFileDescriptor
import android.util.Log
import android.os.Looper
import android.provider.DocumentsContract
import android.webkit.MimeTypeMap
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File

/**
 * **设备能力通道** `heracles/device`（2026-10-22）。
 *
 * ## 这一层现在**只有设备能力**，没有任何 Agent 逻辑
 *
 * 后端已用 Dart 重写（`backend/`）。Kotlin 侧保留且只保留"只有原生才能做"的事：
 *
 * | 方法 | 能力 | 实现 |
 * |---|---|---|
 * | `fs.*` | 文件系统（POSIX + SAF 双路由） | [DeviceFs] |
 * | `exec.run` | shell（Shizuku / Stellar 双路由） | [DeviceShell] |
 * | `health.read` | 电量 / 温度 / 充电 | [DeviceHealth] |
 * | `picker.folder` / `picker.files` | 系统选择器（必须走 Activity result） | [FolderPickerBridge] / [FilePickerBridge] |
 * | `buildNotify.*` | 前台服务 + 通知栏进度 | [BuildTaskProgress] → [AgentBuildService] |
 *
 * ## 铁律：**绝不向 Dart 抛 PlatformException**
 *
 * 后端拿不到 Kotlin 的异常类型 —— 一次 `PlatformException` 到那边只剩
 * 一句 "unknown error"，对模型毫无用处，对用户也没法解释。所以：
 *
 * · 业务失败 ⇒ `{"ok": false, "error": "<人话中文原因>"}`
 * · 未知方法 ⇒ `{"ok": false, "error": "未知方法：xxx"}`（**不用** `notImplemented()`）
 * · 参数缺失 ⇒ 同上
 *
 * 唯一的例外是通道本身没建起来（引擎没起来），那种情况 Dart 侧根本发不出调用。
 *
 * ## 线程模型
 *
 * · handler 在**主线程**被调（Flutter 的约定）；
 * · 文件 IO / shell / 健康读数全部 `suspend` + `Dispatchers.IO`（内部切）；
 * · `result.success/error` **必须在主线程**回（Flutter 的 `@UiThread` 要求），
 *   所以所有回复都经 [mainHandler] 回到主线程 —— **包括 picker 的回调**
 *   （它在 `onActivityResult` 里被调，时机不由我们决定）。
 */
class DeviceChannel(
    /**
     * 宿主 Activity —— **后台 Engine 里为 null**（2026-12-02 双 Engine 架构）。
     *
     * 后台执行面没有界面：凡是"必须拉起系统页/系统选择器"的方法，
     * 在 null 时如实返回失败（`后台执行不支持需要界面的操作`），
     * 绝不假装成功 —— 否则界面会一直等一个永远不会来的系统页。
     */
    private val activity: Activity?,
    private val context: Context,
    private val registry: WorkspaceRegistry,
    private val fs: DeviceFs,
    private val shell: DeviceShell,
    private val health: DeviceHealth,
    private val build: BuildTaskProgress,
    private val memory: MemoryStore,
    private val filePicker: FilePickerBridge?,
    private val folderPicker: FolderPickerBridge?,
    private val scope: CoroutineScope,
    private val mainHandler: Handler = Handler(Looper.getMainLooper()),
) {
    private val tts: VoiceTtsBridge by lazy { VoiceTtsBridge(context) }

    /** 需要界面的分支统一走这里：null ⇒ 明确失败（不挂起调用方）。 */
    private fun requireActivity(result: MethodChannel.Result, what: String): Activity? {
        val a = activity
        if (a == null) {
            reply(result, failure("后台执行不支持需要界面的操作：$what"))
        }
        return a
    }

    /** 打开系统页：有 Activity 就直接开，没有则用 NEW_TASK（服务里唯一合法方式）。 */
    private fun openSystemPage(intent: Intent): Boolean = runCatching {
        val a = activity
        if (a != null) {
            a.startActivity(intent)
        } else {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        Log.i(TAG, "openSystemPage ok: ${intent.data} / ${intent.type}")
        true
    }.getOrElse { e ->
        // ★ 2026-12-03：如实记下**为什么**没打开（ActivityNotFound / Security）
        Log.w(TAG, "openSystemPage 失败 ${intent.data} / ${intent.type}：${e.javaClass.simpleName} ${e.message}")
        false
    }

    companion object {
        /** 通道名 —— **必须与 Dart 侧逐字一致**。 */
        const val CHANNEL = "heracles/device"

        private const val TAG = "HERC-DEVICE"
    }

    /** 在主线程回结果（Flutter 的 `Result` 是 `@UiThread`）。 */
    private fun reply(result: MethodChannel.Result, value: Any?) {
        if (Thread.currentThread() === mainHandler.looper.thread) {
            runCatching { result.success(value) }
        } else {
            mainHandler.post { runCatching { result.success(value) } }
        }
    }

    /** 统一的失败形状（兼容旧分支：没有 code）。 */
    private fun failure(reason: String): Map<String, Any?> =
        mapOf("ok" to false, "error" to reason)

    /** Flutter MethodCall 参数 → 类型明确的 Map，交给无障碍动作层。 */
    private fun MethodCall.argumentsMap(): Map<String, Any?> {
        val raw = arguments as? Map<*, *> ?: return emptyMap()
        return raw.entries.associate { it.key.toString() to it.value }
    }

    /**
     * **带错误码**的失败形状（2026-10-29 起，`memory.*` 与未知方法用它）。
     *
     * 为什么要有 code：`error` 是给人看的人话，Dart 侧要**分支处理**就得有
     * 稳定的机器可读标识（例如 `E_SCOPE_READONLY` ⇒ 引导用户去提议列表，
     * 而不是重试）。§N12.5 的错误码全集是契约。
     */
    private fun codedFailure(code: String, reason: String): Map<String, Any?> =
        mapOf("ok" to false, "code" to code, "error" to reason)

    private suspend fun awaitAutomationControl(): Map<String, Any?>? {
        val allowed = withContext(Dispatchers.IO) {
            HeraclesAccessibilityService.awaitAutomationResume()
        }
        if (allowed) return null
        val exited = HeraclesAccessibilityService.hasAutomationExited()
        return if (exited) {
            codedFailure("E_PHONE_AUTOMATION_EXITED", "用户已退出自动操控，当前动作没有执行。")
        } else {
            codedFailure("E_PHONE_ACTION_FAILED", "等待用户归还控制权超时，当前动作没有执行。")
        }
    }

    /** 挂到 Flutter 引擎上。 */
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            dispatch(call, result)
        } catch (e: Throwable) {
            // 兜底：dispatch 内部理论上不抛（各实现都自己 guard），
            // 但"理论上"不该成为 Dart 侧收到 PlatformException 的理由。
            reply(
                result,
                failure("设备通道内部错误：${e.javaClass.simpleName}: ${e.message}"),
            )
        }
    }

    private fun dispatch(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // ---------------------------------------------------------- 文件
            "fs.stat" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.stat 缺少参数 path"))
                scope.launch { reply(result, fs.stat(path)) }
            }

            "fs.list" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.list 缺少参数 path"))
                val recursive = call.argument<Boolean>("recursive") ?: false
                val maxEntries = call.argument<Int>("maxEntries")
                    ?: DeviceFs.DEFAULT_MAX_ENTRIES
                scope.launch { reply(result, fs.list(path, recursive, maxEntries)) }
            }

            // ★ 2026-12-04：全局 Agent 档案（AGENTS.md / SOUL.md）。
            //   放在 App 根目录，所有工作区共用；首次调用自动生成。
            "agent.root" -> {
                scope.launch { reply(result, fs.agentRoot()) }
            }

            "fs.summaryCandidates" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("缺少会话路径"))
                val tree = call.stringArg("tree")
                    ?: return reply(result, failure("缺少任务树 ID"))
                scope.launch { reply(result, fs.summaryCandidates(path, tree)) }
            }

            "fs.readText" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.readText 缺少参数 path"))
                val offsetLine = call.argument<Int>("offsetLine") ?: 1
                val maxLines = call.argument<Int>("maxLines") ?: 0
                scope.launch { reply(result, fs.readText(path, offsetLine, maxLines)) }
            }

            "fs.readBytes" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.readBytes 缺少参数 path"))
                scope.launch { reply(result, fs.readBytes(path)) }
            }

            // ★ 从文件尾读最后 N 行（2026-10-23）—— 长会话加载走这条。
            //
            // 为什么不让 Dart 用 fs.readText 自己切尾巴：那要先把整文件读进内存
            // （原始 String + split 出的行列表 ≈ 2×），几百条会话在真机上会掉帧。
            // 这里 POSIX 走反向 seek，只读尾部字节。
            "fs.readTailLines" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.readTailLines 缺少参数 path"))
                val maxLines = call.argument<Int>("maxLines") ?: 0
                scope.launch { reply(result, fs.readTailLines(path, maxLines)) }
            }

            // ★ 真正的追加写（2026-10-23）—— 会话 .jsonl 的 append-only 靠它。
            //
            // 过去只有 fs.writeText（整体覆盖）⇒ Dart 每次追加都要
            // "读全文 + 拼 + 写全文" = O(n²)，长会话越聊越卡。
            // 这个方法是 O(追加量)。
            "fs.appendText" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.appendText 缺少参数 path"))
                val text = call.argument<String>("text")
                    ?: return reply(result, failure("fs.appendText 缺少参数 text"))
                scope.launch { reply(result, fs.appendText(path, text)) }
            }

            "fs.writeText" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.writeText 缺少参数 path"))
                val text = call.argument<String>("text")
                    ?: return reply(result, failure("fs.writeText 缺少参数 text"))
                scope.launch { reply(result, fs.writeText(path, text)) }
            }

            "fs.writeBytes" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.writeBytes 缺少参数 path"))
                val bytes = call.byteArrayArg("bytes")
                    ?: return reply(
                        result,
                        failure("fs.writeBytes 缺少参数 bytes（或类型不是 ByteArray）"),
                    )
                scope.launch { reply(result, fs.writeBytes(path, bytes)) }
            }

            "fs.mkdir" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.mkdir 缺少参数 path"))
                scope.launch { reply(result, fs.mkdir(path)) }
            }

            "fs.delete" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.delete 缺少参数 path"))
                val recursive = call.argument<Boolean>("recursive") ?: false
                scope.launch { reply(result, fs.delete(path, recursive)) }
            }

            "fs.rename" -> {
                val from = call.stringArg("from")
                    ?: return reply(result, failure("fs.rename 缺少参数 from"))
                val to = call.stringArg("to")
                    ?: return reply(result, failure("fs.rename 缺少参数 to"))
                scope.launch { reply(result, fs.rename(from, to)) }
            }

            "fs.copy" -> {
                val from = call.stringArg("from")
                    ?: return reply(result, failure("fs.copy 缺少参数 from"))
                val to = call.stringArg("to")
                    ?: return reply(result, failure("fs.copy 缺少参数 to"))
                scope.launch { reply(result, fs.copy(from, to)) }
            }

            // ---------------------------------------------------------- 打开文件夹
            //
            // ★ 2026-10-27（用户要求）：工作区菜单里点路径 → 在系统
            //   「文件」里打开那个目录。handler 本来就在主线程，直接做。
            "fs.openFolder" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.openFolder 缺少参数 path"))
                reply(result, openFolderInFiles(path, call.stringArg("treeUri"), call.stringArg("mode")))
            }

            // 原生 PdfRenderer 将 PDF 逐页渲染为 PNG 字节（彻底避免中文字体/扫描件乱码）
            "fs.renderPdfPages" -> {
                val path = call.stringArg("path")
                    ?: return reply(result, failure("fs.renderPdfPages 缺少参数 path"))
                val maxPages = (call.argument<Number>("maxPages")?.toInt() ?: 15).coerceIn(1, 30)
                val targetWidth = (call.argument<Number>("width")?.toInt() ?: 1080).coerceIn(360, 1600)
                scope.launch {
                    val out = withContext(Dispatchers.IO) {
                        renderPdfPages(path, maxPages, targetWidth)
                    }
                    reply(result, out)
                }
            }

            // ---------------------------------------------------------- 命令
            "exec.run" -> {
                val cmd = call.stringArg("cmd")
                    ?: return reply(result, failure("exec.run 缺少参数 cmd"))
                val executionId = call.stringArg("executionId")?.trim().orEmpty()
                if (executionId.isEmpty()) {
                    return reply(result, failure("exec.run 缺少参数 executionId"))
                }
                val cwd = call.argument<String>("cwd")
                val timeoutMs = (call.argument<Number>("timeoutMs"))?.toLong() ?: 0L
                if (!shell.registerExecution(executionId)) {
                    return reply(result, failure("exec.run executionId 已在使用"))
                }
                val job = scope.launch {
                    try {
                        reply(result, shell.run(cmd, cwd, timeoutMs, executionId))
                    } finally {
                        shell.finishExecution(executionId)
                    }
                }
                job.invokeOnCompletion { cause ->
                    if (cause is CancellationException) {
                        shell.cancelExecution(executionId)
                        shell.finishExecution(executionId)
                    }
                }
            }
            "exec.cancel" -> {
                val executionId = call.stringArg("executionId")?.trim().orEmpty()
                if (executionId.isEmpty()) {
                    return reply(result, failure("exec.cancel 缺少参数 executionId"))
                }
                result.success(
                    mapOf("ok" to true, "cancelled" to shell.cancelExecution(executionId)),
                )
            }

            // ★ 2026-12-04（用户：「连上了 shizuku 或者 staller 有什么用呢？」）
            //   `shell.route` 只报**真实路由**（Stellar / Shizuku / 无线 ADB / 无），
            //   `shell.selfTest` 用当前路由**真跑一条只读命令** —— 让"有什么用"
            //   变成可验证的输出，而不是一句说明文案。
            "shell.route" -> reply(result, DeviceShellManager.routeSnapshot())

            "shell.selfTest" -> {
                val executionId = "selftest-${System.nanoTime()}"
                // ⚠️ 必须像 exec.run 一样先注册：DeviceShell.run 的 attach()
                //   对"未注册的 id"会立刻判定为已取消并 destroy 进程 ——
                //   不注册会得到 exit=143（被 SIGTERM 杀掉）和空输出。
                if (!shell.registerExecution(executionId)) {
                    return reply(result, failure("shell.selfTest 执行 id 冲突"))
                }
                scope.launch {
                    val raw = try {
                        shell.run(
                            "id; getprop ro.product.model",
                            "/",
                            15_000,
                            executionId,
                        )
                    } finally {
                        shell.finishExecution(executionId)
                    }
                    val route = DeviceShellManager.routeSnapshot()
                    reply(
                        result,
                        raw + mapOf(
                            "routeLabel" to route["label"],
                            "available" to route["available"],
                        ),
                    )
                }
            }

            // ---------------------------------------------------------- 通用手机接管
            "phone.status" -> reply(result, HeraclesAccessibilityService.status(context))
            "phone.observe" -> scope.launch {
                awaitAutomationControl()?.let {
                    reply(result, it)
                    return@launch
                }
                reply(result, HeraclesAccessibilityService.observe())
            }
            "phone.act" -> {
                val action = call.stringArg("action")?.trim().orEmpty()
                if (action.isEmpty()) {
                    return reply(result, failure("phone.act 缺少参数 action"))
                }
                val args = call.argumentsMap()
                scope.launch {
                    awaitAutomationControl()?.let {
                        reply(result, it)
                        return@launch
                    }
                    reply(result, HeraclesAccessibilityService.act(action, args))
                }
            }
            "phone.launchApp" -> {
                val target = call.stringArg("target")?.trim().orEmpty()
                if (target.isEmpty()) {
                    return reply(result, failure("phone.launchApp 缺少参数 target"))
                }
                scope.launch {
                    awaitAutomationControl()?.let {
                        reply(result, it)
                        return@launch
                    }
                    reply(result, HeraclesAccessibilityService.launchApp(context, target))
                }
            }
            "phone.island.show" -> {
                val sid = call.stringArg("sessionId")?.trim().orEmpty()
                if (sid.isEmpty()) {
                    return reply(result, failure("phone.island.show 缺少参数 sessionId"))
                }
                val workspace = call.stringArg("workspacePath")?.trim().orEmpty()
                val text = call.stringArg("text")?.trim().orEmpty()
                // ★ 2026-11-25：走路由 —— 无障碍在就用无障碍，没开就退回悬浮窗，
                //   否则无障碍未启用时这里会静默返回 false（岛上什么都不出现）。
                reply(
                    result,
                    mapOf(
                        "ok" to true,
                        "visible" to PhoneIsland.show(context, sid, workspace, text),
                        "surface" to if (HeraclesAccessibilityService.isConnected()) {
                            "accessibility"
                        } else {
                            "overlay"
                        },
                        "canDrawOverlay" to IslandOverlay.canDraw(context),
                    ),
                )
            }
            // ★ 2026-11-25：引导开「显示在其他应用上层」（悬浮窗小岛的前提）。
            //   只打开系统设置页，**不代替用户点同意**。
            "phone.island.permission" -> reply(
                result,
                mapOf(
                    "ok" to true,
                    "canDrawOverlay" to IslandOverlay.canDraw(context),
                    "opened" to IslandOverlay.requestPermission(context),
                ),
            )
            "phone.island.update" -> {
                val text = call.stringArg("text")?.trim().orEmpty()
                reply(
                    result,
                    mapOf(
                        "ok" to true,
                        "visible" to PhoneIsland.update(context, text),
                    ),
                )
            }
            "phone.island.hide" -> reply(
                result,
                mapOf("ok" to true, "visible" to !PhoneIsland.hide(context)),
            )

            // ★ 2026-11-23（用户裁定）：确认/提问在**小岛上直接完成**，不回 App。
            //    Dart 把待决策卡（审批/提问）推上来，用户点选后经 `islandAction`
            //    {action:"gateDecision"} 原样回传 value，由 Dart 路由到 replyApproval/
            //    replyAsk。风险/问题文案**不复述敏感原文**（与岛屿状态文案同纪律）。
            "phone.island.gate" -> {
                val gateId = call.stringArg("gateId")?.trim().orEmpty()
                if (gateId.isEmpty()) {
                    return reply(result, failure("phone.island.gate 缺少参数 gateId"))
                }
                val kind = call.stringArg("kind")?.trim().orEmpty()
                val title = call.stringArg("title")?.trim().orEmpty()
                @Suppress("UNCHECKED_CAST")
                val options =
                    (call.argument<List<Any?>>("options") ?: emptyList<Any?>())
                        .mapNotNull { item ->
                            (item as? Map<*, *>)?.let { m ->
                                mapOf(
                                    "value" to (m["value"]?.toString() ?: ""),
                                    "label" to (m["label"]?.toString() ?: ""),
                                )
                            }
                        }
                reply(
                    result,
                    mapOf(
                        "ok" to true,
                        "shown" to PhoneIsland.showGate(
                            context = context,
                            gateId = gateId,
                            kind = kind,
                            title = title,
                            options = options,
                        ),
                    ),
                ).also {
                    // 排障（2026-11-26）：小岛是否真的收到决策卡。
                    android.util.Log.i(
                        "HeraclesIsland",
                        "gate.channel gateId=$gateId kind=$kind options=${options.size} " +
                            "a11y=${HeraclesAccessibilityService.isConnected()} " +
                            "canDraw=${IslandOverlay.canDraw(context)}",
                    )
                }
            }
            "phone.island.gate.clear" -> reply(
                result,
                mapOf("ok" to true, "cleared" to PhoneIsland.clearGate(context)),
            )

            // ★ 2026-11-26（用户裁定）：**非手机任务的审批用通知提醒**。
            //   小岛现在只在操控手机时出现，否则用户切到别的 App 就不知道有东西等他，
            //   任务会干等到 5 分钟超时。文案纪律同小岛：不复述敏感原文。
            "notify.approval" -> {
                val callId = call.stringArg("callId")?.trim().orEmpty()
                val title = call.stringArg("title")?.trim().orEmpty()
                val body = call.stringArg("body")?.trim().orEmpty()
                reply(
                    result,
                    mapOf(
                        "ok" to true,
                        "notified" to ApprovalNotifier.notifyNeeded(
                            context,
                            callId = callId.ifEmpty { "approval" },
                            title = title.ifEmpty { "需要你的审批" },
                            body = body.ifEmpty { "模型在等你确认一个操作，点这里回到 Heracles。" },
                        ),
                        "notificationsAvailable" to notificationsAvailableForChannel(context),
                    ),
                )
            }
            "notify.approval.clear" -> {
                ApprovalNotifier.clear(context)
                reply(result, mapOf("ok" to true))
            }

            // ★ 2026-12-07：离屏 Chromium HTML → PNG/JPG 渲染（非截屏）
            "html.renderImage" -> {
                val htmlPath = call.stringArg("htmlPath")?.trim().orEmpty()
                val outputPath = call.stringArg("outputPath")?.trim().orEmpty()
                val width = call.argument<Number>("width")?.toInt() ?: 1080
                val height = call.argument<Number>("height")?.toInt() ?: 1920
                val fullPage = call.argument<Boolean>("fullPage") ?: true
                val delayMs = call.argument<Number>("delayMs")?.toLong() ?: 600L
                if (htmlPath.isEmpty() || outputPath.isEmpty()) {
                    reply(result, mapOf("ok" to false, "error" to "缺少 htmlPath 或 outputPath"))
                } else {
                    scope.launch {
                        val out = HtmlToImageRenderer.renderToImage(
                            context = context,
                            htmlPath = htmlPath,
                            outputPath = outputPath,
                            widthPx = width,
                            heightPx = height,
                            fullPage = fullPage,
                            delayMs = delayMs,
                        )
                        reply(result, out)
                    }
                }
            }

            // ★ 2026-11-26：电池优化白名单（本地通知/后台保活的前提）。
            //   `action` 告知前端到底拉起了哪个页（申请页 or 总列表），**不假装成功**。
            "battery.status" -> reply(
                result,
                mapOf("ok" to true, "exempt" to BatteryExemption.isExempt(context)),
            )
            "battery.request" -> {
                val intent = BatteryExemption.requestIntent(context)
                val usedFallback = intent == null
                openSystemPage(intent ?: BatteryExemption.settingsIntent())
                reply(
                    result,
                    mapOf(
                        "ok" to true,
                        "opened" to if (usedFallback) "settings" else "request",
                        "exempt" to BatteryExemption.isExempt(context),
                    ),
                )
            }

            // ★ 2026-11-27（用户指正）：「自启动打开也不跳转系统设置自启动界面？」
            //   自启动没有统一 API，但各品牌都有**设置页 Activity** —— 直接拉起；
            //   拉不起来再退到本应用详情页（用户能自己找到自启动开关）。
            "autostart.open" -> {
                val opened = AutostartSettings.open(context)
                reply(
                    result,
                    mapOf(
                        "ok" to true,
                        "opened" to opened,
                        "brand" to AutostartSettings.brandLabel(),
                    ),
                )
            }

            // ---------------------------------------------------------- 健康
            "health.read" -> scope.launch { reply(result, health.read()) }

            // ---------------------------------------------------------- 长期记忆
            //
            // ★ 2026-10-29：记忆拆成**三作用域**（`docs/INTERFACE.md` §N12）。
            //   **Kotlin 只负责 global + 提议 + 迁移**；workspace/session 两作用域
            //   在工作区目录里、由 Dart 经 `fs.*` 读写（Kotlin 不碰，才不串台）。
            //   global 的目录是 `<externalFilesDir>/heracles/memory/` ——
            //   为什么不让 Dart 用 `fs.*` 自己拼：它拿不到 `getExternalFilesDir`
            //   的值，只有原生知道。
            //
            //   12 个方法照 §N12.5 的表实现；未知方法/缺参一律回明确 code
            //   （Dart 侧靠 code 分支，靠 error 文本给人看）。
            "memory.read" -> scope.launch { reply(result, memory.read()) }

            // ★ 全局**只读**（§N12.1）：agent 没有直写 global 的通道，只能提议。
            //   方法名保留 ⇒ 旧记忆页的"新增/编辑"拿到明确 code（E_SCOPE_READONLY）
            //   而不是"未知方法"（§N12.10 的有意过渡态）。
            //
            //   ⚠️ `note` **不强制**：追加无论如何都会被拒，缺参时报"缺参"只会
            //   掩盖真正的结论（§N12.5 对这一条写的就是"恒定返回 E_SCOPE_READONLY"）。
            "memory.append" -> {
                val note = call.argument<String>("note").orEmpty()
                scope.launch { reply(result, memory.append(note)) }
            }

            "memory.clear" -> scope.launch { reply(result, memory.clear()) }

            "memory.list" -> {
                val includeExpired = call.argument<Boolean>("includeExpired") ?: false
                val limit = call.argument<Number>("limit")?.toInt() ?: MemoryStore.LIMIT_UNLIMITED
                scope.launch { reply(result, memory.list(includeExpired, limit)) }
            }

            "memory.search" -> {
                val query = call.argument<String>("query")
                    ?: return reply(result, codedFailure("E_BAD_ARG", "memory.search 缺少参数 query"))
                val limit = call.argument<Number>("limit")?.toInt()
                    ?: MemoryStore.SEARCH_DEFAULT_LIMIT
                scope.launch { reply(result, memory.search(query, limit)) }
            }

            "memory.delete" -> {
                val all = call.argument<Boolean>("all") ?: false
                val ids = call.stringListArg("ids")
                if (!all && ids == null) {
                    return reply(
                        result,
                        codedFailure("E_BAD_ARG", "memory.delete 需要 ids（字符串数组）或 all:true"),
                    )
                }
                scope.launch { reply(result, memory.delete(ids ?: emptyList(), all)) }
            }

            "memory.userEdit" -> {
                val action = call.argument<String>("action")
                    ?: return reply(result, codedFailure("E_BAD_ARG", "memory.userEdit 缺少参数 action"))
                val id = call.argument<String>("id")
                val text = call.argument<String>("text")
                val kind = call.argument<String>("kind")
                scope.launch { reply(result, memory.userEdit(action, id, text, kind)) }
            }

            "memory.propose" -> {
                val note = call.argument<String>("note")
                    ?: return reply(result, codedFailure("E_BAD_ARG", "memory.propose 缺少参数 note"))
                val kind = call.argument<String>("kind")
                scope.launch { reply(result, memory.propose(note, kind)) }
            }

            "memory.proposals" -> {
                val status = call.argument<String>("status") ?: "pending"
                scope.launch { reply(result, memory.proposals(status)) }
            }

            "memory.resolveProposal" -> {
                val id = call.argument<String>("id")
                    ?: return reply(
                        result,
                        codedFailure("E_BAD_ARG", "memory.resolveProposal 缺少参数 id"),
                    )
                val action = call.argument<String>("action")
                    ?: return reply(
                        result,
                        codedFailure("E_BAD_ARG", "memory.resolveProposal 缺少参数 action"),
                    )
                scope.launch { reply(result, memory.resolveProposal(id, action)) }
            }

            "memory.stats" -> scope.launch { reply(result, memory.stats()) }

            "memory.migrate" -> scope.launch { reply(result, memory.migrate()) }

            // ---------------------------------------------------------- 选择器
            "picker.folder" -> launchFolderPicker(result)

            "picker.files" -> {
                val multiple = call.argument<Boolean>("multiple") ?: true
                launchFilePicker(multiple, result)
            }

            // ---------------------------------------------------------- 构建通知
            "buildNotify.start" -> {
                val title = call.argument<String>("title").orEmpty()
                build.start(title)
                reply(result, mapOf("ok" to true))
            }

            "buildNotify.step" -> {
                val text = call.argument<String>("text")
                    ?: return reply(result, failure("buildNotify.step 缺少参数 text"))
                build.step(text)
                reply(result, mapOf("ok" to true))
            }

            "buildNotify.finish" -> {
                build.finish()
                reply(result, mapOf("ok" to true))
            }

            // ---------------------------------------------------------- 系统 TTS
            "tts.speak" -> {
                val text = call.argument<String>("text")
                    ?: return reply(result, failure("tts.speak 缺少参数 text"))
                val flush = call.argument<Boolean>("flush") ?: false
                reply(result, tts.speak(text, flush))
            }

            "tts.stop" -> reply(result, tts.stop())

            "tts.playBytes" -> {
                val bytes = call.argument<ByteArray>("bytes")
                    ?: return reply(result, failure("tts.playBytes 缺少参数 bytes"))
                reply(result, tts.playBytes(bytes))
            }

            "tts.setRate" -> {
                val rate = call.argument<Double>("rate") ?: 1.0
                reply(result, tts.setRate(rate))
            }

            "tts.isSpeaking" -> reply(result, tts.isSpeaking())

            else -> reply(
                result,
                codedFailure("E_UNKNOWN_METHOD", "未知方法：${call.method}"),
            )
        }
    }

    // ------------------------------------------------------------ 打开文件夹

    /**
     * 在系统「文件」里打开 [path] 指向的文件夹。两段式，逐级降级：
     *
     * 1. **DocumentsUI 直达**：路径换成 externalstorage 的 document Uri
     *    用 ACTION_VIEW 打开，系统文件直接停在那个目录；
     * 2. **文档树选择器兜底**：ACTION_OPEN_DOCUMENT_TREE 带初始位置 ——
     *    是选择器不是浏览器，但一样能看到目录内容。
     *
     * ## 已知限制（如实回错，不假装成功）
     *
     * Android 11+ 对 `Android/data` 有系统级浏览限制，DocumentsUI 可能
     * 拒绝停靠（本 App 自己的 app-workspace 也在 `Android/data/<pkg>`
     * 下）。两段都失败时回 `ok:false` 让 UI 如实提示，
     * **不许**静默吞掉装作打开了。
     */
    private fun openFolderInFiles(
        path: String,
        treeUri: String? = null,
        mode: String? = null,
    ): Map<String, Any?> {
        val file = File(path)
        if (!file.isDirectory) {
            return failure("文件夹不存在：$path")
        }

        // ★ 2026-12-08：兼容小米/OPPO/一加/真我/vivo/iQOO/华为/荣耀/三星/魅族/Google 等主流品牌自带文件管理，
        //   直接拉起对应包名的主界面，不再在 OPPO/vivo 等机型上回退成"选择打开方式"弹窗。
        if (mode == "fileManager") {
            val pm = context.packageManager
            val fmPackages = listOf(
                "com.coloros.filemanager",          // OPPO / 一加 / 真我 (ColorOS)
                "com.oneplus.filemanager",          // 一加旧版
                "com.oppo.filemanager",             // OPPO 旧版
                "com.android.fileexplorer",         // 小米 / 红米 (MIUI / HyperOS)
                "com.mi.android.globalFileexplorer",// 小米国际版
                "com.vivo.filemanager",             // vivo / iQOO
                "com.iqoo.filemanager",             // iQOO
                "com.android.filemanager",          // vivo / 通用 AOSP 文件管理
                "com.huawei.filemanager",           // 华为
                "com.hihonor.filemanager",          // 荣耀
                "com.sec.android.app.myfiles",      // 三星
                "com.meizu.filemanager",            // 魅族
                "com.zui.filemanager",              // 联想 / 摩托罗拉
                "com.google.android.apps.nbu.files",// Google Files
                "com.google.android.documentsui",   // Google DocumentsUI
                "com.android.documentsui",          // AOSP DocumentsUI
            )
            for (pkg in fmPackages) {
                val launch = try {
                    pm.getLaunchIntentForPackage(pkg)
                } catch (_: Throwable) {
                    null
                }
                if (launch != null && openSystemPage(launch)) {
                    return mapOf("ok" to true)
                }
            }
            // 小米部分机型 getLaunchIntentForPackage 为空时的显式 Activity 兜底
            val miFallback = Intent(Intent.ACTION_MAIN).apply {
                setClassName(
                    "com.android.fileexplorer",
                    "com.android.fileexplorer.activity.FileActivity",
                )
            }
            if (openSystemPage(miFallback)) return mapOf("ok" to true)
            // 都没有匹配到自带文件管理 ⇒ 落回目录 URI
        }
        // 路径 → (卷 id, 相对路径)：内置存储是 primary，外置卡是其 UUID
        var volume: String? = null
        var rel: String? = null
        for ((prefix, vol) in listOf(
            "/storage/emulated/0" to "primary",
            "/sdcard" to "primary",
        )) {
            if (path == prefix || path.startsWith("$prefix/")) {
                volume = vol
                rel = path.removePrefix(prefix).trim('/')
                break
            }
        }
        if (volume == null && path.startsWith("/storage/")) {
            val rest = path.removePrefix("/storage/")
            val vol = rest.substringBefore('/')
            if (vol.isNotBlank() && vol != "emulated" && vol != "self") {
                volume = vol
                rel = rest.removePrefix(vol).trim('/')
            }
        }
        val v = volume ?: return failure("这个位置不在共享存储里，系统文件打不开：$path")
        val docId = if (rel.isNullOrEmpty()) v else "$v:$rel"

        // 1) DocumentsUI 直达
        // 1) DocumentsUI 直达
        //
        // ★ 2026-12-03（用户报「像电脑那样在资源管理器打开」打不开）：
        //   旧实现**加了 `FLAG_GRANT_READ_URI_PERMISSION`**，而 grant 是"转授
        //   我们已有的权限"——我们自己没有该 document URI 的权限时，
        //   ActivityManager 直接抛：
        //   `SecurityException: UID … does not have permission to content://…`
        //   真机日志实证（HERC-DEVICE）。修法两条：
        //   · **不加** grant 标志（DocumentsUI 自己是 provider 宿主，能读）；
        //   · 有 SAF `treeUri` 时用它构造 `buildDocumentUriUsingTree`
        //     —— 那条 URI 我们**确实**被授权过，语义也最正确。
        try {
            val uri = if (!treeUri.isNullOrBlank()) {
                val tree = Uri.parse(treeUri)
                val treeDocId = runCatching {
                    DocumentsContract.getTreeDocumentId(tree)
                }.getOrNull()
                if (treeDocId.isNullOrBlank()) {
                    DocumentsContract.buildDocumentUri(
                        "com.android.externalstorage.documents", docId,
                    )
                } else {
                    DocumentsContract.buildDocumentUriUsingTree(tree, treeDocId)
                }
            } else {
                DocumentsContract.buildDocumentUri(
                    "com.android.externalstorage.documents", docId,
                )
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
            }
            if (openSystemPage(intent)) {
                return mapOf("ok" to true)
            }
            // 没有应用能处理 ⇒ 落到文档树选择器
        } catch (e: Throwable) {
            Log.w(TAG, "DocumentsUI 直达失败：${e.javaClass.simpleName} ${e.message}")
        }

        // 2) 文档树选择器兜底（带初始位置）
        return try {
            val initial = DocumentsContract.buildTreeDocumentUri(
                "com.android.externalstorage.documents", docId,
            )
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, initial)
            }
            if (!openSystemPage(intent)) {
                return failure("这个位置系统文件管理器打不开：$path")
            }
            mapOf("ok" to true)
        } catch (e: Throwable) {
            failure("这个位置系统文件管理器打不开：${e.message ?: e.javaClass.simpleName}")
        }
    }

    // ------------------------------------------------------------ 选择器

    /**
     * 文件夹选择器 → `{ok, path, name, treeUri}`
     *
     * ## 选中后**顺手登记工作区**
     *
     * 不登记的话 [DeviceFs] 不知道这个路径该走 SAF（`registry.matchSaf` 查不到），
     * 于是后续 `fs.*` 会用 `java.io.File` 撞 `EPERM` —— 那时错误会晚到"构建到一半"。
     * 登记与 MainActivity 的 `pickWorkspace` **共用同一个** [WorkspaceRegistry]，
     * 所以两条通道不会各存一份。
     *
     * ## 取消 / 失败都必须回结果
     *
     * 取消回 `{ok:false, error:"已取消"}`。**不许不回** —— Dart 侧那个 `await`
     * 会永久挂起，界面看起来像"点了没反应"。
     */
    private fun launchFolderPicker(result: MethodChannel.Result) {
        val host = requireActivity(result, "选择文件夹") ?: return
        val picker = folderPicker ?: return reply(result, failure("后台执行不支持选择器"))
        host.runOnUiThread {
            try {
                picker.launch { ws ->
                    if (ws == null) {
                        reply(result, failure("用户取消，或所选位置没有本地路径（例如网盘）"))
                        return@launch
                    }
                    // ★ 受限目录 / 网盘：选择器会回 `ok:false` + 一句人话 + 出路。
                    //   **原样透传**那句 error（它已写清"为什么"和"下一步"），
                    //   并带上 `suggest` 让 UI 能直接画两个可用按钮。
                    if (ws["ok"] == false) {
                        val reason = (ws["error"] as? String)
                            ?: "这个位置无法用作工作区"
                        val suggest = ws["suggest"]
                        val payload = mutableMapOf<String, Any?>(
                            "ok" to false,
                            "error" to reason,
                        )
                        (ws["reason"] as? String)?.let { payload["reasonCode"] = it }
                        if (suggest is List<*>) payload["suggest"] = suggest
                        reply(result, payload)
                        return@launch
                    }
                    val path = ws["path"] as? String
                    if (path.isNullOrBlank()) {
                        reply(result, failure("所选位置没有本地路径"))
                        return@launch
                    }
                    val name = (ws["name"] as? String).orEmpty().ifBlank { File(path).name }
                    val treeUri = (ws["treeUri"] as? String).orEmpty()
                    // 登记（失败不阻断返回：登记失败 ⇒ 后续 fs.* 会走 POSIX 并如实报 EPERM）
                    scope.launch {
                        val entry = runCatching { registry.add(path, name, treeUri) }.getOrNull()
                        reply(
                            result,
                            mapOf(
                                "ok" to true,
                                "path" to path,
                                "name" to name,
                                "treeUri" to treeUri,
                                // 额外：登记是否成功（Dart 可据此提示；不影响主字段）
                                "registered" to (entry != null),
                            ),
                        )
                    }
                }
            } catch (e: Throwable) {
                reply(result, failure("无法打开文件夹选择器：${e.message}"))
            }
        }
    }

    /**
     * 文件选择器 → `{ok, files:[{path,name,size,mime}]}`
     *
     * ⚠️ **`mime` 是从扩展名推的**，不是 provider 报的真类型 ——
     * [FilePickerBridge] 只回 `path/name/size`（它把内容复制进 cache 就丢了 URI）。
     * 这个字段只用于 UI 图标/分类，不用于任何判定；推不出来时回
     * `application/octet-stream` 而不是猜一个具体类型。
     */
    private fun launchFilePicker(multiple: Boolean, result: MethodChannel.Result) {
        val host = requireActivity(result, "选择文件") ?: return
        val picker = filePicker ?: return reply(result, failure("后台执行不支持选择器"))
        host.runOnUiThread {
            try {
                picker.launch(
                    imagesOnly = false,
                    multiple = multiple,
                    onResult = { list ->
                        // 逐字段取出来再拼 —— 直接在 `mapOf("k" to ...)` 里混用
                        // `as? Number` + elvis，Kotlin 会把元素类型推成 `Serializable`
                        // 而不是 `Pair`，编译期报 "Argument type mismatch"（实测）。
                        val files: List<Map<String, Any?>> = list.map { m ->
                            val name: String = (m["name"] as? String).orEmpty()
                            val size: Long = (m["size"] as? Number)?.toLong() ?: 0L
                            val one: Map<String, Any?> = mutableMapOf(
                                "path" to m["path"],
                                "name" to name,
                                "size" to size,
                                "mime" to mimeOfName(name),
                            )
                            one
                        }
                        reply(result, mapOf("ok" to true, "files" to files))
                    },
                    onError = { msg -> reply(result, failure(msg)) },
                )
            } catch (e: Throwable) {
                reply(result, failure("无法打开文件选择器：${e.message}"))
            }
        }
    }

    /** 从文件名猜 MIME（推不出来就是 octet-stream，**不猜具体类型**）。 */
    private fun mimeOfName(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty()) return "application/octet-stream"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            ?: "application/octet-stream"
    }

    // ------------------------------------------------------------ 参数

    /** 取字符串参数；空白串当作"没给"（Dart 侧 `null` 与 `""` 在这里等价）。 */
    private fun MethodCall.stringArg(name: String): String? =
        argument<String>(name)?.takeIf { it.isNotBlank() }

    /**
     * 取字节参数。
     *
     * Flutter 的 StandardMessageCodec 把 `Uint8List` 解成 `ByteArray`；
     * 但若 Dart 侧不小心传了 `List<int>`，这边也得认（而不是回一句莫名的失败）。
     */
    private fun MethodCall.byteArrayArg(name: String): ByteArray? {
        when (val v = argument<Any>(name)) {
            is ByteArray -> return v
            is IntArray -> return v.map { it.toByte() }.toByteArray()
            is List<*> -> {
                if (v.isEmpty()) return ByteArray(0)
                val out = ByteArray(v.size)
                for (i in v.indices) {
                    val n = v[i] as? Number ?: return null
                    out[i] = n.toByte()
                }
                return out
            }
            else -> return null
        }
    }

    /**
     * 取字符串数组参数（`memory.delete {ids:[…]}` 用）。
     *
     * 返回 null = **根本没给**（与"给了空数组"区分开：后者是调用方错误，
     * 但要由 MemoryStore 统一报 `E_BAD_ARG`，这里不做业务判断）。
     * 元素不是字符串、或 trim 后为空 ⇒ 丢弃（不猜类型，也不把数字转字符串）。
     */
    private fun MethodCall.stringListArg(name: String): List<String>? {
        val raw = argument<Any>(name) ?: return null
        val list = raw as? List<*> ?: return null
        return list.mapNotNull { item ->
            (item as? String)?.trim()?.takeIf { s -> s.isNotEmpty() }
        }
    }

    /**
     * 通知是否真的能发出来（2026-11-26）。
     *
     * 审批通知的价值建立在"真的会弹"上：权限没给 / 用户关了通知 ⇒ 发了等于没发，
     * 必须如实回传给前端，让它能提示用户去开，而不是静默失败。
     */
    private fun notificationsAvailableForChannel(ctx: android.content.Context): Boolean =
        runCatching {
            androidx.core.app.NotificationManagerCompat.from(ctx).areNotificationsEnabled()
        }.getOrDefault(false)

    /**
     * 使用 Android 原生 [PdfRenderer] 将 PDF 逐页渲染为 PNG 字节（白底不透明），
     * 彻底解决中文字体/CMap/扫描件在纯文本解析下显示乱码的问题。
     */
    private fun renderPdfPages(
        path: String,
        maxPages: Int,
        targetWidth: Int,
    ): Map<String, Any?> {
        val file = File(path)
        if (!file.exists() || !file.isFile) {
            return failure("PDF 文件不存在：$path")
        }
        return try {
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                PdfRenderer(pfd).use { renderer ->
                    val total = renderer.pageCount
                    val count = minOf(total, maxPages)
                    val pages = ArrayList<ByteArray>(count)
                    for (i in 0 until count) {
                        renderer.openPage(i).use { page ->
                            val scale = targetWidth.toFloat() / page.width.coerceAtLeast(1)
                            val w = targetWidth
                            val h = (page.height * scale).toInt().coerceIn(1, 3200)
                            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                            try {
                                val canvas = Canvas(bmp)
                                canvas.drawColor(Color.WHITE)
                                page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                val baos = ByteArrayOutputStream()
                                bmp.compress(Bitmap.CompressFormat.PNG, 92, baos)
                                pages.add(baos.toByteArray())
                            } finally {
                                bmp.recycle()
                            }
                        }
                    }
                    mapOf(
                        "ok" to true,
                        "totalPages" to total,
                        "pages" to pages,
                    )
                }
            }
        } catch (t: Throwable) {
            failure("PDF 渲染失败：${t.message ?: t.javaClass.simpleName}")
        }
    }
}
