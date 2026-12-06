package com.theohowie.heracles.bridge

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AutomationTakeoverGateTest {
    @Test
    fun `pause blocks until resume`() {
        val gate = AutomationTakeoverGate()
        gate.pause()
        var resumed = false
        val returned = CountDownLatch(1)
        thread {
            resumed = gate.awaitResume(2_000)
            returned.countDown()
        }
        Thread.sleep(60)
        assertFalse("暂停期间必须阻塞", returned.await(40, TimeUnit.MILLISECONDS))

        gate.resume()
        assertTrue("归还控制权后必须恢复", returned.await(1, TimeUnit.SECONDS))
        assertTrue(resumed)
    }

    @Test
    fun `exit releases waiter as rejected`() {
        val gate = AutomationTakeoverGate()
        gate.pause()
        var resumed = true
        val returned = CountDownLatch(1)
        thread {
            resumed = gate.awaitResume(2_000)
            returned.countDown()
        }
        Thread.sleep(60)

        gate.exit()
        assertTrue("退出必须立即唤醒等待者", returned.await(1, TimeUnit.SECONDS))
        assertFalse("退出后不能再执行自动动作", resumed)
        assertTrue(gate.hasExited())
    }

    @Test
    fun `reset clears previous exit`() {
        val gate = AutomationTakeoverGate()
        gate.exit()
        assertFalse(gate.awaitResume(10))

        gate.reset()
        assertTrue(gate.awaitResume(10))
        assertFalse(gate.isPaused())
        assertFalse(gate.hasExited())
    }
}
