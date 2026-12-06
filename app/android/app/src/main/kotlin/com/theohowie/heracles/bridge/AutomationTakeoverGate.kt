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

    private fun locked(block: () -> Unit) {
        lock.lock()
        try {
            block()
        } finally {
            lock.unlock()
        }
    }

    fun reset() = locked {
        paused = false
        exited = false
        changed.signalAll()
    }

    fun pause() = locked {
        paused = true
        exited = false
        changed.signalAll()
    }

    fun resume() = locked {
        paused = false
        exited = false
        changed.signalAll()
    }

    fun exit() = locked {
        exited = true
        paused = false
        changed.signalAll()
    }

    fun isPaused(): Boolean {
        lock.lock()
        return try {
            paused
        } finally {
            lock.unlock()
        }
    }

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
