package com.theohowie.heracles.bridge

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.InputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** 进程级命令状态注册表，用于跟踪单次 `exec.run` RPC 的取消、超时与完成状态。 */
internal class DeviceCommandRegistry {
    /** 单次命令执行的状态条目，记录取消请求、完成标记与终止回调。 */
    private data class Entry(
        var cancelRequested: Boolean = false,
        var completed: Boolean = false,
        var cancelAction: (() -> Unit)? = null,
    )

    private val lock = Any()
    private val entries = mutableMapOf<String, Entry>()

    /** 注册一条新的执行命令；ID 为空或已存在时返回 false。 */
    fun register(id: String): Boolean = synchronized(lock) {
        if (id.isBlank() || entries.containsKey(id)) return@synchronized false
        entries[id] = Entry()
        true
    }

    /** 绑定子进程终止回调；若在绑定前已收到取消或已完成信号，立即执行终止并返回 false。 */
    fun attach(id: String, cancelAction: () -> Unit): Boolean {
        val cancelImmediately = synchronized(lock) {
            val entry = entries[id] ?: return@synchronized true
            if (entry.completed) return@synchronized true
            if (entry.cancelRequested) {
                true
            } else {
                entry.cancelAction = cancelAction
                false
            }
        }
        if (cancelImmediately) runCatching(cancelAction)
        return !cancelImmediately
    }

    /** 请求取消指定命令并触发已绑定的进程终止回调；命令不存在或已完成时返回 false。 */
    fun cancel(id: String): Boolean {
        val action = synchronized(lock) {
            val entry = entries[id] ?: return false
            if (entry.completed) return false
            if (entry.cancelRequested) return true
            entry.cancelRequested = true
            entry.cancelAction
        }
        action?.let { runCatching(it) }
        return true
    }

    /** 标记指定命令已正常结束，阻止后续重复触发取消回调。 */
    fun markCompleted(id: String) = synchronized(lock) {
        entries[id]?.completed = true
    }

    /** 查询指定命令是否已被请求取消。 */
    fun wasCancelled(id: String): Boolean = synchronized(lock) {
        entries[id]?.cancelRequested == true
    }

    /** 尝试将命令标记为超时结束；若已取消或已完成则返回 false。 */
    fun markTimedOut(id: String): Boolean = synchronized(lock) {
        val entry = entries[id] ?: return@synchronized false
        if (entry.completed || entry.cancelRequested) return@synchronized false
        entry.completed = true
        true
    }

    /** 清理已完成命令的注册记录，释放内存。 */
    fun finish(id: String) {
        synchronized(lock) { entries.remove(id) }
    }
}

/**
 * **设备侧命令执行**（2026-10-22）—— `heracles/device` 通道里 `exec.run` 的实现。
 *
 * 本文件是原 `DeviceShellRunner` 的**独立化改造**：逻辑照搬，但
 * **不再依赖 `dev.heracles.core.exec`**（那个模块已被删除，后端改 Dart 重写）。
 * 原来由 `:core` 提供的 `ShellResult` / `ShellRunner` / `Contract.Shell.MAX_CAPTURED_BYTES`
 * 现在都在本文件里自有定义 —— 契约形状改成通道要的
 * `{ok, code, stdout, stderr, timedOut}`。
 *
 * ## 为什么 App 需要它（不能直接 `ProcessBuilder`）
 *
 * App 自己**没有 shell 身份**：`ProcessBuilder("sh", …)` 在 Android 上以 App 自己的
 * UID 跑，连别人的东西都读不到。真正的 shell（UID 2000）或 root（UID 0）只能经
 * **Stellar / Shizuku** 拿 —— 那是 [DeviceShellManager] 的职责。
 *
 * ## 三条实现要点（每条都对应一个踩过的坑）
 *
 * ### ① 超时用「等锁 + 主动 destroy」，不用 `waitFor(timeout)`
 *
 * Stellar 给的是 `StellarRemoteProcess`，Shizuku 给的是 `IShizukuRemoteProcess`
 * —— 两者的 `waitFor` 重载**不保证一致**（一个是 `Process` 子类，一个是 AIDL）。
 * 依赖某个重载 = 编译期或运行期二选一的坑。
 * ⇒ 把 `waitFor()` 丢进单独线程，主线程用 [CountDownLatch] 等；超时就 `destroy()`。
 *
 * ### ② 两个流必须**并发**读
 *
 * 先读完 stdout 再读 stderr 会**死锁**：stderr 缓冲写满后子进程阻塞在写 stderr 上，
 * 而我们在等 stdout 结束。`javac` 输出量大时必现。
 *
 * ### ③ 输出各夹到 [MAX_CAPTURED_BYTES]（1MB），超了置 `truncated`
 *
 * `aapt2` 出错时能把同一段错误刷几十遍。不夹上限会把内存打爆。
 *
 * ## ⚠️ 只 kill **自己起的进程**（`AGENTS.md` 硬约束）
 *
 * 设备是用户的。本文件里唯一的 kill 是 [RemoteProc.destroy]，作用对象是
 * **本次 `exec.run` 刚起的那个子进程**（超时清理）。**绝不** `am force-stop` /
 * `kill -9` 任何用户 App，也不 `kill` 别人的 PID。
 */
