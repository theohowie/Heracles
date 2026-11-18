package com.theohowie.heracles.bridge

import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 设备 shell 不可用时，错误文案必须**说到点上**（2026-11-18 真机反馈）：
 * Stellar 服务在跑但未授权时，旧文案说「未检测到服务」——用户会去重启服务。
 */
class DeviceShellUnavailableReasonTest {
    @Test
    fun stellarRunningButNotGrantedSaysGrantInsteadOfNotRunning() {
        val msg = DeviceShellManager.unavailableReason(
            mapOf(
                "stellarRunning" to true,
                "stellarGranted" to false,
                "shizukuPing" to false,
                "shizukuGranted" to false,
            ),
        )
        assertTrue(msg, msg.contains("Stellar 正在运行"));
        assertTrue(msg, msg.contains("授权"));
    }

    @Test
    fun shizukuRunningButNotGrantedSaysGrant() {
        val msg = DeviceShellManager.unavailableReason(
            mapOf(
                "stellarRunning" to false,
                "stellarGranted" to false,
                "shizukuPing" to true,
                "shizukuGranted" to false,
            ),
        )
        assertTrue(msg, msg.contains("Shizuku 正在运行"));
        assertTrue(msg, msg.contains("允许本应用"));
    }

    @Test
    fun nothingRunningKeepsTheOriginalStartServiceMessage() {
        val msg = DeviceShellManager.unavailableReason(emptyMap());
        assertTrue(msg, msg.contains("未检测到 Stellar 或 Shizuku 服务"));
        assertTrue(msg, msg.contains("启动服务"));
    }
}
