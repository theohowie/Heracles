package com.theohowie.heracles.bridge

import android.content.Context
import android.content.pm.PackageManager
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import roro.stellar.Stellar
import rikka.shizuku.Shizuku

/**
 * **双管理器统一入口**（2026-10-16，用户需求「A、C 两个都要支持」）。
 *
 * ## 背景：为什么要同时支持两个
 *
 * · **Shizuku**（`moe.shizuku.privileged.api`）—— 生态主流，ADB 启动
 * · **Stellar**（`roro.stellar.manager`）—— Shizuku 的**深度定制分支**，
 *   支持 ADB **或 Root** 启动，能力更强（含 `grantRuntimePermission` 等
 *   被 Shizuku 弃用的 API）
 *
 * 两者**可共存**（不同包名 / 不同 Provider Authority），用户装哪个都可能。
 * 本类在运行时**自动选择可用的那个** —— 用户不需要关心用的是什么。
 *
 * ## 选择策略（优先级）
 *
 * 1. **Stellar 优先** —— 它能力更强（Root 模式可写系统属性、授予别人权限），
 *    且是用户明确要求接入的
 * 2. 退到 **Shizuku** —— Stellar 未运行/未安装时
 * 3. 都没有 → 返回明确的失败原因，引导用户启动其中之一
 *
 * ## 与 ShizukuManager 的关系
 *
 * `ShizukuManager` 保留（它的 `diagnostics()` 仍被设备权限页使用）；
 * 本类是**执行入口**的统一封装，两者不重复。
 */
object DeviceShellManager {

    const val REQUEST_CODE = 2001

    /**
     * Stellar 权限结果监听器由 SDK 投递到主线程；远程进程的创建与 waitFor
     * 必须在这个执行器上完成，不能阻塞 UI 线程。
     */
    private val stellarCommandExecutor: Executor =
        Executors.newCachedThreadPool { task ->
            Thread(task, "heracles-stellar").apply { isDaemon = true }
        }

    /** 执行路由：谁在提供 shell 能力 */
    enum class Route(val label: String) {
        /** Stellar 服务（能力更强，优先）*/
        STELLAR("Stellar"),

        /** Shizuku 服务 */
        SHIZUKU("Shizuku"),

        /** 无线 ADB（2026-12-04 新增：配对码直连，Stellar/Shizuku 都不可用时兜底）*/
        WIRELESS_ADB("无线 ADB"),

        /** 两者都不可用 */
        NONE("无"),
    }

    /** Stellar 的健康状态（含 Root/ADB 模式区分）*/
    data class StellarStatus(
        val available: Boolean,
        val granted: Boolean,
        /** 服务 UID：0=Root，2000=ADB */
        val uid: Int = -1,
    ) {
        /** 是否 Root 模式（能力最强）*/
        val isRoot: Boolean get() = uid == 0
    }

    /** 查询 Stellar 服务连接状态、授权状态及运行 UID。 */
    fun stellarStatus(): StellarStatus = try {
        val ping = Stellar.pingBinder()
        StellarStatus(
            available = ping,
            granted = ping && Stellar.checkSelfPermission(PERMISSION),
            uid = if (ping) runCatching { Stellar.uid }.getOrDefault(-1) else -1,
        )
    } catch (e: Throwable) {
        StellarStatus(false, false)
    }

    /** 查询 Shizuku 服务连接状态、授权状态及版本是否低于 v11。 */
    fun shizukuStatus(): Triple<Boolean, Boolean, Boolean> = try {
        val ping = Shizuku.pingBinder()
        val pre = runCatching { Shizuku.isPreV11() }.getOrDefault(false)
        val granted = ping && !pre &&
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        Triple(ping, granted, pre)
    } catch (e: Throwable) {
        Triple(false, false, false)
    }

    /** 当前实际路由（Stellar 优先）*/
    fun currentRoute(): Route {
        val s = stellarStatus()
        if (s.available && s.granted) return Route.STELLAR
        val (szPing, szGranted, _) = shizukuStatus()
        if (szPing && szGranted) return Route.SHIZUKU
        return Route.NONE
    }