class DeviceShell {
    companion object {
        private const val WAIT_POLL_MS = 50L
        private val commandRegistry = DeviceCommandRegistry()

        /**
         * stdout / stderr **各自**的上限：1MB。
         *
         * 与老的 `Contract.Shell.MAX_CAPTURED_BYTES`（8MB）不同 —— 那个是
         * "全量日志落盘"的上限；通道里回给 Dart 的是**进模型上下文**的东西，
         * 1MB 已经远超任何合理预算（约 25 万 token）。
         */
        const val MAX_CAPTURED_BYTES: Int = 1 * 1024 * 1024

        /** 没有可用的 shell 通道时的退出码（与超时、与真实 exit code 都区分开）。 */
        const val EXIT_NO_SHELL: Int = -2

        /** 默认超时：120 s（与老 `Contract.Shell.DEFAULT_TIMEOUT_SEC` 一致）。 */
        const val DEFAULT_TIMEOUT_MS: Long = 120_000

        /** 允许的**最大**超时：15 min。模型可以要更长时间，但必须有上限。 */
        const val MAX_TIMEOUT_MS: Long = 15 * 60_000

        /**
         * 把一条命令包进独立 session，并在收到终止信号时清理该进程组。
         *
         * `setsid` 让本命令不继承 Stellar server 的进程组；`kill -TERM 0`
         * 只作用于本 session 自己的进程组。`setsid` 必须是远端 argv[0]：
         * 外层再套一个 `sh -c setsid ...` 时，destroy() 只会杀掉外层 sh。
         */
        internal fun stellarCommandArgv(command: String): Array<String?> =
            arrayOf(
                "/system/bin/setsid",
                "/system/bin/sh",
                "-c",
                "trap 'kill -TERM 0' TERM HUP INT; " + command,
            )

        /** 单引号包裹（命令里出现单引号时用最朴素的转义）。 */
        internal fun sq(s: String): String = "'" + s.replace("'", "'\\''") + "'"
    }

    /**
     * 执行一条命令。
     *
     * @param cmd 整条命令（会以 `sh -c <cmd>` 执行，因此支持管道 / 重定向）
     * @param cwd **绝对路径**的工作目录；null / 空 = 不 `cd`。
     *            远程进程没有"工作目录"参数，所以 `cd` 与命令拼成一条。
     * @param timeoutMs 超时（毫秒）；`<= 0` 用 [DEFAULT_TIMEOUT_MS]，上限 [MAX_TIMEOUT_MS]
     * @return `{ok, code, stdout, stderr, timedOut, truncated?}` ——
     *         `ok` 恒等于 `code == 0 && !timedOut`；**任何失败都不抛**，用 `error` 说明
     */
    /** 注册一条命令执行记录以支持后续取消跟踪。 */
    fun registerExecution(executionId: String): Boolean =
        commandRegistry.register(executionId)

    /** 请求取消指定执行 ID 对应的正在运行或待启动命令。 */
    fun cancelExecution(executionId: String): Boolean =
        commandRegistry.cancel(executionId)

    /** 清理指定执行 ID 对应的命令注册记录。 */
    fun finishExecution(executionId: String) {
        commandRegistry.finish(executionId)
    }

