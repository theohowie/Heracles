package com.theohowie.heracles.agent

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * **后台任务的状态存档**（2026-12-02，Phase 4）。
 *
 * ## 为什么需要它
 *
 * 方案里的原则：**任务状态以持久化数据为准，不以任何一个 Engine 的内存为准**。
 * 服务被系统回收后 `START_STICKY` 重建时，intent 是 null —— 唯一能判断
 * "刚才是不是有任务在跑"的依据就是这份存档。没有它，重启只能假装没发生过
 * （旧实现正是：记录 `process_killed` 然后停掉服务）。
 *
 * ## 为什么不是 Room
 *
 * Room 会引入 annotation processor / KSP 与新依赖（本仓库加依赖要走决策记录），
 * 而这里要存的东西很小、读全是"全量读+按 id 更新"。先用**单文件 JSON + 原子替换**
 * （写临时文件再 rename），语义足够，且不引入构建风险。
 * 真需要查询/索引时再迁 Room（接口形状保持一致即可）。
 *
 * ## 权威边界（重要）
 *
 * 这里存的是**任务级**状态（进度/步骤/结果），**不是**对话内容。
 * 对话与检查点仍在现有的会话 JSONL（append-only）里 —— 不复制两份，避免双写打架。
 */
class AgentTaskStore(context: Context) {

    companion object {
        private const val TAG = "HERC-BGTASKS"
        private const val FILE = "agent_tasks.json"

        /** 恢复策略见方案 §五：只有这些状态"还该跑"。 */
        private val RESUMPTIVE = setOf("running", "waiting_for_network", "waiting_for_unlock")
    }

    private val file = File(context.filesDir, FILE)
    private val lock = Any()

    /** 写入或更新任务启动记录并将其状态置为运行中。 */
    fun upsertStart(
        taskId: String,
        instruction: String,
        workspacePath: String,
        sessionId: String?,
    ) {
        mutate { list ->
            val now = System.currentTimeMillis()
            val existing = list.firstOrNull { it.taskId == taskId }
            val next = StoredTask(
                taskId = taskId,
                instruction = instruction,
                workspacePath = workspacePath,
                sessionId = sessionId,
                status = "running",
                step = existing?.step ?: 0,
                message = existing?.message,
                result = existing?.result,
                error = existing?.error,
                updatedAt = now,
                createdAt = existing?.createdAt ?: now,
                stepsJson = existing?.stepsJson,
            )
            list.filterNot { it.taskId == taskId } + next
        }
    }

