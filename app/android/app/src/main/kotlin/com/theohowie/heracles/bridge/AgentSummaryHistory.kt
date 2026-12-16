package com.theohowie.heracles.bridge

import java.io.InputStream
import java.io.InputStreamReader
import java.nio.charset.CodingErrorAction

/** Stream the complete JSONL file, returning only candidate lines. The Dart
 * session codec verifies the role and exact tree ID. A partial tail must
 * never be mistaken for a safe place to append another message. */
internal object AgentSummaryHistory {
    private const val MAX_LINE_CHARS = 8 * 1024 * 1024
    private const val MAX_RESULT_CHARS = 1024 * 1024

    fun candidates(input: InputStream, tree: String): List<String> {
        require(tree.isNotBlank()) { "任务树 ID 为空" }
        val decoder = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        val reader = InputStreamReader(input, decoder)
        val chunk = CharArray(8192)
        val line = StringBuilder()
        val matches = mutableListOf<String>()
        var size = 0
        while (true) {
            val count = reader.read(chunk)
            if (count < 0) break
            var start = 0
            for (end in 0..count) {
                if (end < count && chunk[end] != '\n') continue
                require(line.length + end - start <= MAX_LINE_CHARS) { "会话单行过长，无法确认是否已写入汇总" }
                line.append(chunk, start, end - start)
                if (end == count) break
                if (line.contains(tree) && line.contains("root_task_id")) {
                    size += line.length
                    require(size <= MAX_RESULT_CHARS) { "待核对的汇总记录过大" }
                    matches.add(line.toString())
                }
                line.setLength(0)
                start = end + 1
            }
        }
        require(line.isEmpty()) { "会话末行不完整，请先核查原会话" }
        return matches
    }
}