    /**
     * **执行路由快照**（2026-12-04 用户问「连上了 shizuku 或者 staller 有什么用呢？」）。
     *
     * 只报真实状态：谁在提供 shell、能否执行命令、还差什么。
     * `exec.available` = 有任意一条能真正执行命令的路由（含已配置的无线 ADB）。
     */
    fun routeSnapshot(): Map<String, Any?> {
        val stellar = stellarStatus()
        val (szPing, szGranted, szPre) = shizukuStatus()
        val app = appContext
        val wirelessConfigured = app != null &&
            (runCatching {
                val p = app.getSharedPreferences("heracles_wireless_adb", Context.MODE_PRIVATE)
                (p.getString("host", "") ?: "").isNotEmpty() && p.getInt("port", 0) > 0
            }.getOrDefault(false))
        val route = currentRoute()
        val effective = when {
            route == Route.STELLAR -> Route.STELLAR
            route == Route.SHIZUKU -> Route.SHIZUKU
            wirelessConfigured -> Route.WIRELESS_ADB
            else -> Route.NONE
        }
        return mapOf(
            "ok" to true,
            "route" to effective.name,
            "label" to when (effective) {
                Route.STELLAR -> if (stellar.isRoot) "Stellar · Root" else "Stellar · ADB"
                Route.SHIZUKU -> "Shizuku"
                Route.WIRELESS_ADB -> "无线 ADB"
                Route.NONE -> "无"
            },
            "available" to (effective != Route.NONE),
            "stellarAvailable" to stellar.available,
            "stellarGranted" to stellar.granted,
            "stellarUid" to stellar.uid,
            "shizukuPing" to szPing,
            "shizukuGranted" to szGranted,
            "shizukuPreV11" to szPre,
            "wirelessConfigured" to wirelessConfigured,
        )
    }

    /** Stellar 的权限名（Stellar 用多权限模型，基础权限是这个）。*/
    private const val PERMISSION = "stellar"

    /**
     * **请求授权并执行命令**（自动选择管理器）。
     *
     * @param command 以 shell/root 身份执行的命令
     * @param onResult 回调在**未知线程**；`route` 告诉调用方实际走的是谁
     */
    fun requestPermissionAndRun(
        command: String,
        onResult: (success: Boolean, output: String) -> Unit,
    ) {
        // ---- ① Stellar 可用（含未授权 → 弹它的授权框）----
        val s = stellarStatus()
        if (s.available) {
            if (s.granted) {
                runViaStellar(command, onResult)
            } else {
                stellarRequestThenRun(command, onResult)
            }
            return
        }

        // ---- ② 退到 Shizuku ----
        val (szPing, szGranted, _) = shizukuStatus()
        if (szPing) {
            if (szGranted) {
                ShizukuManager.runCommand(command, onResult)
            } else {
                ShizukuManager.requestPermissionAndRun(command, onResult)
            }
            return
        }

        // ---- ③ 退到无线 ADB（2026-12-04：用户要求「通过配对码配对直接对手机调试」）----
        //   只在 Stellar / Shizuku 都不可用时兜底；已配对/连接状态来自
        //   WirelessAdbBridge 的持久化 + 真实 adb 调用，不是猜的。
        if (runViaWirelessAdb(command, onResult)) return

        onResult(
            false,
            "未检测到 Stellar / Shizuku / 无线 ADB —— " +
                "请在其中一个管理器中启动服务，或在「设备权限 › 无线 ADB」里配对",
        )
    }

    /** 强制执行一次（自动选路，不做"已有权限就跳过"的优化）*/
    fun forceRequestAndRun(
        command: String,
        onResult: (success: Boolean, output: String) -> Unit,
    ) {
        val s = stellarStatus()
        if (s.available) {
            stellarRequestThenRun(command, onResult)
            return
        }
        val (szPing, _, _) = shizukuStatus()
        if (szPing) {
            ShizukuManager.forceRequestPermissionAndRun(command, onResult)
            return
        }
        if (runViaWirelessAdb(command, onResult)) return
        onResult(false, "未检测到 Stellar / Shizuku / 无线 ADB 服务")
    }

