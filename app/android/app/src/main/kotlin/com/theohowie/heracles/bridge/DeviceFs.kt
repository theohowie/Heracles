package com.theohowie.heracles.bridge

import android.content.Context
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File

/**
 * **设备文件 IO**（2026-10-22）—— `heracles/device` 通道里 `fs.*` 的实现。
 *
 * ## 路径语义：**绝对 POSIX 路径**，不是相对路径
 *
 * 老实现（`AndroidSafStorage` / `PosixStorage`）用"工作区相对路径"，
 * 因为工作区就是根。现在根由 **Dart 侧**决定，Kotlin 只认设备上的绝对路径：
 *
 * ```
 * /storage/emulated/0/Android/data/com.theohowie.heracles/files/app-workspace/a.txt
 * ```
 *
 * 于是路由规则很直接（[WorkspaceRegistry.matchSaf]）：
 *
 * | 路径 | 走哪条 |
 * |---|---|
 * | 落在**已登记的 SAF 工作区**之下 | `DocumentFile`（`treeUri` + 相对段） |
 * | 其它一切 | `java.io.File` |
 *
 * ⚠️ 为什么不能统一用 `java.io.File`：用户自己选的目录（如 `/sdcard/test`）
 * 属 `media_rw` 组，App 不在这个组里 ⇒ 写必 `EPERM`（真机实测）。
 * SAF 授权给的是 `content://` 权限，只能用 `ContentResolver` 访问。
 *
 * ## 所有方法都**不抛**给调用方（除了内部实现），错误一律转成人话 Map
 *
 * 通道契约（Dart 侧）要求 `{"ok": false, "error": "..."}`，
 * 绝不向 Dart 抛 `PlatformException` —— 后端拿不到 Kotlin 的异常类型，
 * 抛过去只是一句"unknown error"，对模型毫无用处。
 * 所以这一层统一 [fail] / [ok] 两个形状，异常在 [guard] 里被译成中文原因。
 *
 * ## SAF 的三个硬边界（**如实拒绝，不假装成功**）
 *
 * 1. `listFiles()` 是**每次一个 IPC**，大目录会慢到没法用 ⇒ 一律限数量、置 `truncated`；
 * 2. **不能 rename 目录** —— `DocumentFile.renameTo()` 对目录在多数 provider 上失败；
 * 3. `delete()` 对目录是**递归删** —— 用户项目目录误删不可逆。
 *
 * ⇒ 2/3 在 SAF 上**明确报错**，把限制告诉调用方，而不是"看起来成功了"。
 */
