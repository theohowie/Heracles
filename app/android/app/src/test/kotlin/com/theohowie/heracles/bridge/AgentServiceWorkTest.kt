package com.theohowie.heracles.bridge

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AgentServiceWorkTest {
    @Test fun uiFinishesBeforeDelegatedChildren() {
        val work = AgentServiceWork()
        work.startUi()
        work.children = 3
        work.finishUi()
        assertFalse(work.idle)
        work.children = 0
        assertTrue(work.idle)
    }

    @Test fun finishingLastChildCannotStopRestoredChat() {
        val work = AgentServiceWork()
        val finishRestored = work.begin()
        work.children = 2
        work.children = 0
        assertFalse(work.idle)
        assertTrue(finishRestored())
        assertTrue(work.idle)
    }

    @Test fun concurrentResumeAndFailedCommandUseIndependentTickets() {
        val work = AgentServiceWork()
        val resume = work.begin()
        val failed = work.begin()
        assertTrue(failed())
        assertFalse(failed())
        assertFalse(work.idle)
        work.children = 1
        assertTrue(resume())
        assertFalse(work.idle)
        work.children = 0
        assertTrue(work.idle)
    }

    @Test fun obsoleteEngineCannotFinishNewWork() {
        val work = AgentServiceWork()
        val late = work.begin()
        work.reset()
        val current = work.begin()
        assertFalse(late())
        assertFalse(work.idle)
        assertTrue(current())
        assertTrue(work.idle)
    }

    @Test fun unbalancedUiStopCannotConsumeFutureRuns() {
        val work = AgentServiceWork()
        work.finishUi()
        work.startUi()
        work.startUi()
        work.finishUi()
        assertFalse(work.idle)
        work.finishUi()
        assertTrue(work.idle)
    }
}