    /** 执行一条 shell 命令并返回包含退出码、输出及超时与取消状态的映射。 */
    suspend fun run(
        cmd: String,
        cwd: String?,
        timeoutMs: Long,
        executionId: String,
    ): Map<String, Any?> {
        try {
            return withContext(Dispatchers.IO) {
            val started = System.currentTimeMillis()
            val budget = when {
                timeoutMs <= 0 -> DEFAULT_TIMEOUT_MS
                timeoutMs > MAX_TIMEOUT_MS -> MAX_TIMEOUT_MS
                else -> timeoutMs
            }

            val route = runCatching { DeviceShellManager.currentRoute() }
                .getOrDefault(DeviceShellManager.Route.NONE)
            if (route == DeviceShellManager.Route.NONE) {
                // ★ 2026-11-18 真机反馈：服务在跑但**没授权**时，旧实现直接报错 ——
                //   用户手里根本看不到授权框，只能去管理器里翻。这里主动发起授权：
                //   Stellar / Shizuku 各自弹自己的授权对话，同意后立即执行本条命令。
                //
                // ⚠️ 这一次执行走的是管理器的 request-then-run（授权框的回调里执行），
                //   因此不经过本文件的 cancelRegistry / 超时切片；授权完成后的后续命令
                //   仍走正常路径。这里只对"首次授权"这一条命令成立。
                // ★ 2026-12-04：Stellar / Shizuku 都没路由时，先看无线 ADB
                //   （用户要求「通过配对码配对直接对手机调试」）。已配对并配置
                //   host+port 时用打包的 adb 执行；没配置返回 null，继续走原错误。
                val fullCmdForWireless = buildString {
                    append("umask 0000; ")
                    if (!cwd.isNullOrBlank()) append("cd ${sq(cwd)} && ")
                    append(cmd)
                }
                val wireless = runCatching {
                    DeviceShellManager.runWirelessIfConfigured(fullCmdForWireless)
                }.getOrNull()
                if (wireless != null) {
                    return@withContext result(
                        code = if (wireless.first) 0 else 1,
                        stdout = if (wireless.first) wireless.second else "",
                        stderr = if (wireless.first) "" else wireless.second,
                        timedOut = false,
                    )
                }
                val diag = runCatching { DeviceShellManager.diagnostics() }
                    .getOrDefault(emptyMap())
                val serviceRunning =
                    diag["stellarRunning"] == true || diag["shizukuPing"] == true
                if (serviceRunning) {
                    val deferred = CompletableDeferred<Pair<Boolean, String>>()
                    val fullCmd = buildString {
                        append("umask 0000; ")
                        if (!cwd.isNullOrBlank()) append("cd ${sq(cwd)} && ")
                        append(cmd)
                    }
                    DeviceShellManager.requestPermissionAndRun(fullCmd) { ok, out ->
                        deferred.complete(ok to out)
                    }
                    val waitMs = timeoutMs.coerceAtLeast(1_000L)
                    val got = withTimeoutOrNull(waitMs + 5_000L) { deferred.await() }
                    if (got == null) {
                        return@withContext result(
                            code = -1,
                            stdout = "",
                            stderr = "等待授权/执行超时（${waitMs}ms）—— 请在管理器里确认授权",
                            timedOut = true,
                        )
                    }
                    return@withContext result(
                        code = if (got.first) 0 else 1,
                        stdout = if (got.first) got.second else "",
                        stderr = if (got.first) "" else got.second,
                        timedOut = false,
                    )
                }
                return@withContext result(
                    code = EXIT_NO_SHELL,
                    stdout = "",
                    stderr = DeviceShellManager.unavailableReason(),
                    timedOut = false,
                )
            }
            if (commandRegistry.wasCancelled(executionId)) {
                return@withContext result(
                    code = -1,
                    stdout = "",
                    stderr = "命令在启动前已取消",
                    timedOut = false,
                    cancelled = true,
                )
            }

            // ★ 2026-10-22 真机实测修：**shell 创建的文件 App 读不了（EACCES）**
            //
            // ## 现场
            //
            // 模型用 `run_shell_command` 写 `a.txt` / `b.txt` 成功，
            // 紧接着用 `read_file` 读同一批文件 ⇒ **EACCES**。
            // 模型自己都发现了："通过 shell 的 cat 校验内容正常，
            // 应该是工具层的权限问题"。
            //
            // ## 根因
            //
            // 远程进程（Shizuku/Stellar）以 **shell 身份**跑，它创建的
            // 文件属 shell 的 umask（通常 0022 ⇒ 0644/0755 还行，
            // 但外层应用或 provider 的 umask 可能是 0007/0077 ⇒ 0660/0700），
            // 而 App 是**另一个 UID** ⇒ 外置存储（FUSE）只看 mode 位、
            // 不看附加组 ⇒ 直接 EACCES。
            //
            // ## 修法
            //
            // 在**每条命令前**加 `umask 0000`：让 shell 写出的文件是
            // 0666、目录是 0777 —— 同机上的 App 就能读。
            // 这是「让 agent 自己写的文件自己读得回来」的最低成本修法；
            // 更彻底的做法是产出后统一 `chmod -R a+rwX`，但那要再扫一遍目录树。
            //
            // ⚠️ 安全性说明：这些路径都在**用户自己的工作区**里，
            //    放宽的是本项目产物的权限，不涉及系统目录。
            val full = buildString {
                append("umask 0000; ")
                if (!cwd.isNullOrBlank()) append("cd ${sq(cwd)} && ")
                append(cmd)
            }

            val proc = try {
                launch(route, full)
            } catch (e: Throwable) {
                return@withContext result(
                    code = EXIT_NO_SHELL,
                    stdout = "",
                    stderr = "无法启动远程进程（${route.label}）：" +
                        "${e.javaClass.simpleName}: ${e.message}",
                    timedOut = false,
                )
            }
            try {
            val attached = commandRegistry.attach(executionId) { proc.destroy() }

            // ---- 并发读两个流（见类注释 ②）----
            val outBuf = StringBuilder()
            val errBuf = StringBuilder()
            val outCut = java.util.concurrent.atomic.AtomicBoolean(false)
            val errCut = java.util.concurrent.atomic.AtomicBoolean(false)
            val t1 = Reader(proc.stdout, outBuf, outCut, "heracles-sh-out").also { it.start() }
            val t2 = Reader(proc.stderr, errBuf, errCut, "heracles-sh-err").also { it.start() }

            // ---- 等退出（见类注释 ①）----
            val done = CountDownLatch(1)
            var exit = -1
            Thread({
                exit = runCatching { proc.waitFor() }.getOrDefault(-1)
                commandRegistry.markCompleted(executionId)
                done.countDown()
            }, "heracles-sh-wait").apply { isDaemon = true; start() }

            var finished = awaitProcess(done, budget.coerceAtLeast(1), executionId)
            var cancelled = commandRegistry.wasCancelled(executionId)
            var timedOut = false
            if (!finished && !cancelled) {
                timedOut = commandRegistry.markTimedOut(executionId)
                cancelled = commandRegistry.wasCancelled(executionId)
            }
            if (!finished && (timedOut || cancelled || !attached)) {
                // ★ 这里杀的是**我们自己刚起的那个子进程**，不是用户设备上的应用
                runCatching { proc.destroy() }
                finished = done.await(3, TimeUnit.SECONDS)
            }
            t1.join(2_000)
            t2.join(2_000)

            val outTrunc = outCut.get()
            val errTrunc = errCut.get()
            val m = result(
                code = if (finished) exit else EXIT_NO_SHELL,
                stdout = cap(outBuf.toString()),
                stderr = cap(errBuf.toString()),
                timedOut = timedOut,
                cancelled = cancelled || commandRegistry.wasCancelled(executionId),
            ).toMutableMap()

            // 没有退出码时用 -1，不伪装成 shell 的 124 等约定。
            if (timedOut || !finished || m["cancelled"] == true) m["code"] = -1
            m["durationMs"] = System.currentTimeMillis() - started

            // ★ 2026-10-22 真机实测修：**让 App 读得回 shell 写的文件** ★
            //
            // ## 现场（`.jsonl` 原始 bytes）
            //
            // ```
            // run_shell_command: echo "hello" > c.txt   → 成功，ls -l 显示 -rw-rw---- shell ext_data_rw
            // read_file c.txt  → EACCES (Permission denied)
            // ```
            //
            // ## 为什么前面的 `umask 0000` 没用
            //
            // **外置存储（FUSE）不看 umask** —— 它按挂载参数强制 fmask/dmask，
            // 建出来的文件恒为 0660、目录 0770（`实测-03` 坑 13 早就记过这点，
            // 本轮又踩了一次，且用实测再次确认：加了 umask 之后**仍是 0660**）。
            //
            // ## 所以只能显式 chmod
            //
            // 坑 13 的三条对策里，②就是"shell 产出统一 `chmod -R a+rwX`"。
            // 放在每条命令**成功之后**做，且：
            // · 只对 `cwd`（工作区根）做，不碰系统目录
            // · **best-effort**：chmod 失败不影响命令本身的成败（不能因为
            //   "权限没修好"就把一条成功的命令报成失败）
            // · 5 秒上限：大项目上别把一次 `ls` 拖成十秒
            if (finished && !timedOut && m["cancelled"] != true && exit == 0 && !cwd.isNullOrBlank()) {
                // 注意：`launch()` 返回的是本类的 `RemoteProc`（stdout/stderr/waitFor/destroy），
                // **不是** `java.lang.Process` —— 所以关流走 `stdout.close()`。
                val fix: RemoteProc? = runCatching {
                    launch(route, "chmod -R a+rwX ${sq(cwd)} 2>/dev/null; true")
                }.getOrNull()
                if (fix != null) {
                    runCatching {
                        val done = CountDownLatch(1)
                        Thread({
                            runCatching { fix.waitFor() }
                            done.countDown()
                        }, "heracles-chmod").apply { isDaemon = true; start() }
                        if (!done.await(5, TimeUnit.SECONDS)) {
                            runCatching { fix.destroy() }
                        }
                        runCatching { fix.stdout.close() }
                        runCatching { fix.stderr.close() }
                    }
                }
            }

            if (timedOut) {
                m["error"] = "命令超时（${budget} ms），已终止该子进程"
            } else if (m["cancelled"] == true) {
                m["error"] = "命令已取消，已请求终止该子进程"
            } else if (outTrunc || errTrunc) {
                m["truncated"] = true
                m["truncatedNote"] =
                    "输出超过 ${MAX_CAPTURED_BYTES}B 上限，已截断（stdout=${outTrunc}，" +
                        "stderr=${errTrunc}）"
            }
            m
            } finally {
                // Also covers coroutine cancellation, reader setup failures and
                // a process that ignored the cancellation request.
                runCatching { proc.destroy() }
            }
            }
        } catch (e: CancellationException) {
            commandRegistry.cancel(executionId)
            throw e
        }
    }

