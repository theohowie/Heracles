package com.theohowie.heracles.bridge

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/**
 * **自启动设置页跳转**（2026-11-27，用户指正：
 * 「自启动打开也不跳转系统设置自启动界面？」）。
 *
 * 自启动没有平台 API，各厂商都把它藏在自家的「安全中心/手机管家」里，
 * 但**页面 Activity 是稳定存在的**。这里按厂商逐一尝试已知入口，
 * 全失败再退到本应用详情页（用户在那里能看到权限/后台限制）。
 *
 * 诚实性：返回值只说"**拉起了什么**"，不假装"自启动已开启" ——
 * 自启动状态本来就查不到，界面上的开关保持未开启直到用户自己确认。
 */
object AutostartSettings {

    /** 各厂商自启动管理页（顺序 = 尝试顺序）。 */
    private val candidates: List<Pair<String, String>> = listOf(
        // 小米 / Redmi（本机就是 MIUI）
        "com.miui.securitycenter" to
            "com.miui.permcenter.autostart.AutoStartManagementActivity",
        // 华为 / 荣耀
        "com.huawei.systemmanager" to
            "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        "com.huawei.systemmanager" to
            "com.huawei.systemmanager.optimize.process.ProtectActivity",
        // OPPO / 一加 / realme
        "com.coloros.safecenter" to
            "com.coloros.safecenter.permission.startup.StartupAppListActivity",
        "com.coloros.safecenter" to
            "com.coloros.safecenter.startupapp.StartupAppListActivity",
        "com.oplus.safecenter" to
            "com.oplus.safecenter.permission.startup.StartupAppListActivity",
        // vivo / iQOO
        "com.vivo.permissionmanager" to
            "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
        // 三星
        "com.samsung.android.lool" to
            "com.samsung.android.sm.ui.battery.BatteryActivity",
        // 魅族
        "com.meizu.safe" to "com.meizu.safe.permission.SmartBGActivity",
    )

    /** 品牌名（用于前端文案；查不到就给 "Android"）。 */
    fun brandLabel(): String =
        listOf(Build.BRAND, Build.MANUFACTURER)
            .firstOrNull { !it.isNullOrBlank() }
            ?.replaceFirstChar { it.uppercase() }
            ?: "Android"

    /**
     * 尝试拉起自启动管理页。
     *
     * @return 拉起的入口描述：`autostart`（成功打开厂商页）/ `appSettings`（退到应用详情页）/
     *         `null`（一个都没拉起来 —— 调用方应如实提示）
     */
    fun open(ctx: Context): String? {
        for ((pkg, cls) in candidates) {
            val ok = runCatching {
                ctx.startActivity(
                    Intent().apply {
                        component = ComponentName(pkg, cls)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    },
                )
                true
            }.getOrDefault(false)
            if (ok) return "autostart"
        }
        // 退路：本应用详情页（绝大多数 ROM 的"自启动"就在它的上层）
        val ok = runCatching {
            ctx.startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${ctx.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            true
        }.getOrDefault(false)
        return if (ok) "appSettings" else null
    }
}