    /**
     * 无线 ADB 兜底执行（2026-12-04）。
     *
     * 返回 `null` = 完全没配置（调用方继续报"没有 shell"）；非 null = 真跑了
     * adb（成功/失败都返回真实结果）。
     */
    fun runWirelessIfConfigured(command: String): Pair<Boolean, String>? {
        val app = appContext ?: return null
        return WirelessAdbBridge.runShellIfConfigured(app, command)
    }

    /**
     * 无线 ADB 兜底执行（2026-12-04）。
     *
     * 返回 true = 已配置了无线 ADB 并把结果交给了 [onResult]（成功/失败都算，
     * 调用方不要再报"没有管理器"）；false = 完全没配置过，调用方继续走原来的
     * 「没有 shell」错误。
     */
    private fun runViaWirelessAdb(
        command: String,
        onResult: (Boolean, String) -> Unit,
    ): Boolean {
        val app = appContext ?: return false
        val runnable = Thread {
            val r = runCatching {
                WirelessAdbBridge.runShellIfConfigured(app, command)
            }.getOrNull()
            if (r != null) onResult(r.first, r.second)
        }.apply { isDaemon = true; name = "heracles-wireless-adb-shell" }
        // 先判"有没有配置"，没有就不要起线程/不要吞掉原错误。
        val prefs = app.getSharedPreferences("heracles_wireless_adb", Context.MODE_PRIVATE)
        val host = prefs.getString("host", "") ?: ""
        val port = prefs.getInt("port", 0)
        if (host.isEmpty() || port <= 0) return false
        runnable.start()
        return true
    }

    /**
     * Stellar 的权限结果由 SDK 投递到主线程；执行命令必须离开该线程。
     *
     * `executor` / `runner` 是测试注入点：生产路径提交到后台线程，测试可确认
     * 监听器返回时命令尚未同步执行。
     */
    internal fun handleStellarPermissionResult(
        requestCode: Int,
        allowed: Boolean,
        command: String,
        onResult: (Boolean, String) -> Unit,
        executor: Executor,
        runner: (String, (Boolean, String) -> Unit) -> Unit,
    ) {
        if (requestCode != REQUEST_CODE) return
        if (allowed) {
            executor.execute { runner(command, onResult) }
        } else {
            onResult(false, "Stellar 授权被拒绝")
        }
    }

    /** Stellar：请求权限 → 授权后执行 */
    private fun stellarRequestThenRun(
        command: String,
        onResult: (success: Boolean, output: String) -> Unit,
    ) {
        val listener =
            object : Stellar.OnRequestPermissionResultListener {
                /** 接收 Stellar 权限请求结果并异步执行挂起命令。 */
                override fun onRequestPermissionResult(
                    requestCode: Int,
                    allowed: Boolean,
                    onetime: Boolean,
                ) {
                    if (requestCode != REQUEST_CODE) return
                    Stellar.removeRequestPermissionResultListener(this)
                    // Stellar 通过主线程 Handler 回调；这里不能同步 waitFor 远程进程。
                    handleStellarPermissionResult(
                        requestCode = requestCode,
                        allowed = allowed,
                        command = command,
                        onResult = onResult,
                        executor = stellarCommandExecutor,
                        runner = ::runViaStellarBlocking,
                    )
                }
            }
        Stellar.addRequestPermissionResultListener(listener)
        try {
            Stellar.requestPermission(PERMISSION, REQUEST_CODE)
        } catch (e: Throwable) {
            Stellar.removeRequestPermissionResultListener(listener)
            onResult(false, "无法请求 Stellar 授权：${e.message}")
        }
    }

    /**
     * Stellar：执行命令（UID 2000 shell 或 UID 0 root）。
     *
     * `Stellar.newProcess` 是**公开 API**（Shizuku 已弃用同类方法，
     * Stellar 保留了 —— javap 验证：`public StellarRemoteProcess newProcess(...)`）。
     * 它的流是**普通 InputStream**（不像 Shizuku 的 ParcelFileDescriptor），
     * 所以直接 `bufferedReader()` 即可。
     */
    private fun runViaStellar(
        command: String,
        onResult: (success: Boolean, output: String) -> Unit,
    ) {
        stellarCommandExecutor.execute {
            runViaStellarBlocking(command, onResult)
        }
    }