    /** 轮询等待子进程结束，并在超时、取消或协程取消时及时返回。 */
    private suspend fun awaitProcess(
        done: CountDownLatch,
        timeoutMs: Long,
        executionId: String,
    ): Boolean {
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        while (true) {
            currentCoroutineContext().ensureActive()
            if (commandRegistry.wasCancelled(executionId)) return done.count == 0L
            val remaining = deadline - System.nanoTime()
            if (remaining <= 0L) return false
            val slice = minOf(
                remaining,
                TimeUnit.MILLISECONDS.toNanos(WAIT_POLL_MS),
            )
            if (done.await(slice, TimeUnit.NANOSECONDS)) return true
        }
    }

    // ------------------------------------------------------------------ 形状

    /** 统一返回形状。`ok` 是**派生值**，不单独传 —— 避免两处真相打架。 */
    private fun result(
        code: Int,
        stdout: String,
        stderr: String,
        timedOut: Boolean,
        cancelled: Boolean = false,
    ): Map<String, Any?> = mapOf(
        "ok" to (code == 0 && !timedOut && !cancelled),
        "code" to code,
        "stdout" to stdout,
        "stderr" to stderr,
        "timedOut" to timedOut,
        "cancelled" to cancelled,
    )

    // ------------------------------------------------------------------ 进程

