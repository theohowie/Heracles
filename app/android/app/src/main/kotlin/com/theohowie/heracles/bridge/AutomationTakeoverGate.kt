package com.theohowie.heracles.bridge

import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/**
 * 用户接管 / 归还 / 退出自动操控的线程安全状态机。
 *
 * 等待发生在设备通道的 IO 线程，绝不阻塞 Android 主线程；因此小岛按钮和
 * 其它 App 的界面在等待期间仍然可以正常响应。
 */
class AutomationTakeoverGate {
    private val lock = ReentrantLock()
    private val changed = lock.newCondition()
    private var paused = false
    private var exited = false

    /** 在持有可重入锁的前提下执行状态变更逻辑。 */
    private fun locked(block: () -> Unit) {
        lock.lock()
        try {
            block()
        } finally {
            lock.unlock()
        }
    }

    /** 重置接管门禁状态并唤醒所有等待线程。 */
    fun reset() = locked {
        paused = false
        exited = false
        changed.signalAll()
    }

    /** 标记用户已接管并暂停自动操控。 */
    fun pause() = locked {
        paused = true
        exited = false
        changed.signalAll()
    }

    /** 结束接管暂停状态并唤醒等待的自动操控线程。 */
    fun resume() = locked {
        paused = false
        exited = false
        changed.signalAll()
    }

    /** 标记用户主动退出自动操控并唤醒等待线程。 */
    fun exit() = locked {
        exited = true
        paused = false
        changed.signalAll()
    }

    /** 查询当前是否处于用户接管暂停状态。 */
    fun isPaused(): Boolean {
        lock.lock()
        return try {
            paused
        } finally {
            lock.unlock()
        }
    }

    /** 查询用户是否已选择退出自动操控。 */
    fun hasExited(): Boolean {
        lock.lock()
        return try {
            exited
        } finally {
            lock.unlock()
        }
    }

    /**
     * 仅在暂停时等待。返回 false 表示用户退出或等待超时。
     */
    fun awaitResume(timeoutMs: Long): Boolean {
        lock.lock()
        try {
            val deadline = System.nanoTime() + timeoutMs * 1_000_000L
            while (paused && !exited) {
                val remainingNanos = deadline - System.nanoTime()
                if (remainingNanos <= 0) return false
                try {
                    changed.await(
                        remainingNanos.coerceAtMost(1_000_000_000L),
                        TimeUnit.NANOSECONDS,
                    )
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return false
                }
            }
            return !exited
        } finally {
            lock.unlock()
        }
    }
}
