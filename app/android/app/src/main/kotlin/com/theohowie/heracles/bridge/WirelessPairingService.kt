package com.theohowie.heracles.bridge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import androidx.core.content.ContextCompat

/**
 * **无线调试配对前台服务**（2026-12-04 用户要求，参照 Shizuku 的通知交互）。
 *
 * 用户原话：「像 Shizuku 那样直接弹一条通知让你在通知里输入配对码」。
 *
 * ## 为什么必须是前台服务 + Service 型 PendingIntent
 *
 * 1. Android 的 RemoteInput 直回要求 PendingIntent 指向 **Service / Activity**，
 *    broadcast 收不到内联输入（旧实现用广播，通知里不显示输入动作）；
 * 2. 配对可能要跑几秒到几十秒，广播接收器有 ~10s 生存限制；
 * 3. 通知/配对必须在页面关掉、Flutter 引擎不在时也能完成。
 *
 * ## 流程（与 Shizuku 一致）
 *
 * 1. 用户点「在通知里输入配对码」→ 启动本服务，先显示「正在发现配对端口」；
 * 2. `NsdManager` 发现 `_adb-tls-pairing._tcp` 后，把通知换成带 RemoteInput
 *    的「输入配对码」（**只有发现端口后才出现输入框**，和 Shizuku 相同）；
 * 3. 用户输入系统弹窗里的 6 位码 → 服务调 `adb pair 127.0.0.1:port code`，
 *    再用 mDNS 发现的连接端口 `adb connect`；
 * 4. 结果写回通知；成功/失败都如实显示，不伪造。
 */
class WirelessPairingService : Service() {

    companion object {
        const val ACTION_START = "heracles.wireless_adb.START_PAIRING"
        const val ACTION_REPLY = "heracles.wireless_adb.REPLY_PAIRING"
        const val ACTION_STOP = "heracles.wireless_adb.STOP_PAIRING"
        const val KEY_CODE = "pairing_code"

        private const val CHANNEL = "heracles_wireless_pairing"
        private const val NOTIFY_ID = 5038
        private const val REQ_REPLY = 5039
        private const val REQ_STOP = 5040
        private const val REQ_OPEN_APP = 5041
        private const val KEY_PAIR_PORT = "pairingPort"
        private const val PAIRING_TYPE = "_adb-tls-pairing._tcp."
        private const val CONNECT_TYPE = "_adb-tls-connect._tcp."
        private const val TIMEOUT_MS = 5 * 60 * 1000L

        /** 从 App 页面启动（必须在前台调用，才能拉起前台服务）。 */
        fun start(context: Context) {
            val intent = Intent(context, WirelessPairingService::class.java)
                .setAction(ACTION_START)
            ContextCompat.startForegroundService(context, intent)
        }

        /** 取消：停服务、收通知。 */
        fun stop(context: Context) {
            context.stopService(Intent(context, WirelessPairingService::class.java))
            runCatching {
                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                    .cancel(NOTIFY_ID)
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs by lazy {
        getSharedPreferences(WirelessAdbBridge.PREFS, Context.MODE_PRIVATE)
    }

    private var nsd: NsdManager? = null
    private var pairingListener: NsdManager.DiscoveryListener? = null
    private var connectListener: NsdManager.DiscoveryListener? = null
    private var pairingPort = 0

    private val timeout = Runnable {
        stopSearch()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                stopSearch()
                prefs.edit().remove(KEY_PAIR_PORT).apply()
                pairingPort = 0
                startForeground(NOTIFY_ID, searchingNotification())
                startSearch()
                mainHandler.removeCallbacks(timeout)
                mainHandler.postDelayed(timeout, TIMEOUT_MS)
            }
            ACTION_REPLY -> {
                // 必须立刻回到前台，否则系统在 5s 内会报「服务没进入前台」。
                startForeground(NOTIFY_ID, workingNotification())
                val code = RemoteInput.getResultsFromIntent(intent)
                    ?.getCharSequence(KEY_CODE)?.toString().orEmpty()
                val port = intent.getIntExtra(KEY_PAIR_PORT, -1)
                if (port <= 0 || code.isBlank()) {
                    // 端口/码缺失：重新发现（不假装成功）。
                    startForeground(NOTIFY_ID, searchingNotification())
                    startSearch()
                } else {
                    handleInput(port, code)
                }
            }
            ACTION_STOP -> {
                stopSearch()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
            else -> return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopSearch()
        mainHandler.removeCallbacks(timeout)
        super.onDestroy()
    }

    // ------------------------------------------------------------ 通知

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                "无线调试配对",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "在通知栏输入无线调试的配对码"
                setShowBadge(false)
                setAllowBubbles(false)
            },
        )
    }

    private fun baseNotification(title: String, text: String?): Notification.Builder =
        Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(openAppIntent())
            .setCategory(Notification.CATEGORY_SERVICE)

