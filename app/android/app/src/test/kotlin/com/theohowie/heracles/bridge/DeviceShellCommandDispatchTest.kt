package com.theohowie.heracles.bridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Executor

/**
 * Stellar 的权限结果监听器由 SDK 投递到主线程。
 * 因此“允许”分支只能提交后台任务，绝不能在这里同步等远程进程。
 */
class DeviceShellCommandDispatchTest {
    @Test
    fun allowedPermissionSubmitsCommandInsteadOfRunningItOnCallbackThread() {
        val executor = RecordingExecutor()
        val invoked = mutableListOf<String>()

        DeviceShellManager.handleStellarPermissionResult(
            requestCode = DeviceShellManager.REQUEST_CODE,
            allowed = true,
            command = "sleep 60",
            onResult = { _, _ -> },
            executor = executor,
            runner = { command, _ -> invoked += command },
        )

        assertTrue("授权结果必须提交给执行器", executor.submitted.size == 1)
        assertEquals(0, invoked.size)

        executor.runSubmitted()

        assertEquals(1, invoked.size)
        assertEquals("sleep 60", invoked.single())
    }

    @Test
    fun deniedPermissionDoesNotSubmitOrRunCommand() {
        val executor = RecordingExecutor()
        val output = mutableListOf<String>()

        DeviceShellManager.handleStellarPermissionResult(
            requestCode = DeviceShellManager.REQUEST_CODE,
            allowed = false,
            command = "sleep 60",
            onResult = { _, message -> output += message },
            executor = executor,
            runner = { _, _ -> },
        )

        assertTrue(executor.submitted.isEmpty())
        assertEquals(listOf("Stellar 授权被拒绝"), output)
    }

    @Test
    fun unrelatedRequestCodeIsIgnored() {
        val executor = RecordingExecutor()

        DeviceShellManager.handleStellarPermissionResult(
            requestCode = DeviceShellManager.REQUEST_CODE + 1,
            allowed = true,
            command = "sleep 60",
            onResult = { _, _ -> },
            executor = executor,
            runner = { _, _ -> },
        )

        assertTrue(executor.submitted.isEmpty())
    }

    private class RecordingExecutor : Executor {
        val submitted = mutableListOf<Runnable>()

        override fun execute(command: Runnable) {
            submitted += command
        }

        fun runSubmitted() {
            submitted.single().run()
        }
    }
}
