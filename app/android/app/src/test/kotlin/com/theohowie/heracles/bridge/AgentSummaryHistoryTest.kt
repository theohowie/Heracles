package com.theohowie.heracles.bridge

import java.nio.charset.MalformedInputException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class AgentSummaryHistoryTest {
    private fun scan(text: String) =
        AgentSummaryHistory.candidates(text.byteInputStream(), "target")

    @Test fun findsAnEarlySummaryOutsideTheNormalChatWindow() {
        val row = """{"root_task_id":"target","text":"结果"}"""
        val padding = "字".repeat(8185)
        assertEquals(listOf(row), scan("$padding\n$row\n" + "{}\n".repeat(400000)))
    }

    @Test fun distinguishesAbsentIdsAndHandlesEmptyFiles() {
        assertEquals(emptyList<String>(), scan(""))
        assertEquals(emptyList<String>(), scan("{\"root_task_id\":\"other\"}\n"))
    }

    @Test fun rejectsIncompleteLastLineOrDamagedEncoding() {
        assertThrows(IllegalArgumentException::class.java) { scan("{}\n{\"text\":") }
        assertThrows(MalformedInputException::class.java) {
            AgentSummaryHistory.candidates(byteArrayOf(0xc3.toByte()).inputStream(), "target")
        }
    }
}
