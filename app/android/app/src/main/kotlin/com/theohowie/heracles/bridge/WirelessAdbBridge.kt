package com.theohowie.heracles.bridge

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.TimeUnit

/**
 * **无线 ADB（开发者选项 → 无线调试）直连**（2026-12-04 用户要求）。
 *
 * ## 用户报的问题
 *
 * 「无线调试adb没有做适配（不可以直接连接手机开发者的无线调试，通过配对码
 * 配对直接对手机调试）」。
 *
 * 以前的实现只在 sandbox 模块里有 CLI 版无线 ADB（依赖外部 `adb` 二进制），
 * App 内没有入口、也没有可执行的 adb；设置页只能显示「无线 ADB 不可用」。
 *
 * ## 本实现的取舍（为什么把 adb 二进制打进 APK）
 *
 * 自己实现 ADB 协议（SPAKE2 配对 + TLS）是可行但巨大的工程；Android 10+
 * 又只允许从 [Context.getApplicationInfo] 的 `nativeLibraryDir` 执行可执行文件
 * （W^X），所以：
 * - 把静态 aarch64 `adb`（Android SDK platform-tools，Apache-2.0，实测在
 *   本机 Android 17 上可直接运行）打包成 `jniLibs/arm64-v8a/libadb.so`；
 * - 运行时从 `nativeLibraryDir/libadb.so` 调用：`pair` / `connect` /
 *   `-s host:port shell <cmd>` 全部走 Google 官方 adb 客户端实现，
 *   配对密钥由 adb 自己在 `$HOME/.android/adbkey` 生成（HOME 指向 App 私有目录）。
 *
 * ## 诚实边界
 *
 * - 配对需要用户把系统「无线调试 → 使用配对码配对设备」里的**配对码 + 配对端口**
 *   填进来；连接执行还需要「IP 地址和端口」。这些状态全部来自真实进程输出，
 *   失败就回真实 stderr，**不伪造已配对/已连接**。
 * - 静态 adb 只有 arm64 版本；其它 ABI 的设备会得到 binaryReady=false。
 * - adb server 用独立端口（[SERVER_PORT]），与用户 PC 上的 adb 不冲突。
 */
class WirelessAdbBridge(private val context: Context) {