    /** 远程进程的最小抽象 —— 两个管理器的流类型不同，收敛到这里。 */
    private interface RemoteProc {
        val stdout: InputStream
        val stderr: InputStream
        /** 阻塞等待远程进程退出并返回其退出码。 */
        fun waitFor(): Int
        /** 终止远程进程及其关联资源。 */
        fun destroy()
    }

    /** 根据当前可用路由（Stellar 或 Shizuku）启动远程命令进程。 */
    private fun launch(route: DeviceShellManager.Route, command: String): RemoteProc =
        when (route) {
            // Stellar 的 destroy() 只终止远端外层进程；StellarProc 会把
            // setsid 作为 argv[0]，并在 TERM/HUP/INT 时终止本命令的进程组，
            // 让 cancel/timeout 覆盖本次命令树。kill 的目标是本命令自己的
            // 进程组（0），不是按 PID/包名扫描用户进程。
            DeviceShellManager.Route.STELLAR -> StellarProc(command)
            DeviceShellManager.Route.SHIZUKU -> ShizukuProc(command)
            // 无线 ADB 不在这里创建远程进程：由 `run()` 的同步分支处理。
            DeviceShellManager.Route.WIRELESS_ADB ->
                error("无线 ADB 路由由 DeviceShell 的同步分支处理")
            DeviceShellManager.Route.NONE -> error("无可用路由")
        }

