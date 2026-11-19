package com.theohowie.heracles.bridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class DeviceCommandRegistryTest {
    @Test
    fun removedExecutionDestroysProcessThatArrivesLate() {
        val registry = DeviceCommandRegistry()
        val destroyed = AtomicInteger()
        assertTrue(registry.register("removed"))
        registry.finish("removed")
        assertFalse(registry.attach("removed") { destroyed.incrementAndGet() })
        assertEquals(1, destroyed.get())
    }

    @Test
    fun cancelBeforeProcessAttachDestroysOnlyWhenProcessArrives() {
        val registry = DeviceCommandRegistry()
        val destroyed = AtomicInteger()

        assertTrue(registry.register("run-1"))
        assertTrue(registry.cancel("run-1"))
        assertFalse(registry.attach("run-1") { destroyed.incrementAndGet() })
        assertEquals(1, destroyed.get())
        assertTrue(registry.wasCancelled("run-1"))
        registry.finish("run-1")
        assertFalse(registry.cancel("run-1"))
    }

    @Test
    fun repeatedCancelIsIdempotent() {
        val registry = DeviceCommandRegistry()
        val destroyed = AtomicInteger()

        assertTrue(registry.register("run-2"))
        assertTrue(registry.attach("run-2") { destroyed.incrementAndGet() })
        assertTrue(registry.cancel("run-2"))
        assertTrue(registry.cancel("run-2"))
        assertEquals(1, destroyed.get())
        registry.finish("run-2")
    }

    @Test
    fun completedExecutionCannotBeCancelled() {
        val registry = DeviceCommandRegistry()
        val destroyed = AtomicInteger()

        assertTrue(registry.register("run-3"))
        assertTrue(registry.attach("run-3") { destroyed.incrementAndGet() })
        registry.markCompleted("run-3")

        assertFalse(registry.cancel("run-3"))
        assertEquals(0, destroyed.get())
        registry.finish("run-3")
    }

    @Test
    fun stellarCommandMakesSetsidTheRemoteArgvZero() {
        val argv = DeviceShell.stellarCommandArgv("sleep 60; echo done")

        assertEquals("/system/bin/setsid", argv[0])
        assertEquals("/system/bin/sh", argv[1])
        assertEquals("-c", argv[2])
        assertTrue(argv[3]!!.contains("kill -TERM 0"))
        assertTrue(argv[3]!!.contains("TERM HUP INT"))
        assertTrue(argv[3]!!.endsWith("sleep 60; echo done"))
    }

    @Test
    fun duplicateExecutionIdIsRejected() {
        val registry = DeviceCommandRegistry()

        assertTrue(registry.register("run-4"))
        assertFalse(registry.register("run-4"))
        registry.finish("run-4")
    }
}