    /**
     * 把一次工具执行追加进账本（按 step 去重，后写覆盖同一步）。
     *
     * 幂等键 `任务id:步骤:工具`：支持幂等键的服务可直接拿它去重；
     * 我们用它只是给恢复时一个**稳定的引用**（"第 3 步 write_file，执行号 …"）。
     */
    private fun appendStep(
        existing: String?,
        taskId: String,
        step: Int,
        tool: String?,
    ): String {
        val name = (tool ?: "").trim()
        if (step <= 0 || name.isEmpty()) return existing ?: "[]"
        return runCatching {
            val arr = if (existing.isNullOrBlank()) JSONArray() else JSONArray(existing)
            val out = JSONArray()
            var replaced = false
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                if (o.optInt("step") == step) {
                    out.put(stepEntry(taskId, step, name))
                    replaced = true
                } else {
                    out.put(o)
                }
            }
            if (!replaced) out.put(stepEntry(taskId, step, name))
            out.toString()
        }.getOrDefault(existing ?: "[]")
    }

    /** 构造单条带幂等执行号的工具步骤 JSON 对象。 */
    private fun stepEntry(taskId: String, step: Int, tool: String): JSONObject =
        JSONObject().apply {
            put("step", step)
            put("tool", tool)
            put("executionId", "$taskId:$step:$tool")
            put("atMs", System.currentTimeMillis())
        }

    /** 根据后台任务事件载荷更新对应任务的持久化状态与步骤账本。 */
    fun applyEvent(payload: Map<String, Any?>) {
        val taskId = payload["taskId"]?.toString()?.trim().orEmpty()
        if (taskId.isEmpty()) return
        val kind = payload["kind"]?.toString()?.trim().orEmpty()
        val step = (payload["step"] as? Number)?.toInt()
        val message = payload["message"]?.toString()
        mutate { list ->
            list.map { t ->
                if (t.taskId != taskId) return@map t
                when (kind) {
                    "started" -> t.copy(status = "running", updatedAt = System.currentTimeMillis())
                    "step" -> t.copy(
                        status = "running",
                        step = step ?: t.step,
                        message = message ?: t.message,
                        updatedAt = System.currentTimeMillis(),
                        // ★ 2026-12-03（方案 §5.3）：把每次工具执行记进账本，
                        //   带幂等键 —— 恢复时交给 Dart 去"先核对再继续"。
                        stepsJson = appendStep(
                            existing = t.stepsJson,
                            taskId = t.taskId,
                            step = step ?: t.step,
                            tool = message,
                        ),
                    )

                    "paused" -> t.copy(status = "paused", updatedAt = System.currentTimeMillis())

                    // ★ 2026-12-02（方案 §四.3）：网络不可用不是"任务失败"，
                    //   如实进入 waiting_for_network（该状态也在可恢复集合里）。
                    "network_wait" -> t.copy(
                        status = "waiting_for_network",
                        message = message ?: t.message,
                        updatedAt = System.currentTimeMillis(),
                    )

                    "network_retry" -> t.copy(
                        status = "running",
                        message = message ?: t.message,
                        updatedAt = System.currentTimeMillis(),
                    )
                    "finished" -> t.copy(
                        status = "completed",
                        result = message ?: t.result,
                        updatedAt = System.currentTimeMillis(),
                    )

                    "failed" -> t.copy(
                        status = "failed",
                        error = message ?: t.error,
                        updatedAt = System.currentTimeMillis(),
                    )

                    "cancelled" -> t.copy(
                        status = "cancelled",
                        updatedAt = System.currentTimeMillis(),
                    )

                    // ★ 2026-12-02（方案 §5.3）：副作用工具的恢复被拦下 ——
                    //   需要用户确认。**不在**可恢复集合里（避免无限自动重试），
                    //   但也不是失败：如实记下原因。
                    "needs_review" -> t.copy(
                        status = "needs_review",
                        message = message ?: t.message,
                        error = message ?: t.error,
                        updatedAt = System.currentTimeMillis(),
                    )

                    else -> t.copy(updatedAt = System.currentTimeMillis())
                }
            }
        }
    }

    /** 需要恢复的任务（进程被回收后重启时读）。 */
    fun pending(): List<StoredTask> = read().filter { it.status in RESUMPTIVE }

    /** 读取所有已存储的后台任务记录。 */
    fun all(): List<StoredTask> = read()

    /** 标记「等待解锁」（2026-12-03，`WAITING_FOR_UNLOCK`）。 */
    fun markWaitingForUnlock(taskId: String, message: String) {
        mutate { list ->
            list.map { t ->
                if (t.taskId != taskId) return@map t
                t.copy(
                    status = "waiting_for_unlock",
                    message = message,
                    updatedAt = System.currentTimeMillis(),
                )
            }
        }
    }
    /// 按 id 取一条（不存在 = null）。恢复/继续要用。
    /** 按任务 ID 查找单条任务记录，不存在时返回 null。 */
    fun find(taskId: String): StoredTask? =
        read().firstOrNull { it.taskId == taskId.trim() }

    /// 把任务标回 running（用户确认后继续时调用）。
    /** 将指定任务重新标记为运行中并清除上一条提示与错误信息。 */
    fun markRunning(taskId: String) {
        mutate { list ->
            list.map { t ->
                if (t.taskId != taskId) return@map t
                // 用户已确认继续 ⇒ 清掉上一条"待确认/失败"说明，
                // 否则执行中还会显示旧的待确认文案（真机截图 rO6 里看到过）。
                t.copy(
                    status = "running",
                    message = null,
                    error = null,
                    updatedAt = System.currentTimeMillis(),
                )
            }
        }
    }
    /// **给 UI 的快照**（不依赖 Service 是否在跑 —— 任务中心/诊断用）。
    ///
    /// 为什么要有它：任务状态是**持久化**的，服务停着也必须能看历史；
    /// 之前只在 Service 存活时返回快照，服务一停面板就显示"没有任务"（假空）。
    /** 生成供 UI 展示的任务状态快照列表。 */
    fun snapshot(): List<Map<String, Any?>> = read().map { t ->
        mapOf(
            "id" to t.taskId,
            // 任务中心要显示"在做什么" —— 截到 120 字，避免超长载荷
            "instruction" to t.instruction.take(120),
            "status" to t.status,
            "step" to t.step,
            "message" to t.message,
            "result" to t.result,
            "error" to t.error,
            "updatedAt" to t.updatedAt,
        )
    }

    /** 清掉已经终结的旧记录（只保留最近 20 条，避免文件无限长）。 */
    fun prune(keep: Int = 20) {
        mutate { list ->
            list.sortedByDescending { it.updatedAt }.take(keep)
        }
    }

    // ------------------------------------------------------------ 内部

    /** 在互斥锁保护下读取、变换并回写全量任务列表。 */
    private fun mutate(transform: (List<StoredTask>) -> List<StoredTask>) {
        synchronized(lock) {
            val next = transform(readUnlocked())
            writeUnlocked(next)
        }
    }

    /** 在互斥锁保护下读取全部任务记录。 */
    private fun read(): List<StoredTask> = synchronized(lock) { readUnlocked() }

    /** 无锁读取并解析任务存档文件，损坏时回退为空列表。 */
    private fun readUnlocked(): List<StoredTask> {
        if (!file.exists()) return emptyList()
        return runCatching {
            val arr = JSONArray(file.readText())
            (0 until arr.length()).mapNotNull { i -> StoredTask.fromJson(arr.optJSONObject(i)) }
        }.onFailure {
            // 文件损坏不该让服务起不来：当空处理（并保留原文件供排查）
            Log.w(TAG, "任务存档读取失败（按空处理）：${it.message}")
        }.getOrDefault(emptyList())
    }

    /** 无锁将任务列表通过临时文件原子替换写入存档文件。 */
    private fun writeUnlocked(list: List<StoredTask>) {
        runCatching {
            val arr = JSONArray()
            list.forEach { arr.put(it.toJson()) }
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(arr.toString())
            if (!tmp.renameTo(file)) {
                // rename 失败（少见）：退化成直接写，至少不丢数据
                file.writeText(arr.toString())
                tmp.delete()
            }
        }.onFailure { Log.e(TAG, "任务存档写入失败：${it.message}", it) }
    }

    /** 一条后台任务记录。字段对齐方案里的 `agent_tasks`（去掉 Room 专属）。 */
    data class StoredTask(
        val taskId: String,
        val instruction: String,
        val workspacePath: String,
        val sessionId: String?,
        val status: String,
        val step: Int,
        val message: String?,
        val result: String?,
        val error: String?,
        val createdAt: Long,
        val updatedAt: Long,
        /**
         * **已执行工具账本**（2026-12-03，方案 §5.3）。
         *
         * 形如 `[{"step":1,"tool":"write_file","executionId":"task:1:write_file","atMs":…}]`。
         * 为什么存 JSON 文本而不是嵌套类型：这个存档的读写本来就是全量 JSON，
         * 保持"一个文件一种形状"最简单；读取方（后台 Dart）只要 `List<Map>`。
         */
        val stepsJson: String? = null,
    ) {
        /** 将当前任务记录序列化为 JSON 对象。 */
        fun toJson(): JSONObject = JSONObject().apply {
            put("taskId", taskId)
            put("instruction", instruction)
            put("workspacePath", workspacePath)
            put("sessionId", sessionId ?: JSONObject.NULL)
            put("status", status)
            put("step", step)
            put("message", message ?: JSONObject.NULL)
            put("result", result ?: JSONObject.NULL)
            put("error", error ?: JSONObject.NULL)
            put("createdAt", createdAt)
            put("updatedAt", updatedAt)
            put("steps", stepsJson ?: "[]")
        }

        /** 给后台 Dart 的已执行账本（`List<Map>`，可直接过通道）。 */
        fun completedSteps(): List<Map<String, Any?>> {
            val raw = stepsJson ?: return emptyList()
            return runCatching {
                val arr = JSONArray(raw)
                (0 until arr.length()).mapNotNull { i ->
                    val o = arr.optJSONObject(i) ?: return@mapNotNull null
                    mapOf(
                        "step" to o.optInt("step"),
                        "tool" to o.optString("tool"),
                        "executionId" to o.optString("executionId"),
                        "atMs" to o.optLong("atMs"),
                    )
                }
            }.getOrDefault(emptyList())
        }

        companion object {
            /** 从 JSON 对象反序列化任务记录，无效时返回 null。 */
            fun fromJson(o: JSONObject?): StoredTask? {
                if (o == null) return null
                val id = o.optString("taskId").trim()
                if (id.isEmpty()) return null
                /** 从 JSON 对象读取非空字符串字段，空值或 null 时返回 null。 */
                fun str(key: String): String? =
                    if (o.isNull(key)) null else o.optString(key).takeIf { it.isNotEmpty() }

                return StoredTask(
                    taskId = id,
                    instruction = o.optString("instruction"),
                    workspacePath = o.optString("workspacePath"),
                    sessionId = str("sessionId"),
                    status = o.optString("status").ifEmpty { "running" },
                    step = o.optInt("step", 0),
                    message = str("message"),
                    result = str("result"),
                    error = str("error"),
                    createdAt = o.optLong("createdAt", 0),
                    updatedAt = o.optLong("updatedAt", 0),
                    stepsJson = o.optString("steps").takeIf {
                        it.isNotEmpty() && it != "null"
                    },
                )
            }
        }
    }
}