    /** Stellar：流是普通 `InputStream`。 */
    private class StellarProc(command: String) : RemoteProc {
        // 直接把 setsid 作为远端 argv[0]，不要套一层 `sh -c setsid ...`：
        // 后者会让 destroy() 只杀外层 sh，setsid 及其子进程继续存活。
        private val p = roro.stellar.Stellar.newProcess(
            Companion.stellarCommandArgv(command),
            null,
            null,
        )
        override val stdout: InputStream get() = p.inputStream
        override val stderr: InputStream get() = p.errorStream
        /** 阻塞等待 Stellar 进程退出并返回退出码。 */
        override fun waitFor(): Int = p.waitFor()
        /** 销毁 Stellar 进程并忽略终止过程中的异常。 */
        override fun destroy() {
            runCatching { p.destroy() }
        }
    }

    /** Shizuku：流是 `ParcelFileDescriptor`，必须包一层。 */
    private class ShizukuProc(command: String) : RemoteProc {
        private val p = run {
            val binder = rikka.shizuku.Shizuku.getBinder()
                ?: throw IllegalStateException("Shizuku binder 不可用")
            val wrapped = rikka.shizuku.ShizukuBinderWrapper(binder)
            val svc = moe.shizuku.server.IShizukuService.Stub.asInterface(wrapped)
            svc.newProcess(arrayOf("sh", "-c", command), null, null)
        }
        override val stdout: InputStream
            get() = android.os.ParcelFileDescriptor.AutoCloseInputStream(p.inputStream)
        override val stderr: InputStream
            get() = android.os.ParcelFileDescriptor.AutoCloseInputStream(p.errorStream)
        /** 阻塞等待 Shizuku 进程退出并返回退出码。 */
        override fun waitFor(): Int = p.waitFor()
        /** 销毁 Shizuku 进程并忽略终止过程中的异常。 */
        override fun destroy() {
            runCatching { p.destroy() }
        }
    }

    /**
     * 读到 EOF 为止，**但到上限就停**（不是读完再切）。
     *
     * 为什么到上限就停：`aapt2 -v` 的输出可以是几百 MB，读完再截
     * 等于把内存先打爆一次。停掉之后 `cut` 置 true，调用方据此置 `truncated`。
     */
    private class Reader(
        private val input: InputStream,
        private val sink: StringBuilder,
        private val cut: java.util.concurrent.atomic.AtomicBoolean,
        name: String,
    ) : Thread(name) {
        init {
            isDaemon = true
        }

        /** 持续读取进程输出流直到 EOF，并在超出上限后丢弃多余内容但保持排空。 */
        override fun run() {
            try {
                val r = input.bufferedReader()
                val buf = CharArray(8 * 1024)
                while (true) {
                    val n = r.read(buf)
                    if (n < 0) break
                    if (sink.length >= MAX_CAPTURED_BYTES) {
                        cut.set(true)
                        // 不再累积，但要继续把流读空 —— 否则子进程会因写满管道而卡住
                        continue
                    }
                    val room = MAX_CAPTURED_BYTES - sink.length
                    val take = if (n <= room) n else room
                    sink.appendRange(buf, 0, take)
                    if (take < n) cut.set(true)
                }
            } catch (_: Throwable) {
                // 进程被 destroy 时读会抛 —— 这不是错误，不要污染输出
            }
        }
    }

    /** 兜底夹一次（Reader 已限长，这里防的是"字符串本身超了"的边界）。 */
    private fun cap(text: String): String =
        if (text.length > MAX_CAPTURED_BYTES) {
            text.substring(0, MAX_CAPTURED_BYTES) + "\n…（输出过大，已截断）"
        } else {
            text
        }

    /** 单引号包裹（命令里出现单引号时用最朴素的转义）。 */
    private fun sq(s: String): String = Companion.sq(s)
}