    /** 只能在 [stellarCommandExecutor] 的线程调用；内部会同步等待远程进程。 */
    private fun runViaStellarBlocking(
        command: String,
        onResult: (success: Boolean, output: String) -> Unit,
    ) {
        try {
            val process =
                Stellar.newProcess(arrayOf("sh", "-c", command), null, null)
            val output = process.inputStream.bufferedReader().use { it.readText() }
            val err = process.errorStream.bufferedReader().use { it.readText() }
            val code = process.waitFor()
            runCatching { process.destroy() }
            val text = (output + err).trim()
            onResult(code == 0, text.ifEmpty { "exit=$code" })
        } catch (e: Throwable) {
            onResult(false, "Stellar 执行失败：${e.message}")
        }
    }

    /**
     * **设备 shell 不可用时，给模型的具体原因**（2026-11-18 真机反馈）。
     *
     * ## 修的是什么
     *
     * 真机上 Stellar 服务明明在跑（`stellar_server` 进程存在），但 Heracles 没拿到
     * `stellar` 权限 ⇒ `currentRoute()` 返回 NONE ⇒ 旧文案一律说「未检测到服务」，
     * 用户会以为服务没启动、反复重启管理器。
     *
     * 这里按**真实诊断**分三种情况说人话：服务在跑但没授权 / 服务没跑 / 都没有。
     * 纯函数（输入 diagnostics 映射），便于单测。
     */
    fun unavailableReason(diag: Map<String, Any?> = diagnostics()): String {
        val stellarRunning = diag["stellarRunning"] == true
        val stellarGranted = diag["stellarGranted"] == true
        val shizukuPing = diag["shizukuPing"] == true
        val shizukuGranted = diag["shizukuGranted"] == true
        return when {
            stellarRunning && !stellarGranted ->
                "Stellar 正在运行，但 Heracles 还没有获得 stellar 授权 —— " +
                    "请到 Stellar 管理器里给本应用授权后重试。"
            shizukuPing && !shizukuGranted ->
                "Shizuku 正在运行，但 Heracles 还没有获得授权 —— " +
                    "请在 Shizuku 里允许本应用后重试。"
            else ->
                "未检测到 Stellar / Shizuku / 无线 ADB 服务 —— " +
                    "请先在其中一个管理器里启动服务，或在「设备权限 › 无线 ADB」里配对" +
                    "（设备权限页可查看状态）。"
        }
    }
    /**
     * **诊断信息**（给设备权限页显示）——
     * 把两个管理器的真实状态都摊开，用户不必猜。
     */
    fun diagnostics(): Map<String, Any?> {
        val s = stellarStatus()
        val (szPing, szGranted, szPre) = shizukuStatus()
        val route = currentRoute()
        return mapOf(
            // 统一结论
            "route" to route.label,
            "stellarInstalled" to isInstalled(StellarManagerPackage),
            "stellarRunning" to s.available,
            "stellarGranted" to s.granted,
            "stellarUid" to s.uid,
            "stellarRoot" to s.isRoot,
            "shizukuInstalled" to isInstalled(ShizukuManagerPackage),
            "shizukuPing" to szPing,
            "shizukuGranted" to szGranted,
            "shizukuPreV11" to szPre,
        )
    }

    private const val STELLAR_MANAGER_PACKAGE = "roro.stellar.manager"
    private const val SHIZUKU_MANAGER_PACKAGE = "moe.shizuku.privileged.api"

    /** 为常量取别名（Kotlin 里 const 不能直接引用另一个 const 的同名字符串）*/
    private const val StellarManagerPackage = STELLAR_MANAGER_PACKAGE
    private const val ShizukuManagerPackage = SHIZUKU_MANAGER_PACKAGE

    /** 管理器是否已安装 */
    private fun isInstalled(pkg: String): Boolean = try {
        appContext?.packageManager?.getPackageInfo(pkg, 0) != null
    } catch (e: Throwable) {
        false
    }

    /** 由 MainActivity 注入（诊断需要它查已安装包）*/
    @Volatile
    var appContext: Context? = null
}