    companion object {
        const val CHANNEL = "heracles/wireless_adb"

        /** adb server 端口（独立于主机 5037，避免和 PC 的 adb 抢端口）。 */
        const val SERVER_PORT = "5038"

        const val PREFS = "heracles_wireless_adb"
        const val KEY_PAIRED = "paired"
        const val KEY_HOST = "host"
        const val KEY_PORT = "port"
        private const val MAX_OUTPUT = 1_000_000L

        /** 连接端口（由通知配对服务发现后写入，供自动连接用）。 */
        @JvmStatic
        fun storedConnectPort(context: Context): Int =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getInt(KEY_PORT, 0)

        /** 供 [DeviceShellManager] 在「Shizuku/Stellar 都不可用」时兜底执行。 */
        @JvmStatic
        fun runShellIfConfigured(
            context: Context,
            command: String,
            timeoutMs: Long = 5 * 60 * 1000L,
        ): Pair<Boolean, String>? {
            val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val host = p.getString(KEY_HOST, "") ?: ""
            val port = p.getInt(KEY_PORT, 0)
            if (p.getBoolean(KEY_PAIRED, false).not() && host.isEmpty()) return null
            if (host.isEmpty() || port <= 0) return null
            val bridge = WirelessAdbBridge(context)
            val out = bridge.exec(
                arrayOf("-s", "$host:$port", "shell", command),
                timeoutMs,
            )
            val ok = out.code == 0 && !out.timedOut
            val text = out.output.ifBlank { "exit=${out.code}" }
            return ok to text
        }
    }

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs =
        appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)



    // ---------------------------------------------------------------- 通道

    /** 注册无线 ADB 的 Flutter MethodChannel 处理器。 */
    fun register(messenger: io.flutter.plugin.common.BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            Thread {
                val reply: Map<String, Any?> = try {
                    when (call.method) {
                        "status" -> status()
                        "selfTest" -> selfTest()
                        "pair" -> pair(
                            call.argument<String>("host") ?: "",
                            call.argument<Int>("pairPort") ?: 0,
                            call.argument<String>("pairingCode") ?: "",
                        )
                        "connect" -> connect(
                            call.argument<String>("host") ?: "",
                            call.argument<Int>("port") ?: 0,
                        )
                        "disconnect" -> disconnect()
                        // 2026-12-04：引导页的三处系统跳转（关于手机 /
                        // 开发者选项 / 无线调试）。只负责把用户送到系统页，
                        // 开关本身由用户拨 —— 不伪造「已打开」。
                        "openAboutPhone" -> openSystemIntent(
                            Intent(Settings.ACTION_DEVICE_INFO_SETTINGS),
                        )
                        "openDeveloperOptions" -> openSystemIntent(
                            Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS),
                        )
                        "openWirelessDebugging" -> openWirelessDebugging()
                        // 2026-12-04（用户裁定）：像 Shizuku 一样直接弹通知，
                        // 在通知里输入配对码；配对端口用 mDNS 自动发现。
                        "startPairingNotification" -> startPairingNotification()
                        "cancelPairingNotification" -> cancelPairingNotification()
                        "run" -> runShell(
                            call.argument<String>("command") ?: "",
                            (call.argument<Int>("timeoutMs") ?: 120_000).toLong(),
                        )
                        else -> mapOf(
                            "ok" to false,
                            "error" to "未知方法：${call.method}",
                        )
                    }
                } catch (e: Throwable) {
                    mapOf(
                        "ok" to false,
                        "error" to "无线 ADB 调用失败：${e.javaClass.simpleName}: ${e.message}",
                    )
                }
                mainHandler.post { result.success(reply) }
            }.apply { isDaemon = true; name = "heracles-wireless-adb" }.start()
        }
    }

    // ---------------------------------------------------------------- 状态

    /** 查询本地 adb 二进制与无线调试配对连接状态。 */
    fun status(): Map<String, Any?> {
        val binary = binaryFile()
        val host = prefs.getString(KEY_HOST, "") ?: ""
        val port = prefs.getInt(KEY_PORT, 0)
        val paired = prefs.getBoolean(KEY_PAIRED, false)
        val reachable = host.isNotEmpty() && port > 0 && tcpReachable(host, port)
        return mapOf(
            "ok" to true,
            "binaryReady" to (binary != null),
            "binaryPath" to (binary?.absolutePath ?: ""),
            "paired" to paired,
            "host" to host,
            "port" to port,
            "reachable" to reachable,
            "serverPort" to SERVER_PORT,
        )
    }

    /** 自检：证明打进来的 adb 二进制真的能跑（`adb version`）。 */
    fun selfTest(): Map<String, Any?> {
        if (binaryFile() == null) {
            return mapOf(
                "ok" to false,
                "error" to "APK 里没有 arm64 的 adb（nativeLibraryDir/libadb.so 不存在）",
            )
        }
        val out = exec(arrayOf("version"), 15_000)
        return mapOf(
            "ok" to (out.code == 0 && !out.timedOut),
            "output" to out.output,
        )
    }

    // ---------------------------------------------------------------- 配对/连接

    /** 使用主机地址、配对端口与配对码执行无线 ADB 配对。 */
    fun pair(host: String, pairPort: Int, pairingCode: String): Map<String, Any?> {
        val h = host.trim()
        val code = pairingCode.trim()
        if (h.isEmpty() || pairPort <= 0 || code.isEmpty()) {
            return mapOf(
                "ok" to false,
                "error" to "配对需要 host、配对端口与配对码（来自系统「使用配对码配对设备」）",
            )
        }
        val out = exec(arrayOf("pair", "$h:$pairPort", code), 60_000)
        val ok = out.code == 0 && !out.timedOut &&
            out.output.contains("Successfully paired", ignoreCase = true)
        if (ok) {
            prefs.edit()
                .putBoolean(KEY_PAIRED, true)
                .putString(KEY_HOST, h)
                .apply()
        }
        return mapOf(
            "ok" to ok,
            "output" to out.output,
            "error" to if (ok) "" else "配对失败（adb 原始输出见 output）",
        )
    }

    /** 连接到指定主机与端口的无线 ADB 调试服务。 */
    fun connect(host: String, port: Int): Map<String, Any?> {
        val h = host.trim()
        if (h.isEmpty() || port <= 0) {
            return mapOf("ok" to false, "error" to "连接需要 IP 与端口（来自「无线调试」页）")
        }
        val out = exec(arrayOf("connect", "$h:$port"), 60_000)
        val low = out.output.lowercase()
        val ok = out.code == 0 && !out.timedOut &&
            (low.contains("connected to") || low.contains("already connected"))
        if (ok) {
            prefs.edit()
                .putString(KEY_HOST, h)
                .putInt(KEY_PORT, port)
                .apply()
        }
        return mapOf(
            "ok" to ok,
            "output" to out.output,
            "host" to h,
            "port" to port,
            "error" to if (ok) "" else "连接失败（adb 原始输出见 output）",
        )
    }

    /** 断开当前已记录的无线 ADB 调试连接。 */
    fun disconnect(): Map<String, Any?> {
        val host = prefs.getString(KEY_HOST, "") ?: ""
        val port = prefs.getInt(KEY_PORT, 0)
        if (host.isEmpty() || port <= 0) {
            return mapOf("ok" to true, "output" to "未连接")
        }
        val out = exec(arrayOf("disconnect", "$host:$port"), 30_000)
        return mapOf("ok" to (out.code == 0), "output" to out.output)
    }

    /** 在已连接的设备上执行一条命令（先 connect，再 shell）。 */
    fun runShell(command: String, timeoutMs: Long): Map<String, Any?> {
        val host = prefs.getString(KEY_HOST, "") ?: ""
        val port = prefs.getInt(KEY_PORT, 0)
        if (host.isEmpty() || port <= 0) {
            return mapOf(
                "ok" to false,
                "error" to "还没有连接：先在「无线 ADB」里完成配对并连接",
            )
        }
        if (command.trim().isEmpty()) {
            return mapOf("ok" to false, "error" to "命令为空")
        }
        exec(arrayOf("connect", "$host:$port"), 30_000)
        val out = exec(
            arrayOf("-s", "$host:$port", "shell", command),
            timeoutMs.coerceIn(1_000L, 10 * 60_000L),
        )
        val ok = out.code == 0 && !out.timedOut
        return mapOf(
            "ok" to ok,
            "output" to out.output,
            "exitCode" to out.code,
            "timedOut" to out.timedOut,
        )
    }

    // ------------------------------------------------------- 通知内输入配对码

    /**
     * 像 Shizuku 一样 **弹一条前台服务通知，让用户在通知里输入配对码**。
     *
     * 通知 / mDNS 发现 / RemoteInput 收码都在 [WirelessPairingService] 里：
     * 由它在前台服务内完成「发现端口 → 收码 → adb pair → adb connect」，
     * 页面关掉、Flutter 引擎不在时也能工作。
     */
    fun startPairingNotification(): Map<String, Any?> {
        if (binaryFile() == null) {
            return mapOf(
                "ok" to false,
                "error" to "APK 里没有 arm64 的 adb（nativeLibraryDir/libadb.so 不存在）",
            )
        }
        if (!notificationsAvailable()) {
            return mapOf(
                "ok" to false,
                "error" to "通知不可用：请在系统设置里允许 Heracles 发通知",
            )
        }
        WirelessPairingService.start(appContext)
        return mapOf("ok" to true)
    }

    /** 收掉配对通知并停止 mDNS 发现（用户点「取消配对通知」）。 */
    fun cancelPairingNotification(): Map<String, Any?> {
        WirelessPairingService.stop(appContext)
        return mapOf("ok" to true)
    }

    /** 检查应用是否具备系统通知权限且通知开关已启用。 */
    private fun notificationsAvailable(): Boolean {
        val runtimeOk = Build.VERSION.SDK_INT < 33 ||
            appContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        return runtimeOk &&
            NotificationManagerCompat.from(appContext).areNotificationsEnabled()
    }

    // ---------------------------------------------------------------- 系统跳转

    /**
     * 打开系统设置页。失败如实回 error（旧 ROM 上某些 action 可能没有对应页）。
     */
    private fun openSystemIntent(intent: Intent): Map<String, Any?> {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            appContext.startActivity(intent)
            mapOf("ok" to true)
        } catch (e: Throwable) {
            mapOf(
                "ok" to false,
                "error" to "打不开系统设置页：${e.javaClass.simpleName}: ${e.message}",
            )
        }
    }

    /**
     * 打开「无线调试」页。Android 没有公开的官方 action：
     * 先试常见 OEM/系统的无线调试 Activity，都不存在时退回「开发者选项」。
     */
    private fun openWirelessDebugging(): Map<String, Any?> {
        val explicit = listOf(
            "com.android.settings.Settings\$WirelessDebuggingActivity",
            "com.android.settings.development.WirelessDebuggingActivity",
            "com.android.settings.wifi.WirelessDebuggingActivity",
        )
        for (activity in explicit) {
            val intent = Intent().apply {
                component = ComponentName("com.android.settings", activity)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (appContext.packageManager.resolveActivity(intent, 0) == null) {
                continue
            }
            val out = openSystemIntent(intent)
            if (out["ok"] == true) return out
        }
        // 某些 ROM 用自定义 action 直达无线调试页。
        val actionIntent = Intent("android.settings.WIRELESS_DEBUGGING").apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (appContext.packageManager.resolveActivity(actionIntent, 0) != null) {
            val out = openSystemIntent(actionIntent)
            if (out["ok"] == true) return out
        }
        return openSystemIntent(
            Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS),
        )
    }

    // ---------------------------------------------------------------- 执行

    /** 封装单次 adb 子进程执行的退出码、输出与超时标记。 */
    private data class ExecOut(val code: Int, val output: String, val timedOut: Boolean)

    /** 获取应用原生库目录中可执行的 libadb.so 文件。 */
    private fun binaryFile(): File? {
        val f = File(appContext.applicationInfo.nativeLibraryDir, "libadb.so")
        return if (f.isFile && f.canExecute()) f else null
    }

    /** 使用独立环境与端口执行内置 adb 二进制并收集输出。 */
    private fun exec(args: Array<String>, timeoutMs: Long): ExecOut {
        val bin = binaryFile()
            ?: return ExecOut(-1, "APK 里没有可执行的 adb（libadb.so）", false)
        val home = File(appContext.filesDir, "adb-home").apply { mkdirs() }
        val cmd = ArrayList<String>(args.size + 1).apply {
            add(bin.absolutePath)
            addAll(args)
        }
        val pb = ProcessBuilder(cmd)
        pb.environment().apply {
            put("HOME", home.absolutePath)
            put("TMPDIR", home.absolutePath)
            put("ADB_MDNS", "0")
            put("ANDROID_ADB_SERVER_PORT", SERVER_PORT)
        }
        pb.redirectErrorStream(true)
        val process = try {
            pb.start()
        } catch (e: Throwable) {
            return ExecOut(-1, "启动 adb 失败：${e.javaClass.simpleName}: ${e.message}", false)
        }
        val buf = StringBuilder()
        val reader = Thread {
            runCatching {
                process.inputStream.bufferedReader().use { r ->
                    val chunk = CharArray(8192)
                    while (true) {
                        val n = r.read(chunk)
                        if (n <= 0) break
                        if (buf.length < MAX_OUTPUT) {
                            buf.append(chunk, 0, minOf(n, (MAX_OUTPUT - buf.length).toInt()))
                        }
                    }
                }
            }
        }.apply { isDaemon = true; name = "heracles-adb-read" }
        reader.start()
        val finished = process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)
        if (!finished) {
            runCatching { process.destroyForcibly() }
            runCatching { reader.join(500) }
            return ExecOut(-1, "${buf}\n[超时 ${timeoutMs}ms，已强制结束]".trim(), true)
        }
        runCatching { reader.join(2_000) }
        return ExecOut(process.exitValue(), buf.toString().trim(), false)
    }

    /** 探测目标主机和端口的 TCP 连接是否可达。 */
    private fun tcpReachable(host: String, port: Int): Boolean = try {
        Socket().use { s ->
            s.connect(InetSocketAddress(host, port), 600)
            true
        }
    } catch (e: Throwable) {
        false
    }
}