class DeviceFs(
    private val context: Context,
    private val registry: WorkspaceRegistry,
) {

    companion object {
        /**
         * 一次 `readText` 最多读多少**字节**（不是字符）。
         *
         * 1MB：与老 `MAX_READ_BYTES` 同量级 —— 那是"别把日志塞满上下文"的预算。
         * 超了**按行截断**并置 `truncated`（读文本这条通道的语义就是"给我前 N 行"）。
         */
        const val MAX_TEXT_BYTES: Long = 1_000_000

        /**
         * 单文件**字节**读写上限：64MB。
         *
         * 与文本上限是两条独立的线（老 `MAX_BINARY_BYTES` 的同一取舍）：
         * 二进制通道搬的是资源 / libs / 成品 APK，比源码大一个量级；
         * 超限**抛**，绝不返回截断的字节数组 —— 半个文件比失败更糟。
         */
        const val MAX_BINARY_BYTES: Long = 64L * 1024 * 1024

        /**
         * SAF 追加写（`openOutputStream(uri, "wa")`）的**上界**（毫秒）。
         *
         * 第三方 provider（网盘 / 部分 ROM 的 Downloads provider）可能既不成功
         * 也不抛错，就那样挂着 —— 真机上表现为"发消息后一个事件都没有"。
         * 超时后按"不支持追加"回报，让 Dart 侧回落到读改写（已验证路径）。
         * 1.5s 对本地/provider 正常写入足够宽裕（正常是毫秒级）。
         */
        const val SAF_APPEND_TIMEOUT_MS: Long = 1_500L

        /** `fs.list` 在调用方没给上限时的默认条数。 */
        const val DEFAULT_MAX_ENTRIES: Int = 500

        /** `fs.list` 允许的**最大**条数上限（防调用方传个天文数字进来）。 */
        const val HARD_MAX_ENTRIES: Int = 5_000

        /** 递归列举的最大深度（防目录成环 / 病态深树）。 */
        const val MAX_DEPTH: Int = 32

        /**
         * 一次 `readTailLines` 最多返回多少**行**的硬上限。
         *
         * 防调用方传个天文数字进来（`maxLines = 1_000_000` 等于"读全文件"，
         * 那就退化成没有优化）。20_000 行足够覆盖任何真实会话。
         */
        const val HARD_MAX_TAIL_LINES: Int = 20_000

        /**
         * `readTailLines` 在调用方没给 `maxLines`（或给 <= 0）时的默认行数。
         *
         * 400 的来源：一条真实的长会话大约 250–400 条消息（每轮 = 1 用户 +
         * 1 步骤 + 1 工具 + 1 回答）。400 能让"最近几十轮"完整可见，
         * 又不至于把几 MB 塞进内存。**Dart 侧会显式传值**，这里只是兜底。
         */
        const val DEFAULT_TAIL_LINES: Int = 400

    }

    /** 失败形状（**唯一**的错误出口，保证 Dart 侧只需要读 `ok` / `error`）。 */
    private fun fail(reason: String): Map<String, Any?> = mapOf("ok" to false, "error" to reason)

    /** 构造成功返回结果映射，包含 `ok = true` 与附加键值对。 */
    private fun ok(vararg pairs: Pair<String, Any?>): Map<String, Any?> =
        mutableMapOf<String, Any?>("ok" to true).apply { putAll(pairs) }

    /** 把实现里的异常翻成中文原因 —— 这是"不向 Dart 抛异常"的落点。 */
    /**
     * ⚠️ `block` 必须是 **`suspend`** 的 lambda。
     *
     * 理由：复合操作（`rename` = 读 + 写 + 删、`copy` 递归 = 建目录 + 读 + 写）
     * 要在同一个 guard 里**串起多个 suspend 方法**。若签名写成普通
     * `() -> Map<...>`，Kotlin 会拒绝在块内调用 `readBytes` 这类 suspend 函数
     * （编译期报 "Suspension functions can only be called within coroutine body"）。
     *
     * `withContext(io)` 本身就提供了协程上下文 ⇒ 改成 `suspend` 不改变任何
     * 调用点的行为，只是把"我确实要在里面 await 别的 I/O"这件事说清楚。
     */
    private suspend fun guard(
        io: CoroutineDispatcher = Dispatchers.IO,
        block: suspend () -> Map<String, Any?>,
    ): Map<String, Any?> = withContext(io) {
        try {
            block()
        } catch (e: IllegalArgumentException) {
            fail(e.message ?: "参数不合法")
        } catch (e: SecurityException) {
            fail("没有权限访问该位置（${e.message ?: "权限被拒绝"}）")
        } catch (e: java.io.FileNotFoundException) {
            fail("找不到文件或目录（${e.message ?: "不存在"}）")
        } catch (e: Throwable) {
            fail("文件操作失败：${e.javaClass.simpleName}: ${e.message}")
        }
    }

    // ================================================================ 全局档案

    /**
     * **全局 Agent 档案根**（2026-12-04 用户要求）：
     * `AGENTS.md` / `SOUL.md` 放在 App 根目录，**所有工作区共用**，
     * 不再要求每个工作区各放一份；首次调用自动生成模板。
     *
     * 返回 `{ok, root, agentsPath, soulPath}`。
     */
    suspend fun agentRoot(): Map<String, Any?> = guard {
        val root = context.filesDir.apply { mkdirs() }
        val agents = File(root, "AGENTS.md")
        val soul = File(root, "SOUL.md")
        ensureAgentFile(
            agents,
            "# AGENTS.md —— 全局约定\n\n" +
                "> 所有工作区共用；工作区内的 AGENTS.md 会作为项目级补充。\n" +
                "> 不要写入密钥、密码、Token 或一次性任务细节。\n\n" +
                "## 工作铁律\n\n" +
                "- 先读再改：修改任何文件前先读取上下文，不猜测未读过的内容\n" +
                "- 改后必验：有测试或检查命令时先跑通验证，再汇报结果\n" +
                "- 严禁编造：只陈述本轮亲眼见到的文件、符号与命令输出；做不到如实说明\n" +
                "- 最小改动：只改与任务直接相关的代码，保留无关注释与既有格式\n\n" +
                "## 安全与边界\n\n" +
                "- 不擅自强停用户设备上的其他应用，不改动系统权限\n" +
                "- 涉及删除、外发消息、支付等不可逆操作前先向用户确认\n\n" +
                "## 项目补充（可按需填写）\n\n" +
                "- 构建 / 测试命令：\n" +
                "- 目录约定：\n",
        )
        ensureAgentFile(
            soul,
            "# SOUL —— 全局自我档案\n\n" +
                "## 定位\n\n" +
                "手机上的开发与效率智能体：务实、可靠、结果有据可查。\n\n" +
                "## 表达偏好\n\n" +
                "- 结论先行，汇报简明直接，不堆空话套话\n" +
                "- 关键改动说明原因与验证方式，不确定的地方明确标出\n\n" +
                "## 做事方式\n\n" +
                "- 复杂任务先拆步骤再执行，每完成一步同步更新进度\n" +
                "- 遇到阻塞或报错直接给出真实原因与可行选项\n",
        )
        ok(
            "root" to root.absolutePath,
            "agentsPath" to agents.absolutePath,
            "soulPath" to soul.absolutePath,
        )
    }

    /** 若目标档案文件尚不存在，则以 UTF-8 写入默认模板内容。 */
    private fun ensureAgentFile(file: File, template: String) {
        if (file.exists()) return
        file.writeText(template, Charsets.UTF_8)
    }

    // ================================================================ stat

    /** `fs.stat` → `{ok, exists, isDir, size, mtimeMs}` */
    suspend fun stat(path: String): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val saf = registry.matchSaf(p)
        if (saf != null) {
            val doc = resolveSaf(saf.first, saf.second)
                ?: return@guard ok(
                    "exists" to false, "isDir" to false, "size" to 0L, "mtimeMs" to 0L,
                )
            return@guard ok(
                "exists" to true,
                "isDir" to doc.isDirectory,
                "size" to if (doc.isDirectory) 0L else doc.length(),
                "mtimeMs" to doc.lastModified(),
            )
        }
        val f = File(p)
        if (!f.exists()) {
            return@guard ok("exists" to false, "isDir" to false, "size" to 0L, "mtimeMs" to 0L)
        }
        ok(
            "exists" to true,
            "isDir" to f.isDirectory,
            "size" to if (f.isDirectory) 0L else f.length(),
            "mtimeMs" to f.lastModified(),
        )
    }

    // ================================================================ list

    /**
     * `fs.list` → `{ok, entries:[{path,name,isDir,size}], truncated}`
     *
     * 递归时**先到先得**地截断（不是"先数完再切"）—— SAF 下遍历本身就是要限的东西。
     */
    suspend fun list(path: String, recursive: Boolean, maxEntries: Int): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val limit = maxEntries.coerceIn(1, HARD_MAX_ENTRIES)
        val entries = mutableListOf<Map<String, Any?>>()
        var truncated = false

        val saf = registry.matchSaf(p)
        if (saf != null) {
            val root = resolveSaf(saf.first, saf.second)
                ?: return@guard fail("目录不存在：${p}")
            if (!root.isDirectory) return@guard fail("不是目录：$p")

            // ⚠️ SAF 递归 = 每层一次 listFiles()，每次 listFiles() 是 N 次 IPC。
            // 所以这里**只展开一层**的预算就够：到量就停。
            /** 递归遍历 SAF 目录树并按数量上限收集条目。 */
            fun walk(dir: DocumentFile, base: String, depth: Int) {
                if (entries.size >= limit) {
                    truncated = true
                    return
                }
                val children = try {
                    dir.listFiles()
                } catch (e: Throwable) {
                    return // 单层读不出来不致命；上层会看到"数量比预期少"并拿到 truncated
                }
                // 确定性排序：目录在前，再按名字（SAF 返回顺序不保证稳定）
                val sorted = children.sortedWith(
                    compareBy({ !it.isDirectory }, { it.name?.lowercase() ?: "" })
                )
                for (c in sorted) {
                    if (entries.size >= limit) {
                        truncated = true
                        return
                    }
                    val name = c.name ?: continue
                    val childPath = if (base.isEmpty()) "$p/$name" else "$base/$name"
                    entries += mapOf(
                        "path" to childPath,
                        "name" to name,
                        "isDir" to c.isDirectory,
                        "size" to if (c.isDirectory) 0L else c.length(),
                    )
                    if (recursive && c.isDirectory && depth < MAX_DEPTH) {
                        walk(c, childPath, depth + 1)
                    }
                }
            }
            walk(root, p.trimEnd('/'), 0)
            return@guard okResult(entries, truncated)
        }

        val dir = File(p)
        if (!dir.isDirectory) return@guard fail("目录不存在或不是目录：$p")

        /** 递归遍历本地文件系统目录树并按数量上限收集条目。 */
        fun walk(d: File, depth: Int) {
            if (entries.size >= limit) {
                truncated = true
                return
            }
            val children = d.listFiles() ?: return
            val sorted = children.sortedWith(
                compareBy({ !it.isDirectory }, { it.name.lowercase() })
            )
            for (c in sorted) {
                if (entries.size >= limit) {
                    truncated = true
                    return
                }
                entries += mapOf(
                    "path" to c.absolutePath,
                    "name" to c.name,
                    "isDir" to c.isDirectory,
                    "size" to if (c.isDirectory) 0L else c.length(),
                )
                if (recursive && c.isDirectory && depth < MAX_DEPTH) walk(c, depth + 1)
            }
        }
        walk(dir, 0)
        okResult(entries, truncated)
    }

    /** 构造 `fs.list` 的成功返回结果，附带条目列表与截断标记。 */
    private fun okResult(entries: List<Map<String, Any?>>, truncated: Boolean) =
        ok("entries" to entries, "truncated" to truncated)

    // ================================================================ readText

    /**
     * `fs.readText` → `{ok, text, truncated}`
     *
     * @param offsetLine **1 起**（与编辑器行号一致，也与老 `read_file` 的语义一致）
     * @param maxLines 最多返回多少行；`<= 0` 视为不限制
     */
    suspend fun readText(path: String, offsetLine: Int, maxLines: Int): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        if (offsetLine < 1) throw IllegalArgumentException("offsetLine 必须从 1 开始")
        val text = readTextInternal(p)
        if (text.length.toLong() > MAX_TEXT_BYTES) {
            // 超大文件：先夹字节，再按行切 —— 但**必须**如实置 truncated
            val cut = text.substring(0, MAX_TEXT_BYTES.toInt())
            return@guard slice(cut, offsetLine, maxLines, forcedTruncated = true)
        }
        slice(text, offsetLine, maxLines, forcedTruncated = false)
    }

    /** 按起始行号与最大行数切片文本并计算截断状态。 */
    private fun slice(
        text: String,
        offsetLine: Int,
        maxLines: Int,
        forcedTruncated: Boolean,
    ): Map<String, Any?> {
        val lines = text.split('\n')
        val from = (offsetLine - 1).coerceIn(0, lines.size)
        val to = if (maxLines <= 0) lines.size else (from + maxLines).coerceAtMost(lines.size)
        val body = lines.subList(from, to).joinToString("\n")
        // 还有没返回的行 ⇒ truncated（**不许静默截断**）
        val truncated = forcedTruncated || to < lines.size
        return ok("text" to body, "truncated" to truncated)
    }

    /** 按 SAF 或本地路径读取完整 UTF-8 文本内容。 */
    private fun readTextInternal(path: String): String {
        val saf = registry.matchSaf(path)
        if (saf != null) {
            val doc = resolveSaf(saf.first, saf.second)
                ?: throw IllegalArgumentException("文件不存在：$path")
            if (doc.isDirectory) throw IllegalArgumentException("不是文件：$path")
            val ins = context.contentResolver.openInputStream(doc.uri)
                ?: throw IllegalStateException("无法打开：$path")
            return ins.use { it.readBytes().toString(Charsets.UTF_8) }
        }
        val f = File(path)
        if (!f.exists()) throw IllegalArgumentException("文件不存在：$path")
        if (f.isDirectory) throw IllegalArgumentException("不是文件：$path")
        return f.readText(Charsets.UTF_8)
    }

    /**
     * **读整份文本**（不做行切片）—— 给 Kotlin 内部的只读用途，不走通道。
     *
     * 与 [readText] 的区别：那个是给模型看的（按行取、必须置 `truncated`），
     * 这个是给机械用途的（数 JSON 数组长度），切片反而会切断合法 JSON。
     * 失败抛异常，由调用方决定怎么兜。
     */
    suspend fun readWholeText(path: String): String = withContext(Dispatchers.IO) {
        readTextInternal(normalize(path) ?: throw IllegalArgumentException("路径为空"))
    }

    // ================================================================ readTailLines

    /**
     * `fs.readTailLines` → `{ok, text, truncated, totalLines?}`
     *
     * ## 为什么需要"从末尾读"
     *
     * 会话 `.jsonl` 是**只追加**的，越用越长（几百条消息能到几 MB）。
     * 而 UI 每次切会话都要"显示最近这些条" —— 用 [readText] 的话必须
     * **整文件读进来再切尾巴**，内存峰值 = 2× 文件大小（原始 String + split 出的
     * List<String>），几百条会话在真机上就是明显的掉帧甚至 OOM。
     *
     * 这个方法只把**最后 N 行**读进内存：
     *
     * | 路由 | 做法 | 复杂度 |
     * |---|---|---|
     * | POSIX | `RandomAccessFile` 从文件尾**反向按块 seek**，数够 N 个换行就停 | O(尾部字节) |
     * | SAF | `InputStream` 顺序流 + **环形缓冲**保留最后 N 行 | O(全文件) 时间 / O(N) 内存 |
     *
     * SAF 那条拿不到随机访问（provider 给的是顺序流，长度还可能报 0），
     * 所以退成"读完但只留尾巴" —— 时间不省，**内存**仍是 O(N)。
     * 这条差异如实记在这里，不假装两条一样快。
     *
     * @param maxLines 最多返回多少行（从末尾数）；`<= 0` 用默认 400，
     *                 硬上限 [HARD_MAX_TAIL_LINES]
     * @param defaultLines 调用方没给 `maxLines` 时用多少（由 Dart 决定并显式传，
     *                     这里只做兜底）
     */
    suspend fun readTailLines(
        path: String,
        maxLines: Int,
        defaultLines: Int = DEFAULT_TAIL_LINES,
    ): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val want = (if (maxLines <= 0) defaultLines else maxLines)
            .coerceIn(1, HARD_MAX_TAIL_LINES)

        val saf = registry.matchSaf(p)
        if (saf != null) {
            val doc = resolveSaf(saf.first, saf.second)
                ?: throw IllegalArgumentException("文件不存在：$p")
            if (doc.isDirectory) throw IllegalArgumentException("不是文件：$p")
            val ins = context.contentResolver.openInputStream(doc.uri)
                ?: throw IllegalStateException("无法打开：$p")
            val all = ins.use { streamTailLines(it, want) }
            return@guard ok(
                "text" to all.joinToString("\n"),
                "truncated" to (all.size >= want),
                "route" to "saf",
            )
        }

        val f = File(p)
        if (!f.exists()) throw IllegalArgumentException("文件不存在：$p")
        if (f.isDirectory) throw IllegalArgumentException("不是文件：$p")
        if (f.length() == 0L) {
            return@guard ok("text" to "", "truncated" to false, "route" to "posix")
        }

        val tail = readTailFromRandomAccess(f, want)
        ok(
            "text" to tail.joinToString("\n"),
            // 拿满了 want 行 ⇒ 前面**可能**还有，如实置 truncated。
            // 注意这条语义是"可能还有更多"，不是"确定还有"：正好 N 行的文件
            // 也会置 true。要精确判断需要多读一行，代价不值得 ——
            // 调用方拿到 true 只会多显示一句"更早的消息未加载"，不会出错。
            "truncated" to (tail.size >= want),
            "route" to "posix",
        )
    }

    suspend fun summaryCandidates(path: String, tree: String): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val file = File(p)
        require(file.extension == "jsonl" && file.parentFile?.name == "sessions" &&
            file.parentFile?.parentFile?.name == ".heracles") { "无效的会话路径" }
        val saf = registry.matchSaf(p)
        val input = if (saf == null) {
            file.inputStream()
        } else {
            val doc = resolveSaf(saf.first, saf.second)
                ?: throw IllegalArgumentException("原会话已不存在")
            context.contentResolver.openInputStream(doc.uri)
                ?: throw IllegalStateException("无法读取原会话")
        }
        ok("lines" to input.use { AgentSummaryHistory.candidates(it, tree) })
    }

    /** 从文件尾反向读最后 [want] 行（POSIX）。 */
    private fun readTailFromRandomAccess(file: File, want: Int): List<String> {
        java.io.RandomAccessFile(file, "r").use { raf ->
            val len = raf.length()
            if (len == 0L) return emptyList()

            // 末尾是换行时先跳过它，否则会多出一个"空行"占掉一行额度
            var pos = len
            raf.seek(len - 1)
            if (raf.read() == '\n'.code) pos = len - 1
            if (pos <= 0L) return emptyList()

            // 阶段 1：反向扫字节，定位第 want 个换行后的起始偏移。
            // 只找单字节 0x0A（UTF-8 多字节后续字节永不为 0x0A），既避免跨 8KB
            // 块边界截断中文，也彻底修复旧实现中 cut=i 误丢所有后续行的 bug。
            val buf = ByteArray(8 * 1024)
            var newlines = 0
            var readTo = pos
            var startOffset = 0L

            scan@ while (readTo > 0L) {
                val chunkLen = minOf(buf.size.toLong(), readTo).toInt()
                val start = readTo - chunkLen
                raf.seek(start)
                raf.readFully(buf, 0, chunkLen)

                var i = chunkLen - 1
                while (i >= 0) {
                    if (buf[i] == '\n'.code.toByte()) {
                        newlines++
                        if (newlines >= want) {
                            startOffset = start + i + 1
                            break@scan
                        }
                    }
                    i--
                }
                readTo = start
            }

            // 阶段 2：从 startOffset 顺序读到 pos，整段按 UTF-8 解码再按行切分
            val byteCount = (pos - startOffset).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            val outBytes = ByteArray(byteCount)
            raf.seek(startOffset)
            raf.readFully(outBytes)
            return String(outBytes, Charsets.UTF_8)
                .split('\n')
                .map { it.trimEnd('\r') }
        }
    }

    /** 顺序读到底，只保留最后 [want] 行（SAF；内存 O(want)）。 */
    private fun streamTailLines(input: java.io.InputStream, want: Int): List<String> {
        val ring = ArrayDeque<String>()
        input.bufferedReader(Charsets.UTF_8).use { r ->
            while (true) {
                val line = r.readLine() ?: break
                ring.addLast(line)
                if (ring.size > want) ring.removeFirst()
            }
        }
        return ring.toList()
    }

    // ================================================================ readBytes

    /** `fs.readBytes` → `{ok, bytes}`（**不截断**，超限报错） */
    suspend fun readBytes(path: String): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val saf = registry.matchSaf(p)
        if (saf != null) {
            val doc = resolveSaf(saf.first, saf.second)
                ?: throw IllegalArgumentException("文件不存在：$p")
            if (doc.isDirectory) throw IllegalArgumentException("不是文件：$p")
            // SAF 的 length() 常返回 0（长度未知）⇒ 不能只靠它拦，读完再判
            val ins = context.contentResolver.openInputStream(doc.uri)
                ?: throw IllegalStateException("无法打开：$p")
            val bytes = ins.use { readLimited(it, MAX_BINARY_BYTES) }
            return@guard ok("bytes" to bytes)
        }
        val f = File(p)
        if (!f.exists()) throw IllegalArgumentException("文件不存在：$p")
        if (f.isDirectory) throw IllegalArgumentException("不是文件：$p")
        if (f.length() > MAX_BINARY_BYTES) {
            throw IllegalArgumentException(
                "文件过大（${f.length()}B > ${MAX_BINARY_BYTES}B）：$p —— 二进制通道不截断"
            )
        }
        ok("bytes" to f.readBytes())
    }

    /** 读流并**在过程中**兜住上限（超限抛，绝不返回半个数组）。 */
    private fun readLimited(input: java.io.InputStream, max: Long): ByteArray {
        val buf = java.io.ByteArrayOutputStream()
        val chunk = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val n = input.read(chunk)
            if (n < 0) break
            total += n
            if (total > max) {
                throw IllegalArgumentException("内容过大（超过 ${max}B）—— 二进制通道不截断")
            }
            buf.write(chunk, 0, n)
        }
        return buf.toByteArray()
    }

    // ================================================================ write

    /** `fs.writeText` → `{ok}` */
    suspend fun writeText(path: String, text: String): Map<String, Any?> =
        writeBytes(path, text.toByteArray(Charsets.UTF_8))

    /**
     * `fs.appendText` → `{ok}` —— **真正的追加入口**（2026-10-23 新增）。
     *
     * ## 为什么必须加这一个方法（会话卡顿的根因）
     *
     * 会话 `.jsonl` 是**严格 append-only** 的，但通道过去只有 `fs.writeText`
     * （整体覆盖）。于是 Dart 侧每次追加一条消息都要
     * 「读全文 → 拼一行 → 写全文」：
     *
     * | 消息条数 | 每次 append 搬运的量 |
     * |---|---|
     * | 10 | ~2 KB |
     * | 200 | ~40 KB |
     * | 1000 | ~200 KB ×2（读 + 写） |
     *
     * 一轮对话有 3–5 次 append（用户消息 / 每步 / 每个工具 / 回答），
     * ⇒ **O(n²)**：长会话越聊越卡，且每次都要过一趟 1MB 文本上限那道闸
     * （超过就**拒绝写入**，会话从此"卡住不动"）。
     *
     * 这个方法把代价降成 O(追加量)：
     *
     * | 路由 | 做法 |
     * |---|---|
     * | POSIX | `FileOutputStream(f, append = true)` —— 真正的 O(1) 追加 |
     * | SAF | `openOutputStream(uri, "wa")`（append 模式） |
     *
     * ## 与 [writeBytes] 的两个有意差异
     *
     * 1. **父目录不自动创建**：追加的目标文件必须已存在或在已存在的目录里。
     *    父目录不存在 ⇒ 明确报错（调用方应先用 `fs.writeText` 建首行）。
     *    理由：静默 mkdir 会让"路径打错"表现为"写成功了但读不到"。
     * 2. **不做文件名改写防护**：追加不创建文件，provider 没有机会改名。
     *
     * ⚠️ SAF 的 `"wa"` 模式**不是所有 provider 都支持**。不支持时抛异常，
     * 这里会如实回 `{ok:false}`，Dart 侧**回落到读改写**（那条路仍然正确，
     * 只是慢）。**绝不假装追加成功** —— 那会让会话丢行。
     */
    suspend fun appendText(path: String, text: String): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.size.toLong() > MAX_BINARY_BYTES) {
            throw IllegalArgumentException("追加过大（${bytes.size}B）：$p")
        }

        val saf = registry.matchSaf(p)
        if (saf != null) {
            val (entry, rel) = saf
            val fileName = rel.substringAfterLast('/')
            if (fileName.isEmpty()) throw IllegalArgumentException("路径指向工作区根，无法追加：$p")
            val parentRel = rel.substringBeforeLast('/', "")
            val parent = resolveSaf(entry, parentRel)
                ?: throw IllegalArgumentException("父目录不存在：$p")
            val existing = findChild(parent, fileName)
                ?: throw IllegalArgumentException("文件不存在：$p（追加不会创建新文件）")
            // "wa" = write + append。不支持时抛，交给 Dart 侧回落
            //
            // ★ 2026-10-23 真机修复：**SAF 的 "wa" 会阻塞，不只是抛**。
            //
            // ## 现场
            // 用户工作区是 SAF 选中的目录。会话追加改走 `fs.appendText` 之后，
            // 发消息只出现用户气泡、模型**零事件**、顶栏用量 `— 0%` ——
            // 因为 `appendMessage`（写用户消息那一行）卡在这里，run 根本没开始。
            //
            // ## 为什么不能只靠 Dart 侧的回落
            // `session_store` 早就为"不支持追加"准备了回落（读改写，老路径、
            // 已验证可用），但那只在**抛错**时触发；provider 选择**阻塞**时
            // 永远等不到回错 ⇒ 回落根本没机会跑。
            //
            // ## 所以
            // 给这次**外部 provider 调用**加上界，超时按"不支持追加"回报
            // （文案必须带 `不支持追加`，Dart 侧靠它判定回落）。
            // ⚠️ 超时在这里的意义不是"掩盖逻辑问题"，而是**把控制权交回
            //   已验证的正确路径**；POSIX 分支仍然走真追加，一点不受影响。
            val wrote = withTimeoutOrNull(SAF_APPEND_TIMEOUT_MS) {
                val out = context.contentResolver.openOutputStream(existing.uri, "wa")
                    ?: throw IllegalStateException("该位置不支持追加写入：$p")
                out.use {
                    it.write(bytes)
                    it.flush()
                }
                true
            }
            if (wrote != true) {
                throw IllegalStateException("该位置不支持追加写入（provider 超时）：$p")
            }
            return@guard ok("mode" to "append")
        }

        val f = File(p)
        if (f.isDirectory) throw IllegalArgumentException("不是文件：$p")
        if (!f.exists()) {
            // 文件不存在**不**替它创建：调用方应先用 writeText 写首行。
            // 但如果是"父目录在、文件还没建"的第一次追加，建一个空文件是合理的
            val parent = f.parentFile
            if (parent == null || !parent.isDirectory) {
                throw IllegalArgumentException("父目录不存在：$p（追加不会创建目录）")
            }
            if (!f.createNewFile()) {
                throw IllegalStateException("无法创建文件：$p")
            }
        }
        java.io.FileOutputStream(f, /* append = */ true).use { out ->
            out.write(bytes)
            out.flush()
        }
        ok("mode" to "append")
    }

    /**
     * `fs.writeBytes` → `{ok}`
     *
     * 父目录不存在时**自动逐级创建**（与老 `WorkspaceFs.writeText` 的语义一致）——
     * 后端写 `.heracles/sessions/x.jsonl` 时不该先自己 mkdir 一遍。
     */
    suspend fun writeBytes(path: String, bytes: ByteArray): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        if (bytes.size.toLong() > MAX_BINARY_BYTES) {
            throw IllegalArgumentException(
                "写入过大（${bytes.size}B > ${MAX_BINARY_BYTES}B）：$p"
            )
        }
        val saf = registry.matchSaf(p)
        if (saf != null) {
            val (entry, rel) = saf
            val fileName = rel.substringAfterLast('/')
            if (fileName.isEmpty()) throw IllegalArgumentException("路径指向工作区根，无法写入：$p")
            val parentRel = rel.substringBeforeLast('/', "")
            val parent = resolveOrCreateSaf(entry, parentRel)
                ?: throw IllegalStateException("无法创建目录：$parentRel")
            writeSafFile(parent, fileName, bytes)
            return@guard ok()
        }
        val f = File(p)
        val parent = f.parentFile
        if (parent != null && !parent.isDirectory && !parent.mkdirs()) {
            throw IllegalStateException("无法创建父目录：${parent.absolutePath}")
        }
        // 原子写入：先写同目录临时文件再 rename，避免进程被杀导致 index.json / .jsonl 截断损坏
        val tmp = File(parent ?: f.absoluteFile.parentFile, ".${f.name}.${System.nanoTime()}.tmp")
        try {
            tmp.writeBytes(bytes)
            if (!tmp.renameTo(f)) {
                // 部分 FUSE / 外置存储不支持覆盖 rename，降级为原地写入
                f.writeBytes(bytes)
                tmp.delete()
            }
        } catch (t: Throwable) {
            runCatching { tmp.delete() }
            throw t
        }
        ok()
    }

    /** SAF 写一个文件（含"删旧建新"与**文件名改写**防护）。 */
    private fun writeSafFile(parent: DocumentFile, fileName: String, bytes: ByteArray) {
        // 已存在就先删（DocumentFile 没有 truncate）；删不掉则降级为原地截断覆盖
        findChild(parent, fileName)?.let { existing ->
            if (!existing.delete()) {
                runCatching {
                    context.contentResolver.openOutputStream(existing.uri, "wt")?.use { out ->
                        out.write(bytes)
                        out.flush()
                    } ?: throw IllegalStateException("无法打开输出流")
                }.getOrElse {
                    throw IllegalStateException(
                        "无法覆盖已存在的文件且无法原地重写：$fileName" +
                            "（${it.javaClass.simpleName}: ${it.message}）"
                    )
                }
                return
            }
        }

        val created = parent.createFile(mimeOf(fileName), fileName)
            ?: throw IllegalStateException("无法创建文件：$fileName（父目录可能不可写）")

        // ★ provider 可能无视我们给的名字（实测：text/plain + hello.py → hello.py.txt）。
        //   名字不符**必须**报错：让模型写出的文件名与它以为的不一致，比直接失败更糟
        //   （下一轮 readText 找不到，会陷入困惑循环）。
        if (created.name != fileName) {
            val wrong = created.name
            created.delete()
            val retry = parent.createFile("application/octet-stream", fileName)
            if (retry == null || retry.name != fileName) {
                retry?.delete()
                throw IllegalStateException(
                    "文件系统改写了文件名：请求 $fileName，实际 $wrong。该位置不支持原样命名。"
                )
            }
            writeToDoc(retry, bytes, fileName)
            return
        }
        writeToDoc(created, bytes, fileName)
    }

    /** 通过 ContentResolver 将字节数组截断写入指定的 DocumentFile。 */
    private fun writeToDoc(doc: DocumentFile, bytes: ByteArray, name: String) {
        context.contentResolver.openOutputStream(doc.uri, "wt")?.use { out ->
            out.write(bytes)
            out.flush()
        } ?: throw IllegalStateException("无法写入：$name")
    }

    // ================================================================ mkdir

    /** `fs.mkdir` → `{ok}`（**逐级创建**，已存在视为成功） */
    suspend fun mkdir(path: String): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val saf = registry.matchSaf(p)
        if (saf != null) {
            resolveOrCreateSaf(saf.first, saf.second)
                ?: throw IllegalStateException("无法创建目录：$p（SAF 授权可能不含写权限）")
            return@guard ok()
        }
        val f = File(p)
        if (f.isDirectory) return@guard ok()
        if (!f.mkdirs() && !f.isDirectory) {
            throw IllegalStateException("无法创建目录：$p")
        }
        ok()
    }

    // ================================================================ delete

    /**
     * `fs.delete` → `{ok}`
     *
     * ## SAF 下目录删除是**递归**的 —— 这里按 `recursive` 明确区分
     *
     * `DocumentFile.delete()` 对目录**连内容一起删**，而工作区是用户的真实项目。
     * 所以：
     * · `recursive = false` 且目标是目录 ⇒ **拒绝**（说清楚为什么）；
     * · `recursive = true` 且目标是目录 ⇒ 允许，但先**自下而上**数一遍子项，
     *   超过 [HARD_MAX_ENTRIES] 直接拒绝（**一个文件都没删**）。
     */
    suspend fun delete(path: String, recursive: Boolean): Map<String, Any?> = guard {
        val p = normalize(path) ?: throw IllegalArgumentException("路径为空")
        val saf = registry.matchSaf(p)
        if (saf != null) {
            val doc = resolveSaf(saf.first, saf.second)
                ?: return@guard ok("existed" to false) // 本来就没有 —— 幂等
            if (doc.isDirectory) {
                if (!recursive) {
                    return@guard fail(
                        "拒绝删除目录「${p}」：需要 recursive=true。\n" +
                            "在 SAF 工作区里删除目录是**递归**的（整棵子树一起没了），" +
                            "所以必须显式确认。"
                    )
                }
                if (countSaf(doc, HARD_MAX_ENTRIES) > HARD_MAX_ENTRIES) {
                    return@guard fail(
                        "目录子项过多（超过 $HARD_MAX_ENTRIES 项），已拒绝删除 —— " +
                            "**一个文件都没有删除**。请先在文件管理器里清理。"
                    )
                }
                val okDeleted = runCatching { doc.delete() }.getOrDefault(false)
                if (!okDeleted) return@guard fail("无法删除目录：$p")
                return@guard ok()
            }
            val okFile = runCatching { doc.delete() }.getOrDefault(false)
            if (!okFile) return@guard fail("无法删除文件：$p")
            return@guard ok()
        }

        val f = File(p)
        if (!f.exists()) return@guard ok("existed" to false)
        if (f.isDirectory && !recursive) {
            return@guard fail("「$p」是目录，删除它需要 recursive=true（会连同里面的内容一起删）")
        }
        val deleted = if (f.isDirectory) f.deleteRecursively() else f.delete()
        if (!deleted && f.exists()) throw IllegalStateException("无法删除：$p")
        ok()
    }

    /** 递归数子项，到 `cap` 就停（用于"删之前先看有多大"）。 */
    private fun countSaf(dir: DocumentFile, cap: Int): Int {
        var n = 0
        /** 递归统计 SAF 目录下的子项数量，超过上限即提前返回。 */
        fun walk(d: DocumentFile, depth: Int) {
            if (n > cap) return
            val children = runCatching { d.listFiles() }.getOrNull() ?: return
            for (c in children) {
                n++
                if (n > cap) return
                if (c.isDirectory && depth < MAX_DEPTH) walk(c, depth + 1)
            }
        }
        walk(dir, 0)
        return n
    }

    // ================================================================ rename

    /**
     * `fs.rename` → `{ok}`
     *
     * ⚠️ **SAF 下不能 rename 目录** —— 明确拒绝，不假装成功。
     * 文件可以：先读出来、写到新位置、删掉旧的（"复制 + 删源"），
     * 并在最后如实报告它**不是原子操作**。
     */
    suspend fun rename(from: String, to: String): Map<String, Any?> = guard {
        val src = normalize(from) ?: throw IllegalArgumentException("from 为空")
        val dst = normalize(to) ?: throw IllegalArgumentException("to 为空")

        val srcSaf = registry.matchSaf(src)
        val dstSaf = registry.matchSaf(dst)

        if (srcSaf == null && dstSaf == null) {
            val a = File(src)
            if (!a.exists()) throw IllegalArgumentException("源不存在：$src")
            val b = File(dst)
            b.parentFile?.let { if (!it.isDirectory && !it.mkdirs()) throw IllegalStateException("无法创建父目录") }
            if (b.exists()) throw IllegalStateException("目标已存在：$dst")
            if (!a.renameTo(b)) throw IllegalStateException("重命名失败：$src → $dst")
            return@guard ok()
        }

        // 跨路由（POSIX → SAF 或反之）一律按"复制 + 删源"处理，且**不掩盖非原子性**
        if (srcSaf != null) {
            val doc = resolveSaf(srcSaf.first, srcSaf.second)
                ?: throw IllegalArgumentException("源不存在：$src")
            if (doc.isDirectory) {
                return@guard fail(
                    "SAF 工作区不支持重命名目录：「$src」。\n" +
                        "`DocumentFile.renameTo()` 对目录在多数 provider 上不可靠，" +
                        "所以这里如实拒绝，而不是给你一个「看起来成功」的假象。\n" +
                        "可以改为：逐个文件复制到新目录，再删除旧目录。"
                )
            }
        }
        val bytes = (readBytes(src)["bytes"] as? ByteArray)
            ?: throw IllegalStateException("读取源文件失败：$src")
        val w = writeBytes(dst, bytes)
        if (w["ok"] != true) throw IllegalStateException("写入目标失败：${w["error"]}")
        val d = delete(src, recursive = false)
        if (d["ok"] != true) throw IllegalStateException("已复制但无法删除源文件：$src")
        // 如实告知：这条路不是原子操作
        ok("note" to "已复制到新位置并删除源文件（非原子操作）")
    }

    // ================================================================ copy

    /** `fs.copy` → `{ok}`（目录**递归**复制；SAF 下走 DocumentFile 逐级建） */
    suspend fun copy(from: String, to: String): Map<String, Any?> = guard {
        val src = normalize(from) ?: throw IllegalArgumentException("from 为空")
        val dst = normalize(to) ?: throw IllegalArgumentException("to 为空")
        if (src == dst) throw IllegalArgumentException("源与目标是同一个路径")

        val srcSaf = registry.matchSaf(src)
        val srcDoc = if (srcSaf != null) {
            resolveSaf(srcSaf.first, srcSaf.second)
                ?: throw IllegalArgumentException("源不存在：$src")
        } else {
            if (!File(src).exists()) throw IllegalArgumentException("源不存在：$src")
            null
        }

        // 统一策略：先读出来（文件）/ 列出（目录），再交给 write 侧路由。
        // 这样四条组合（POSIX/SAF × POSIX/SAF）只需要一套代码。
        val isDir = srcDoc?.isDirectory ?: File(src).isDirectory
        if (!isDir) {
            val bytes = (readBytes(src)["bytes"] as? ByteArray)
                ?: throw IllegalStateException("读取源文件失败：$src")
            val w = writeBytes(dst, bytes)
            if (w["ok"] != true) throw IllegalStateException("写入目标失败：${w["error"]}")
            return@guard ok()
        }

        // 目录：递归。先建目标根，再逐个搬。
        val mk = mkdir(dst)
        if (mk["ok"] != true) throw IllegalStateException("无法创建目标目录：${mk["error"]}")
        val listed = list(src, recursive = true, maxEntries = HARD_MAX_ENTRIES)
        if (listed["ok"] != true) throw IllegalStateException("列举源目录失败：${listed["error"]}")
        if (listed["truncated"] == true) {
            throw IllegalStateException(
                "源目录条目超过 $HARD_MAX_ENTRIES 项，已拒绝复制 —— **一个文件都没有复制**。"
            )
        }
        @Suppress("UNCHECKED_CAST")
        val entries = listed["entries"] as? List<Map<String, Any?>> ?: emptyList()

        // 自顶向下：目录先建，文件后写（list 的递归顺序是前序，目录先于其子项出现）
        for (e in entries) {
            val p = e["path"] as? String ?: continue
            val rel = p.removePrefix(src.trimEnd('/')).trimStart('/')
            if (rel.isEmpty()) continue
            val target = dst.trimEnd('/') + "/" + rel
            if (e["isDir"] == true) {
                val r = mkdir(target)
                if (r["ok"] != true) throw IllegalStateException("无法创建目录：$target（${r["error"]}）")
            } else {
                val bytes = (readBytes(p)["bytes"] as? ByteArray)
                    ?: throw IllegalStateException("读取失败：$p")
                val r = writeBytes(target, bytes)
                if (r["ok"] != true) throw IllegalStateException("写入失败：$target（${r["error"]}）")
            }
        }
        ok()
    }

    // ================================================================ 内部：SAF

    /**
     * 按 `treeUri` + 相对段找 `DocumentFile`。
     *
     * **路径穿越在这里被结构性排除** —— 逐级 `findChild`，不拼字符串路径。
     * `..` 段直接跳过（与老实现一致）。
     */
    private fun resolveSaf(entry: WorkspaceRegistry.Entry, relativePath: String): DocumentFile? {
        val root = runCatching {
            DocumentFile.fromTreeUri(context, Uri.parse(entry.treeUri))
        }.getOrNull() ?: return null
        var cur: DocumentFile = root
        val rel = relativePath.trim('/')
        if (rel.isEmpty()) return cur
        for (seg in rel.split('/')) {
            if (seg.isEmpty() || seg == "." || seg == "..") continue
            cur = findChild(cur, seg) ?: return null
        }
        return cur
    }

    /** 找到父目录，不存在则逐级创建。 */
    private fun resolveOrCreateSaf(
        entry: WorkspaceRegistry.Entry,
        relativePath: String,
    ): DocumentFile? {
        val root = runCatching {
            DocumentFile.fromTreeUri(context, Uri.parse(entry.treeUri))
        }.getOrNull() ?: return null
        var cur: DocumentFile = root
        val rel = relativePath.trim('/')
        if (rel.isEmpty()) return cur
        for (seg in rel.split('/')) {
            if (seg.isEmpty() || seg == "." || seg == "..") continue
            val next = findChild(cur, seg)
            if (next != null && next.isDirectory) {
                cur = next
                continue
            }
            // ★ 建目录失败后**必须再查一次**（真机事故）：DocumentsProvider 在同名目录
            //   已存在时会**自动改名**成 `名字 (1)` 并返回成功 ⇒ 33 个 `.heracles (N)` 垃圾目录。
            //   ⇒ 建完先看返回的名字；不一致就用回原名那个，并把刚建的空目录删掉。
            val created = cur.createDirectory(seg) ?: return null
            if (created.name != seg) {
                runCatching { created.delete() }
                cur = findChild(cur, seg) ?: return null
            } else {
                cur = created
            }
        }
        return cur
    }

    /**
     * 在 [dir] 里按名字找子项。
     *
     * `findFile` 走文档 id 精确匹配，真机上出现过"目录明明在、findFile 却返回 null"
     * ⇒ 二级降级为遍历比对（外部存储大小写不敏感，display name 大小写可能不同）。
     */
    private fun findChild(dir: DocumentFile, name: String): DocumentFile? {
        dir.findFile(name)?.let { return it }
        return runCatching {
            dir.listFiles().firstOrNull { it.name?.equals(name, ignoreCase = true) == true }
        }.getOrNull()
    }

    /** `createFile` 的 MIME —— **不能用 `text/plain`**，否则 provider 会自动补 `.txt`。 */
    private fun mimeOf(fileName: String): String {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        return when (ext) {
            "json" -> "application/json"
            "xml" -> "text/xml"
            "html", "htm" -> "text/html"
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "gif" -> "image/gif"
            "webp" -> "image/webp"
            "pdf" -> "application/pdf"
            "zip" -> "application/zip"
            // 其余一律用无扩展名偏好的类型，保住原文件名
            else -> "application/octet-stream"
        }
    }

    // ================================================================ 内部：路径

    /**
     * 归一化：反斜杠 → 正斜杠、折叠重复分隔符、去掉末尾 `/`。
     *
     * **不解析 `..`** —— 那需要真实文件系统语义，而 SAF 侧根本没有真实路径。
     * 相对路径一律拒绝（本类的契约就是绝对 POSIX 路径）。
     */
    private fun normalize(raw: String): String? {
        val s = raw.trim()
        if (s.isEmpty()) return null
        if (!s.startsWith("/")) return null // 相对路径：调用方给错了，如实拒绝
        val cleaned = s.replace('\\', '/').replace(Regex("/{2,}"), "/")
        return if (cleaned.length > 1) cleaned.trimEnd('/') else cleaned
    }

    // ================================================================ #14 SAF ↔ 私有沙箱增量镜像同步

    private val syncIgnoredDirs = setOf(
        ".git",
        "node_modules",
        ".dart_tool",
        "build",
        ".gradle",
        ".heracles",
        "__pycache__",
        ".venv",
    )

    /**
     * #14：在已登记的 SAF 工作区与 App 私有 POSIX 镜像目录之间执行增量文件同步。
     *
     * @param safPath 已登记的 SAF 工作区根路径
     * @param direction `"to_mirror"`（SAF → 私有沙箱）或 `"to_saf"`（私有沙箱 → SAF）
     */
    suspend fun syncSafMirror(
        safPath: String,
        direction: String,
    ): Map<String, Any?> = withContext(Dispatchers.IO) {
        val norm = normalize(safPath) ?: return@withContext fail("路径无效：$safPath")
        val matched = registry.matchSaf(norm)
            ?: return@withContext fail("未找到已授权的外部 SAF 目录：$norm")
        val entry = matched.first
        val treeUri = runCatching { Uri.parse(entry.treeUri) }.getOrNull()
            ?: return@withContext fail("SAF URI 无效")
        val safRoot = DocumentFile.fromTreeUri(context, treeUri)
            ?: return@withContext fail("无法打开外部目录权限，请重新选择目录")

        val base = context.getExternalFilesDir(null)
            ?: return@withContext fail("外部私有目录不可用")
        val safeName = entry.name.trim()
            .replace(Regex("""[\\/:*?"<>|\s]+"""), "-")
            .trim('-', '.')
            .ifEmpty { "saf-mirror" }
        val mirrorRoot = File(File(base, "saf-mirrors"), safeName)
        if (!mirrorRoot.isDirectory && !mirrorRoot.mkdirs()) {
            return@withContext fail("无法创建私有镜像目录")
        }

        var copied = 0
        var skipped = 0
        val maxFiles = 2000

        try {
            if (direction == "to_saf") {
                fun pushDir(srcDir: File, dstDoc: DocumentFile, depth: Int) {
                    if (depth > MAX_DEPTH || copied + skipped >= maxFiles) return
                    val children = srcDir.listFiles() ?: return
                    for (child in children) {
                        if (copied + skipped >= maxFiles) break
                        val name = child.name
                        if (name.isEmpty()) continue
                        if (child.isDirectory) {
                            if (name in syncIgnoredDirs) continue
                            val subDoc = findChild(dstDoc, name)?.takeIf { it.isDirectory }
                                ?: dstDoc.createDirectory(name)
                                ?: continue
                            pushDir(child, subDoc, depth + 1)
                        } else if (child.isFile) {
                            if (child.length() > MAX_BINARY_BYTES) {
                                skipped++
                                continue
                            }
                            val existing = findChild(dstDoc, name)?.takeIf { it.isFile }
                            if (existing != null &&
                                existing.length() == child.length() &&
                                existing.lastModified() >= child.lastModified()
                            ) {
                                skipped++
                                continue
                            }
                            val target = existing ?: dstDoc.createFile(mimeOf(name), name) ?: continue
                            context.contentResolver.openOutputStream(target.uri, "wt")?.use { out ->
                                child.inputStream().use { inp -> inp.copyTo(out) }
                            }
                            copied++
                        }
                    }
                }
                pushDir(mirrorRoot, safRoot, 0)
            } else {
                fun pullDir(srcDoc: DocumentFile, dstDir: File, depth: Int) {
                    if (depth > MAX_DEPTH || copied + skipped >= maxFiles) return
                    if (!dstDir.isDirectory) dstDir.mkdirs()
                    for (child in srcDoc.listFiles()) {
                        if (copied + skipped >= maxFiles) break
                        val name = child.name ?: continue
                        if (child.isDirectory) {
                            if (name in syncIgnoredDirs) continue
                            pullDir(child, File(dstDir, name), depth + 1)
                        } else if (child.isFile) {
                            val len = child.length()
                            if (len > MAX_BINARY_BYTES) {
                                skipped++
                                continue
                            }
                            val dstFile = File(dstDir, name)
                            if (dstFile.isFile &&
                                dstFile.length() == len &&
                                dstFile.lastModified() >= child.lastModified()
                            ) {
                                skipped++
                                continue
                            }
                            context.contentResolver.openInputStream(child.uri)?.use { inp ->
                                dstFile.outputStream().use { out -> inp.copyTo(out) }
                            }
                            if (child.lastModified() > 0) {
                                dstFile.setLastModified(child.lastModified())
                            }
                            copied++
                        }
                    }
                }
                pullDir(safRoot, mirrorRoot, 0)
                registry.add(
                    path = mirrorRoot.absolutePath,
                    name = "${entry.name}（沙箱镜像）",
                )
            }
            ok(
                "copied" to copied,
                "skipped" to skipped,
                "mirrorPath" to mirrorRoot.absolutePath,
                "direction" to direction,
            )
        } catch (e: Exception) {
            fail("同步失败：${e.message ?: "未知错误"}")
        }
    }

    // ================================================================ F01/F02 权限受控只读来源解析

    /**
     * 来源解析失败异常：携带结构化错误码与对用户安全可读的提示（不暴露敏感内部路径）。
     */
    class SourceAccessException(
        val code: String,
        override val message: String,
    ) : Exception(message)

    /**
     * 权限受控的只读文件来源（供原文件分享与完整 PDF 导出共用）。
     */
    data class ResolvedReadSource(
        val sourceKind: String,
        val displayName: String,
        val mimeType: String?,
        val sizeBytes: Long?,
        val lastModifiedMs: Long?,
        val canonicalRef: String,
        val openStream: () -> java.io.InputStream,
    )

    /**
     * 按「已授权 content URI -> 已登记 SAF 工作区 -> 允许根目录下的本地文件」分派只读来源。
     *
     * 硬约束（V3.1 F01）：
     * 1. 命中 SAF 工作区后若解析或读取失败，**绝不**绕回 `java.io.File`；
     * 2. 本地文件必须通过规范路径校验，拒绝应用私有配置/数据库目录（如 `shared_prefs` / `databases`）；
     * 3. 兼容应用临时导出/备份目录与已登记工作区。
     */
    fun resolveReadSource(
        rawRef: String,
        displayNameHint: String? = null,
    ): ResolvedReadSource {
        val ref = rawRef.trim()
        if (ref.isEmpty()) {
            throw SourceAccessException("invalid_source", "文件来源为空")
        }

        // 1. 已授权 content:// URI
        if (ref.startsWith("content://")) {
            val uri = try {
                Uri.parse(ref)
            } catch (_: Exception) {
                throw SourceAccessException("invalid_uri", "文件链接无效")
            }
            val meta = queryContentMeta(uri)
            val displayName = sanitizeDisplayName(
                displayNameHint?.takeIf { it.isNotBlank() }
                    ?: meta.displayName
                    ?: uri.lastPathSegment?.substringAfterLast('/')
                    ?: "shared_file",
            )
            val mime = meta.mimeType ?: context.contentResolver.getType(uri)
            // 先试探一次可读性，捕获授权撤销或来源已删除
            try {
                context.contentResolver.openInputStream(uri)?.close()
                    ?: throw SourceAccessException("source_unreadable", "无法读取所选文件，请确认文件存在并重新授权")
            } catch (e: SecurityException) {
                throw SourceAccessException("permission_revoked", "文件访问授权已失效，请重新授权")
            } catch (e: SourceAccessException) {
                throw e
            } catch (_: java.io.FileNotFoundException) {
                throw SourceAccessException("not_found", "原文件不存在或已被移除")
            } catch (_: Exception) {
                throw SourceAccessException("source_unreadable", "无法打开原文件")
            }
            return ResolvedReadSource(
                sourceKind = "content_uri",
                displayName = displayName,
                mimeType = mime,
                sizeBytes = meta.sizeBytes,
                lastModifiedMs = meta.lastModifiedMs,
                canonicalRef = ref,
                openStream = {
                    try {
                        context.contentResolver.openInputStream(uri)
                            ?: throw SourceAccessException("source_unreadable", "无法打开原文件流")
                    } catch (e: SecurityException) {
                        throw SourceAccessException("permission_revoked", "文件访问授权已失效，请重新授权")
                    }
                },
            )
        }

        // 2. 已登记 SAF 工作区路径（命中 SAF 后失败禁止绕回本地 File）
        val normalized = normalize(ref)
            ?: throw SourceAccessException("invalid_source", "文件路径无效")
        val saf = registry.matchSaf(normalized)
        if (saf != null) {
            val doc = try {
                resolveSaf(saf.first, saf.second)
            } catch (_: SecurityException) {
                throw SourceAccessException("permission_revoked", "文件夹授权已失效，请重新授权该工作区")
            } catch (_: Exception) {
                throw SourceAccessException("saf_resolve_failed", "无法访问已授权目录中的文件，请刷新后重试")
            }
            if (doc == null || !doc.exists()) {
                throw SourceAccessException("not_found", "文件不存在或已被移除")
            }
            if (doc.isDirectory) {
                throw SourceAccessException("not_a_file", "无法分享或导出文件夹")
            }
            val uri = doc.uri
            try {
                context.contentResolver.openInputStream(uri)?.close()
                    ?: throw SourceAccessException("source_unreadable", "无法读取工作区文件")
            } catch (_: SecurityException) {
                throw SourceAccessException("permission_revoked", "文件夹授权已失效，请重新授权该工作区")
            } catch (e: SourceAccessException) {
                throw e
            } catch (_: java.io.FileNotFoundException) {
                throw SourceAccessException("not_found", "文件不存在或已被移除")
            } catch (_: Exception) {
                throw SourceAccessException("source_unreadable", "无法读取工作区文件")
            }
            val displayName = sanitizeDisplayName(
                displayNameHint?.takeIf { it.isNotBlank() }
                    ?: doc.name
                    ?: normalized.substringAfterLast('/'),
            )
            return ResolvedReadSource(
                sourceKind = "saf_workspace",
                displayName = displayName,
                mimeType = doc.type ?: mimeOf(displayName),
                sizeBytes = doc.length().takeIf { it >= 0 },
                lastModifiedMs = doc.lastModified().takeIf { it > 0 },
                canonicalRef = uri.toString(),
                openStream = {
                    try {
                        context.contentResolver.openInputStream(uri)
                            ?: throw SourceAccessException("source_unreadable", "无法打开工作区文件流")
                    } catch (_: SecurityException) {
                        throw SourceAccessException("permission_revoked", "文件夹授权已失效，请重新授权该工作区")
                    }
                },
            )
        }

        // 3. 允许根目录下的本地文件
        val rawFile = File(normalized)
        val canonical = try {
            rawFile.canonicalFile
        } catch (_: Exception) {
            throw SourceAccessException("invalid_source", "文件路径无效")
        }
        if (!isAllowedLocalReadPath(canonical)) {
            throw SourceAccessException("path_not_allowed", "无权访问该位置的文件")
        }
        if (!canonical.exists()) {
            throw SourceAccessException("not_found", "文件不存在或已被移除")
        }
        if (!canonical.isFile) {
            throw SourceAccessException("not_a_file", "无法分享或导出文件夹")
        }
        if (!canonical.canRead()) {
            throw SourceAccessException("permission_revoked", "没有读取该文件的权限")
        }
        val displayName = sanitizeDisplayName(
            displayNameHint?.takeIf { it.isNotBlank() } ?: canonical.name,
        )
        return ResolvedReadSource(
            sourceKind = "local_file",
            displayName = displayName,
            mimeType = mimeOf(displayName),
            sizeBytes = canonical.length(),
            lastModifiedMs = canonical.lastModified(),
            canonicalRef = canonical.absolutePath,
            openStream = { canonical.inputStream() },
        )
    }

    private data class ContentMeta(
        val displayName: String?,
        val sizeBytes: Long?,
        val lastModifiedMs: Long?,
        val mimeType: String?,
    )

    private fun queryContentMeta(uri: Uri): ContentMeta {
        var name: String? = null
        var size: Long? = null
        var modified: Long? = null
        var mime: String? = null
        try {
            context.contentResolver.query(
                uri,
                arrayOf(
                    android.provider.OpenableColumns.DISPLAY_NAME,
                    android.provider.OpenableColumns.SIZE,
                    android.provider.DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                    android.provider.DocumentsContract.Document.COLUMN_MIME_TYPE,
                ),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    val ni = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                    if (ni >= 0 && !c.isNull(ni)) name = c.getString(ni)
                    val si = c.getColumnIndex(android.provider.OpenableColumns.SIZE)
                    if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                    val mi = c.getColumnIndex(android.provider.DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                    if (mi >= 0 && !c.isNull(mi)) modified = c.getLong(mi)
                    val ti = c.getColumnIndex(android.provider.DocumentsContract.Document.COLUMN_MIME_TYPE)
                    if (ti >= 0 && !c.isNull(ti)) mime = c.getString(ti)
                }
            }
        } catch (_: SecurityException) {
            throw SourceAccessException("permission_revoked", "文件访问授权已失效，请重新授权")
        } catch (_: Exception) {
            // 部分 provider 不支持全部列，回退仅查 OpenableColumns
            try {
                context.contentResolver.query(
                    uri,
                    arrayOf(
                        android.provider.OpenableColumns.DISPLAY_NAME,
                        android.provider.OpenableColumns.SIZE,
                    ),
                    null,
                    null,
                    null,
                )?.use { c ->
                    if (c.moveToFirst()) {
                        val ni = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                        if (ni >= 0 && !c.isNull(ni)) name = c.getString(ni)
                        val si = c.getColumnIndex(android.provider.OpenableColumns.SIZE)
                        if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                    }
                }
            } catch (_: SecurityException) {
                throw SourceAccessException("permission_revoked", "文件访问授权已失效，请重新授权")
            } catch (_: Exception) {}
        }
        return ContentMeta(name, size, modified, mime)
    }

    /**
     * 校验规范化后的本地文件路径是否落在允许读取的根目录内，并显式拒绝应用敏感私有目录。
     */
    private fun isAllowedLocalReadPath(canonical: File): Boolean {
        val target = canonical.absolutePath
        // 1. 显式拒绝应用私有敏感目录（凭据、数据库、shared_prefs 等）
        val dataDir = context.dataDir?.canonicalFile?.absolutePath
        if (dataDir != null) {
            val blocked = listOf(
                "$dataDir/shared_prefs",
                "$dataDir/databases",
                "$dataDir/no_backup",
                "$dataDir/app_webview",
            )
            if (blocked.any { target == it || target.startsWith("$it/") }) {
                return false
            }
        }
        // 2. 允许的根目录集合
        val allowedRoots = mutableListOf<String>()
        for (entry in registry.list()) {
            if (!entry.isSaf && entry.path.isNotBlank()) {
                try {
                    allowedRoots.add(File(entry.path).canonicalFile.absolutePath)
                } catch (_: Exception) {}
            }
        }
        val appRoots = listOfNotNull(
            context.filesDir,
            context.getExternalFilesDir(null),
            File(context.cacheDir, "shared_out"),
            File(context.cacheDir, "attachments"),
            File(context.cacheDir, "heracles_exports"),
            File(context.cacheDir, "heracles_backups"),
            File(context.cacheDir, "updates"),
            File(context.codeCacheDir, "heracles_exports"),
            File(context.codeCacheDir, "heracles_backups"),
            context.externalCacheDir,
            System.getProperty("java.io.tmpdir")?.let { File(it) },
        )
        for (root in appRoots) {
            try {
                allowedRoots.add(root.canonicalFile.absolutePath)
            } catch (_: Exception) {}
        }
        // 兼容应用缓存下 Dart Directory.systemTemp 生成的临时导出/备份文件
        try {
            val cacheCanonical = context.cacheDir.canonicalFile.absolutePath
            if (target.startsWith("$cacheCanonical/heracles_exports/") ||
                target.startsWith("$cacheCanonical/heracles_backups/") ||
                target.startsWith("$cacheCanonical/shared_out/") ||
                target.startsWith("$cacheCanonical/updates/")
            ) {
                return true
            }
        } catch (_: Exception) {}

        return allowedRoots.any { root ->
            val cleanRoot = root.trimEnd('/')
            target == cleanRoot || target.startsWith("$cleanRoot/")
        }
    }

    private fun sanitizeDisplayName(raw: String): String {
        val base = raw.trim()
            .substringAfterLast('/')
            .substringAfterLast('\\')
            .replace(Regex("""[\\/:*?"<>|\u0000-\u001F]+"""), "_")
            .trim('.')
        return base.ifEmpty { "file" }
    }
}