    private fun openAppIntent(): PendingIntent = PendingIntent.getActivity(
        this,
        REQ_OPEN_APP,
        Intent(this, Class.forName("com.theohowie.heracles.MainActivity"))
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            ),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun searchingNotification(): Notification {
        val stop = PendingIntent.getService(
            this,
            REQ_STOP,
            Intent(this, WirelessPairingService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return baseNotification("无线调试配对", "正在发现配对端口…")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "取消", stop).build())
            .build()
    }

    private fun workingNotification(): Notification =
        baseNotification("无线调试配对", "正在配对…")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()

    /** 发现配对端口后才有输入动作 —— 与 Shizuku 的交互一致。 */
    private fun inputNotification(port: Int): Notification {
        val remoteInput = RemoteInput.Builder(KEY_CODE)
            .setLabel("配对码")
            .build()
        val reply = PendingIntent.getForegroundService(
            this,
            REQ_REPLY,
            Intent(this, WirelessPairingService::class.java)
                .setAction(ACTION_REPLY)
                .putExtra(KEY_PAIR_PORT, port),
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val action = Notification.Action.Builder(null, "输入配对码", reply)
            .addRemoteInput(remoteInput)
            .build()
        return baseNotification("输入配对码", "配对端口 $port 已发现。")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(action)
            .build()
    }

    private fun finish(success: Boolean, text: String) {
        stopSearch()
        mainHandler.removeCallbacks(timeout)
        stopForeground(STOP_FOREGROUND_REMOVE)
        val title = if (success) "配对成功" else "配对失败"
        val notification = baseNotification(title, text)
            .setAutoCancel(true)
            .build()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
            .notify(NOTIFY_ID, notification)
        stopSelf()
    }

    // ------------------------------------------------------------ 配对

    private fun handleInput(port: Int, code: String) {
        Thread {
            val bridge = WirelessAdbBridge(this)
            val paired = bridge.pair("127.0.0.1", port, code)
            if (paired["ok"] != true) {
                val err = (paired["error"] as? String) ?: "adb 未返回成功"
                mainHandler.post { finish(false, "$err。请重新打开配对弹窗再试。") }
                return@Thread
            }
            val connectPort = WirelessAdbBridge.storedConnectPort(this)
            var connected = false
            if (connectPort > 0) {
                connected = bridge.connect("127.0.0.1", connectPort)["ok"] == true
            }
            mainHandler.post {
                if (connected) {
                    finish(true, "已连接 127.0.0.1:$connectPort")
                } else {
                    finish(true, "回到 Heracles 点「连接」完成。")
                }
            }
        }.apply { isDaemon = true; name = "heracles-adb-pairing" }.start()
    }

    // ------------------------------------------------------------ mDNS

    private fun startSearch() {
        if (pairingListener != null) return
        val service = getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        nsd = service
        pairingListener = discovery(PAIRING_TYPE) { port ->
            if (pairingPort > 0 || port <= 0) return@discovery
            pairingPort = port
            prefs.edit().putInt(KEY_PAIR_PORT, port).apply()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFY_ID, inputNotification(port))
        }
        connectListener = discovery(CONNECT_TYPE) { port ->
            if (port <= 0) return@discovery
            prefs.edit().putInt(WirelessAdbBridge.KEY_PORT, port).apply()
        }
        runCatching {
            pairingListener?.let {
                service.discoverServices(PAIRING_TYPE, NsdManager.PROTOCOL_DNS_SD, it)
            }
            connectListener?.let {
                service.discoverServices(CONNECT_TYPE, NsdManager.PROTOCOL_DNS_SD, it)
            }
        }
    }

    private fun discovery(
        type: String,
        onPort: (Int) -> Unit,
    ): NsdManager.DiscoveryListener {
        val service = nsd ?: (getSystemService(Context.NSD_SERVICE) as NsdManager)
        return object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) = Unit
            override fun onServiceFound(info: NsdServiceInfo) {
                if (!info.serviceType.startsWith(type)) return
                runCatching {
                    service.resolveService(
                        info,
                        object : NsdManager.ResolveListener {
                            override fun onResolveFailed(
                                serviceInfo: NsdServiceInfo,
                                errorCode: Int,
                            ) = Unit

                            override fun onServiceResolved(resolved: NsdServiceInfo) {
                                onPort(resolved.port)
                            }
                        },
                    )
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) = Unit
            override fun onDiscoveryStopped(serviceType: String) = Unit
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                runCatching { service.stopServiceDiscovery(this) }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
        }
    }

    private fun stopSearch() {
        val service = nsd ?: (getSystemService(Context.NSD_SERVICE) as? NsdManager)
        pairingListener?.let { runCatching { service?.stopServiceDiscovery(it) } }
        connectListener?.let { runCatching { service?.stopServiceDiscovery(it) } }
        pairingListener = null
        connectListener = null
    }
}
