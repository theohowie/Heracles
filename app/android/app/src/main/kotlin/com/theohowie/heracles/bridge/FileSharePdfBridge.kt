package com.theohowie.heracles.bridge

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Paint
import android.graphics.pdf.PdfDocument
import android.net.Uri
import android.os.StatFs
import android.provider.OpenableColumns
import android.text.TextPaint
import androidx.core.content.FileProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedReader
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * F01 原文件分享 + F02 完整流式 PDF 导出与系统保存选择器桥接。
 *
 * 设计要点：
 * 1. 所有共享副本写入 `cacheDir/shared_out/op_<opId>/`（与 `update_file_paths.xml` 窄映射精确对齐），
 *    同名文件互不覆盖，按 24h 过期清理；
 * 2. 来源读取统一经 [DeviceFs.resolveReadSource]，禁止 SAF 失败后回退普通文件；
 * 3. PDF 生成、另存（`ACTION_CREATE_DOCUMENT`）、分享完全拆离；
 * 4. 文本分页逐行流式解码并保留前导缩进与空行，无 80 页静默截断，超页/低空间显式失败；
 * 5. 保存选择器状态持久化到 `SharedPreferences`，Activity 重建后可通过 `queryExportState` 恢复。
 */
class FileSharePdfBridge(
    private val context: Context,
    private val deviceFs: DeviceFs,
    private val processScope: CoroutineScope,
) {
    companion object {
        const val SAVE_DOCUMENT_REQUEST_CODE = 18502
        private const val SHARED_OUT_DIR = "shared_out"
        private const val PREFS_NAME = "heracles_file_export_ops"
        private const val KEY_ACTIVE_SAVE_OP = "active_save_op_id"
        private const val KEY_LAST_RESULT_OP = "last_result_op_id"
        private const val OP_PREFIX = "op_state_"
        private const val CLEANUP_TTL_MS = 24L * 60L * 60L * 1000L
        private const val MIN_FREE_SPACE_BYTES = 8L * 1024L * 1024L
        const val DEFAULT_MAX_PDF_PAGES = 500
    }

    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val inFlightShareKeys = ConcurrentHashMap.newKeySet<String>()
    private val cancelledOps = ConcurrentHashMap.newKeySet<String>()
    private val pickerInFlight = AtomicBoolean(false)

    @Volatile
    private var pendingSaveCallback: ((Map<String, Any?>) -> Unit)? = null

    @Volatile
    private var pendingSaveOpId: String? = null

    @Volatile
    private var hostPausedSinceLaunch: Boolean = false

    /** 宿主 Activity 进入 onPause（说明系统保存选择器已真正接管前台）。 */
    fun onHostPaused() {
        if (pickerInFlight.get()) {
            hostPausedSinceLaunch = true
        }
    }

    /**
     * 宿主 Activity 回到 onResume 后调用（需在 onActivityResult 之后延迟触发）：
     * 若系统保存选择器因手势返回/切换任务未投递 `onActivityResult`，自动按取消结算并释放锁，
     * 防止后续再次点击保存 PDF 时永久卡在 `picker_busy`（「保存窗口已打开」）。
     */
    fun onHostResumed() {
        if (pickerInFlight.get() && hostPausedSinceLaunch) {
            settleStalePickerAsCancelled()
        }
    }

    private fun settleStalePickerAsCancelled() {
        val opId = pendingSaveOpId ?: prefs.getString(KEY_ACTIVE_SAVE_OP, null)
        val callback = pendingSaveCallback
        pendingSaveOpId = null
        pendingSaveCallback = null
        hostPausedSinceLaunch = false
        pickerInFlight.set(false)
        prefs.edit().remove(KEY_ACTIVE_SAVE_OP).apply()

        if (!opId.isNullOrBlank()) {
            val cancelled = mapOf(
                "ok" to false,
                "status" to "cancelled",
                "code" to "cancelled",
                "stage" to "save_picker",
                "opId" to opId,
                "error" to "已取消保存",
            )
            persistOpState(opId, cancelled, merge = true)
            prefs.edit().putString(KEY_LAST_RESULT_OP, opId).apply()
            callback?.invoke(cancelled)
        } else {
            callback?.invoke(
                mapOf(
                    "ok" to false,
                    "status" to "cancelled",
                    "code" to "cancelled",
                    "stage" to "save_picker",
                    "error" to "已取消保存",
                ),
            )
        }
    }

    // ================================================================ F01 分享原文件

    /**
     * 分享原文件（兼容旧 `shareFile(path)` 与新 `shareFile(sourceRef, displayName, operationId)`）。
     *
     * 返回结构化状态：`status` ∈ `chooserOpened` | `failed` | `busy`。
     * 面板打开只返回 `chooserOpened`，不误报“已发送”。
     */
    suspend fun shareFile(
        activity: Activity,
        rawRef: String,
        displayNameHint: String? = null,
        operationId: String? = null,
    ): Map<String, Any?> {
        val opId = sanitizeOpId(operationId)
        val dedupeKey = "${rawRef.trim()}|${displayNameHint.orEmpty().trim()}"
        if (!inFlightShareKeys.add(dedupeKey)) {
            return mapOf(
                "ok" to false,
                "status" to "busy",
                "code" to "already_in_progress",
                "stage" to "prepare",
                "opId" to opId,
                "error" to "正在准备分享，请稍候",
            )
        }
        try {
            val prepared = withContext(Dispatchers.IO) {
                pruneExpiredOpDirs()
                val source = deviceFs.resolveReadSource(rawRef, displayNameHint)
                val requiredBytes = (source.sizeBytes ?: 0L) + MIN_FREE_SPACE_BYTES
                if (!hasEnoughSpace(requiredBytes)) {
                    throw DeviceFs.SourceAccessException("low_storage", "设备可用存储空间不足，请清理空间后重试")
                }
                val opDir = createOpDir(opId)
                val dst = File(opDir, source.displayName)
                val copyStats = source.openStream().use { inp ->
                    streamCopyWithSha256(inp, dst)
                }
                val mime = source.mimeType?.takeIf { it.isNotBlank() } ?: mimeFromName(dst.name)
                Triple(dst, mime, copyStats)
            }

            val (dst, mime, copyStats) = prepared
            val uri = try {
                FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", dst)
            } catch (_: IllegalArgumentException) {
                return mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "code" to "uri_config_error",
                    "stage" to "uri_create",
                    "opId" to opId,
                    "error" to "共享目录配置异常，无法生成分享链接",
                )
            }

            val launched = withContext(Dispatchers.Main) {
                launchShareChooser(activity, uri, dst.name, mime)
            }
            if (!launched.first) {
                return mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "code" to (launched.second ?: "chooser_failed"),
                    "stage" to "chooser",
                    "opId" to opId,
                    "error" to (launched.third ?: "无法打开系统分享面板"),
                )
            }

            return mapOf(
                "ok" to true,
                "status" to "chooserOpened",
                "opId" to opId,
                "fileName" to dst.name,
                "mime" to mime,
                "bytes" to copyStats.bytes,
                "sha256" to copyStats.sha256,
                "path" to dst.absolutePath,
            )
        } catch (e: DeviceFs.SourceAccessException) {
            return mapOf(
                "ok" to false,
                "status" to "failed",
                "code" to e.code,
                "stage" to "source_open",
                "opId" to opId,
                "error" to e.message,
            )
        } catch (_: Exception) {
            return mapOf(
                "ok" to false,
                "status" to "failed",
                "code" to "io_error",
                "stage" to "copy",
                "opId" to opId,
                "error" to "准备分享副本失败，请重试",
            )
        } finally {
            inFlightShareKeys.remove(dedupeKey)
        }
    }

    // ================================================================ F02 完整 PDF 生成

    /** 请求取消进行中的 PDF 生成任务。 */
    fun cancelPdfExport(operationId: String) {
        if (operationId.isNotBlank()) {
            cancelledOps.add(operationId.trim())
        }
    }

    /**
     * 生成完整 PDF 到 `shared_out/op_<opId>/<safeName>.pdf`（不自动分享，不自动弹窗）。
     *
     * - 若来源本身已是 PDF（`.pdf` 或 `%PDF-` 文件头），按**原字节逐字流式复制**，保留完全一致的哈希；
     * - 若来源为纯文本/代码/Markdown，逐行流式解码并完整分页（无 80 页静默截断，不 `.trim()` 源文）；
     * - 超出页数上限或空间不足时删除残缺临时文件并明确报错，不静默缺页。
     */
    suspend fun preparePdfExport(
        operationId: String? = null,
        sourceRef: String? = null,
        rawText: String? = null,
        title: String = "document",
        maxPages: Int = DEFAULT_MAX_PDF_PAGES,
        expectedLastModifiedMs: Long? = null,
        expectedSizeBytes: Long? = null,
    ): Map<String, Any?> {
        val opId = sanitizeOpId(operationId)
        cancelledOps.remove(opId)
        val safeBase = sanitizePdfBaseName(title)
        val fileName = "$safeBase.pdf"
        val pageLimit = maxPages.coerceIn(1, 2000)

        return withContext(Dispatchers.IO) {
            pruneExpiredOpDirs()
            if (!hasEnoughSpace(MIN_FREE_SPACE_BYTES)) {
                return@withContext failOp(
                    opId = opId,
                    stage = "prepare",
                    code = "low_storage",
                    error = "设备可用存储空间不足，无法生成 PDF",
                )
            }

            val opDir = createOpDir(opId)
            val dst = File(opDir, fileName)
            try {
                val ref = sourceRef?.trim().orEmpty()
                if (ref.isNotEmpty()) {
                    val source = deviceFs.resolveReadSource(ref, title)
                    if (expectedLastModifiedMs != null &&
                        source.lastModifiedMs != null &&
                        source.lastModifiedMs != expectedLastModifiedMs
                    ) {
                        return@withContext failOp(
                            opId = opId,
                            stage = "source_verify",
                            code = "source_changed",
                            error = "原文件已发生变化，请刷新预览后重新导出",
                        )
                    }
                    if (expectedSizeBytes != null &&
                        source.sizeBytes != null &&
                        source.sizeBytes != expectedSizeBytes
                    ) {
                        return@withContext failOp(
                            opId = opId,
                            stage = "source_verify",
                            code = "source_changed",
                            error = "原文件大小已变化，请刷新预览后重新导出",
                        )
                    }

                    // 探测前 5 字节判断是否为已有 PDF
                    val buffered = BufferedInputStream(source.openStream(), 8192)
                    buffered.use { bis ->
                        bis.mark(8)
                        val header = ByteArray(5)
                        val n = bis.read(header)
                        bis.reset()
                        val isRawPdf = source.displayName.lowercase().endsWith(".pdf") ||
                            (n == 5 && String(header, Charsets.US_ASCII) == "%PDF-")

                        if (isRawPdf) {
                            val stats = streamCopyWithSha256(bis, dst)
                            if (stats.bytes <= 0L) {
                                dst.delete()
                                return@withContext failOp(
                                    opId = opId,
                                    stage = "prepare",
                                    code = "empty_source",
                                    error = "原 PDF 文件为空",
                                )
                            }
                            val res = mapOf(
                                "ok" to true,
                                "status" to "prepared",
                                "mode" to "raw_pdf_copy",
                                "opId" to opId,
                                "tempPath" to dst.absolutePath,
                                "fileName" to fileName,
                                "mime" to "application/pdf",
                                "bytes" to stats.bytes,
                                "sha256" to stats.sha256,
                            )
                            persistOpState(opId, res)
                            return@withContext res
                        }

                        // 纯文本/代码/Markdown：流式逐行分页渲染
                        val renderResult = renderStreamToPdf(
                            reader = BufferedReader(InputStreamReader(bis, Charsets.UTF_8)),
                            dst = dst,
                            title = title.trim(),
                            opId = opId,
                            maxPages = pageLimit,
                        )
                        if (renderResult["ok"] == true) {
                            persistOpState(opId, renderResult)
                        } else {
                            dst.delete()
                        }
                        return@withContext renderResult
                    }
                } else {
                    // 兼容直接传 text 的调用路径（仅用 isBlank 判空，不对正文做 trim）
                    val body = rawText ?: ""
                    if (body.isBlank()) {
                        return@withContext failOp(
                            opId = opId,
                            stage = "prepare",
                            code = "empty_source",
                            error = "文档内容为空",
                        )
                    }
                    val renderResult = renderStreamToPdf(
                        reader = BufferedReader(java.io.StringReader(body)),
                        dst = dst,
                        title = title.trim(),
                        opId = opId,
                        maxPages = pageLimit,
                    )
                    if (renderResult["ok"] == true) {
                        persistOpState(opId, renderResult)
                    } else {
                        dst.delete()
                    }
                    return@withContext renderResult
                }
            } catch (e: DeviceFs.SourceAccessException) {
                dst.delete()
                failOp(opId = opId, stage = "source_open", code = e.code, error = e.message)
            } catch (_: Exception) {
                dst.delete()
                failOp(opId = opId, stage = "render", code = "pdf_render_failed", error = "生成 PDF 失败，请重试")
            } finally {
                cancelledOps.remove(opId)
            }
        }
    }

    /**
     * 逐行流式分页渲染到 A4 PDF：
     * - 保留前导空格/缩进与空行；
     * - 使用 `TextPaint.breakText` 逐行折行，避免整篇巨型 `StaticLayout` 导致 OOM；
     * - 不存在 80 页静默截断，达到 [maxPages] 时明确返回 `page_limit_exceeded`。
     */
    private fun renderStreamToPdf(
        reader: BufferedReader,
        dst: File,
        title: String,
        opId: String,
        maxPages: Int,
    ): Map<String, Any?> {
        val pageWidth = 595
        val pageHeight = 842
        val marginX = 44f
        val marginTop = 50f
        val marginBottom = 48f
        val usableWidth = pageWidth - marginX * 2
        val lineAdvance = 15.5f

        val titlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.BLACK
            textSize = 16f
            isFakeBoldText = true
        }
        val bodyPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.DKGRAY
            textSize = 10.5f
        }
        val footerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.GRAY
            textSize = 9f
        }

        val pdfDoc = PdfDocument()
        var currentPage: PdfDocument.Page? = null
        var pageNum = 0
        var y = marginTop
        var lineCount = 0
        var hasNonBlank = false

        fun startNewPage(): PdfDocument.Page {
            currentPage?.let { prev ->
                prev.canvas.drawText(
                    "- $pageNum -",
                    pageWidth / 2f - 14f,
                    pageHeight - 22f,
                    footerPaint,
                )
                pdfDoc.finishPage(prev)
                currentPage = null
            }
            pageNum++
            if (pageNum > maxPages) {
                throw PageLimitExceededException(maxPages)
            }
            val info = PdfDocument.PageInfo.Builder(pageWidth, pageHeight, pageNum).create()
            val p = pdfDoc.startPage(info)
            currentPage = p
            y = marginTop
            if (pageNum == 1 && title.isNotEmpty()) {
                p.canvas.drawText(title.take(60), marginX, y, titlePaint)
                y += 26f
            }
            return p
        }

        try {
            startNewPage()
            while (true) {
                if (cancelledOps.contains(opId)) {
                    throw ExportCancelledException()
                }
                val rawLine = reader.readLine() ?: break
                lineCount++
                if (!hasNonBlank && rawLine.isNotBlank()) hasNonBlank = true

                // 将 Tab 展开为 4 空格以保留缩进
                val expanded = rawLine.replace("\t", "    ")
                if (expanded.isEmpty()) {
                    if (y + lineAdvance > pageHeight - marginBottom) {
                        startNewPage()
                    }
                    y += lineAdvance
                    continue
                }

                var start = 0
                val len = expanded.length
                while (start < len) {
                    if (cancelledOps.contains(opId)) {
                        throw ExportCancelledException()
                    }
                    var count = bodyPaint.breakText(expanded, start, len, true, usableWidth, null)
                    if (count <= 0) count = 1
                    // 避免在 UTF-16 代理对中间切断 emoji
                    var end = start + count
                    if (end < len && Character.isHighSurrogate(expanded[end - 1])) {
                        end = (end - 1).coerceAtLeast(start + 1)
                    }
                    if (y + lineAdvance > pageHeight - marginBottom) {
                        startNewPage()
                    }
                    val page = currentPage ?: startNewPage()
                    page.canvas.drawText(expanded, start, end, marginX, y + 10.5f, bodyPaint)
                    y += lineAdvance
                    start = end
                }
            }

            if (lineCount == 0 || !hasNonBlank) {
                return failOp(
                    opId = opId,
                    stage = "render",
                    code = "empty_source",
                    error = "文档内容为空",
                )
            }

            currentPage?.let { last ->
                last.canvas.drawText(
                    "- $pageNum -",
                    pageWidth / 2f - 14f,
                    pageHeight - 22f,
                    footerPaint,
                )
                pdfDoc.finishPage(last)
                currentPage = null
            }

            FileOutputStream(dst).use { out ->
                pdfDoc.writeTo(out)
                out.flush()
            }
        } catch (_: ExportCancelledException) {
            return failOp(
                opId = opId,
                stage = "render",
                code = "cancelled",
                error = "已取消生成 PDF",
                status = "cancelled",
            )
        } catch (e: PageLimitExceededException) {
            return mapOf(
                "ok" to false,
                "status" to "failed",
                "code" to "page_limit_exceeded",
                "stage" to "render",
                "opId" to opId,
                "pageLimit" to e.limit,
                "lineCount" to lineCount,
                "error" to "文档超过单次导出上限（${e.limit} 页），请拆分后导出",
            )
        } finally {
            try {
                currentPage?.let { pdfDoc.finishPage(it) }
            } catch (_: Exception) {}
            try {
                pdfDoc.close()
            } catch (_: Exception) {}
        }

        if (!dst.exists() || dst.length() <= 0L) {
            return failOp(
                opId = opId,
                stage = "verify",
                code = "empty_output",
                error = "PDF 生成结果为空",
            )
        }
        val sha256 = sha256OfFile(dst)
        return mapOf(
            "ok" to true,
            "status" to "prepared",
            "mode" to "text_rendered",
            "opId" to opId,
            "tempPath" to dst.absolutePath,
            "fileName" to dst.name,
            "mime" to "application/pdf",
            "pageCount" to pageNum,
            "lineCount" to lineCount,
            "bytes" to dst.length(),
            "sha256" to sha256,
        )
    }

    // ================================================================ F02 独立另存（ACTION_CREATE_DOCUMENT）

    /**
     * 拉起系统保存选择器（`ACTION_CREATE_DOCUMENT`），将已准备好的临时文件写入用户指定位置。
     * 同一时刻只允许打开一个选择器。
     */
    fun launchSavePicker(
        activity: Activity,
        operationId: String,
        onComplete: (Map<String, Any?>) -> Unit,
    ) {
        val opId = operationId.trim()
        val state = readOpState(opId)
        val tempPath = state?.get("tempPath")?.toString()?.trim().orEmpty()
        val fileName = state?.get("fileName")?.toString()?.trim().orEmpty().ifEmpty { "document.pdf" }
        val mime = state?.get("mime")?.toString()?.trim().orEmpty().ifEmpty { "application/pdf" }
        val tempFile = File(tempPath)
        if (tempPath.isEmpty() || !tempFile.exists() || !tempFile.isFile) {
            onComplete(
                failOp(
                    opId = opId,
                    stage = "save_prepare",
                    code = "temp_missing",
                    error = "待保存的临时文件不存在，请重新生成",
                ),
            )
            return
        }
        // 若上一次选择器已经历过 onPause 且当前 Activity 已重获前台焦点，说明旧选择器已关闭，先自动释放旧锁
        if (pickerInFlight.get() && hostPausedSinceLaunch && activity.hasWindowFocus()) {
            settleStalePickerAsCancelled()
        }
        if (!pickerInFlight.compareAndSet(false, true)) {
            onComplete(
                mapOf(
                    "ok" to false,
                    "status" to "busy",
                    "code" to "picker_busy",
                    "stage" to "save_picker",
                    "opId" to opId,
                    "error" to "保存窗口已打开，请先完成当前保存",
                ),
            )
            return
        }

        hostPausedSinceLaunch = false
        pendingSaveOpId = opId
        pendingSaveCallback = onComplete
        prefs.edit().putString(KEY_ACTIVE_SAVE_OP, opId).apply()

        try {
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, fileName)
            }
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, SAVE_DOCUMENT_REQUEST_CODE)
        } catch (_: ActivityNotFoundException) {
            pickerInFlight.set(false)
            pendingSaveOpId = null
            pendingSaveCallback = null
            prefs.edit().remove(KEY_ACTIVE_SAVE_OP).apply()
            onComplete(
                failOp(
                    opId = opId,
                    stage = "save_picker",
                    code = "no_document_picker",
                    error = "设备不支持系统保存选择器",
                ),
            )
        } catch (_: Exception) {
            pickerInFlight.set(false)
            pendingSaveOpId = null
            pendingSaveCallback = null
            prefs.edit().remove(KEY_ACTIVE_SAVE_OP).apply()
            onComplete(
                failOp(
                    opId = opId,
                    stage = "save_picker",
                    code = "picker_launch_failed",
                    error = "无法打开系统保存位置选择器",
                ),
            )
        }
    }

    /** 处理 `MainActivity.onActivityResult` 返回的 `ACTION_CREATE_DOCUMENT` 结果。 */
    fun onSavePickerResult(resultCode: Int, data: Intent?) {
        val opId = pendingSaveOpId ?: prefs.getString(KEY_ACTIVE_SAVE_OP, null)
        val callback = pendingSaveCallback
        pendingSaveOpId = null
        pendingSaveCallback = null
        hostPausedSinceLaunch = false
        pickerInFlight.set(false)
        prefs.edit().remove(KEY_ACTIVE_SAVE_OP).apply()

        if (opId.isNullOrBlank()) {
            callback?.invoke(
                mapOf(
                    "ok" to false,
                    "status" to "failed",
                    "code" to "missing_operation",
                    "error" to "未找到对应的保存操作",
                ),
            )
            return
        }

        val targetUri = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (targetUri == null) {
            val cancelled = mapOf(
                "ok" to false,
                "status" to "cancelled",
                "code" to "cancelled",
                "stage" to "save_picker",
                "opId" to opId,
                "error" to "已取消保存",
            )
            persistOpState(opId, cancelled, merge = true)
            prefs.edit().putString(KEY_LAST_RESULT_OP, opId).apply()
            callback?.invoke(cancelled)
            return
        }

        // 在进程级协程写入目标 URI，避免 Activity 旋转/重建打断写入
        processScope.launch {
            val outcome = withContext(Dispatchers.IO) {
                writeTempToTargetUri(opId, targetUri)
            }
            persistOpState(opId, outcome, merge = true)
            prefs.edit().putString(KEY_LAST_RESULT_OP, opId).apply()
            callback?.invoke(outcome)
        }
    }

    private fun writeTempToTargetUri(opId: String, targetUri: Uri): Map<String, Any?> {
        val state = readOpState(opId)
        val tempPath = state?.get("tempPath")?.toString()?.trim().orEmpty()
        val tempFile = File(tempPath)
        if (tempPath.isEmpty() || !tempFile.exists() || !tempFile.isFile) {
            return failOp(
                opId = opId,
                stage = "save_write",
                code = "temp_missing",
                error = "临时 PDF 已失效，请重新生成后再保存",
            )
        }
        val expectedBytes = tempFile.length()
        var copied = 0L
        try {
            val out = context.contentResolver.openOutputStream(targetUri, "wt")
                ?: return failOp(
                    opId = opId,
                    stage = "save_write",
                    code = "target_unwritable",
                    error = "无法写入所选保存位置，请检查权限或更换目录",
                )
            out.use { os ->
                tempFile.inputStream().use { inp ->
                    val buf = ByteArray(8192)
                    while (true) {
                        val n = inp.read(buf)
                        if (n <= 0) break
                        os.write(buf, 0, n)
                        copied += n
                    }
                    os.flush()
                }
            }
        } catch (_: SecurityException) {
            return failOp(
                opId = opId,
                stage = "save_write",
                code = "permission_revoked",
                error = "保存位置授权已失效，原文件未受影响",
            )
        } catch (_: Exception) {
            // 写入中途异常（如云盘断流/低存储）：目标可能已创建但内容不完整，绝不报成功
            return mapOf(
                "ok" to false,
                "status" to "write_unknown",
                "code" to "stream_interrupted",
                "stage" to "save_write",
                "opId" to opId,
                "savedUri" to targetUri.toString(),
                "bytesWritten" to copied,
                "expectedBytes" to expectedBytes,
                "error" to "保存过程被中断，无法确认目标文件是否完整，原文件已保留",
            )
        }

        if (copied != expectedBytes) {
            return mapOf(
                "ok" to false,
                "status" to "write_unknown",
                "code" to "incomplete_write",
                "stage" to "save_write",
                "opId" to opId,
                "savedUri" to targetUri.toString(),
                "bytesWritten" to copied,
                "expectedBytes" to expectedBytes,
                "error" to "写入字节数不一致，无法确认目标文件是否完整，原文件已保留",
            )
        }

        val actualName = queryDisplayName(targetUri)
            ?: state?.get("fileName")?.toString()
            ?: tempFile.name
        return mapOf(
            "ok" to true,
            "status" to "saved",
            "opId" to opId,
            "savedUri" to targetUri.toString(),
            "savedName" to actualName,
            "tempPath" to tempFile.absolutePath,
            "bytes" to copied,
            "sha256" to (state?.get("sha256") ?: sha256OfFile(tempFile)),
        )
    }

    /** 分享已生成的临时 PDF（不再重复生成）。 */
    suspend fun sharePreparedFile(
        activity: Activity,
        operationId: String,
    ): Map<String, Any?> {
        val opId = operationId.trim()
        val state = readOpState(opId)
        val tempPath = state?.get("tempPath")?.toString()?.trim().orEmpty()
        val mime = state?.get("mime")?.toString()?.trim().orEmpty().ifEmpty { "application/pdf" }
        val file = File(tempPath)
        if (tempPath.isEmpty() || !file.exists() || !file.isFile) {
            return failOp(
                opId = opId,
                stage = "share_prepared",
                code = "temp_missing",
                error = "临时文件已失效，请重新生成",
            )
        }
        val uri = try {
            FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        } catch (_: IllegalArgumentException) {
            return failOp(
                opId = opId,
                stage = "uri_create",
                code = "uri_config_error",
                error = "共享目录配置异常，无法生成分享链接",
            )
        }
        val launched = withContext(Dispatchers.Main) {
            launchShareChooser(activity, uri, file.name, mime)
        }
        if (!launched.first) {
            return failOp(
                opId = opId,
                stage = "chooser",
                code = launched.second ?: "chooser_failed",
                error = launched.third ?: "无法打开系统分享面板",
            )
        }
        return mapOf(
            "ok" to true,
            "status" to "chooserOpened",
            "opId" to opId,
            "fileName" to file.name,
            "mime" to mime,
            "path" to file.absolutePath,
        )
    }

    /** 查询指定操作或最近一次持久化的导出/保存状态（Activity 重建恢复用）。 */
    fun queryExportState(operationId: String? = null): Map<String, Any?> {
        val opId = operationId?.trim().takeIf { !it.isNullOrEmpty() }
            ?: prefs.getString(KEY_LAST_RESULT_OP, null)
            ?: return mapOf("ok" to false, "status" to "not_found")
        val state = readOpState(opId)
            ?: return mapOf("ok" to false, "status" to "not_found", "opId" to opId)
        return state
    }

    // ================================================================ 内部工具

    private fun launchShareChooser(
        activity: Activity,
        uri: Uri,
        displayName: String,
        mime: String,
    ): Triple<Boolean, String?, String?> {
        return try {
            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri(displayName, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val resolveList = activity.packageManager.queryIntentActivities(shareIntent, 0)
            if (resolveList.isEmpty()) {
                return Triple(false, "no_receiver", "没有找到可接收该文件的应用")
            }
            val chooser = Intent.createChooser(shareIntent, displayName).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(chooser)
            Triple(true, null, null)
        } catch (_: ActivityNotFoundException) {
            Triple(false, "no_receiver", "没有找到可接收该文件的应用")
        } catch (_: Exception) {
            Triple(false, "chooser_failed", "无法打开系统分享面板")
        }
    }

    private fun createOpDir(opId: String): File {
        val base = File(context.cacheDir, SHARED_OUT_DIR).apply { mkdirs() }
        return File(base, "op_$opId").apply { mkdirs() }
    }

    private fun pruneExpiredOpDirs() {
        val base = File(context.cacheDir, SHARED_OUT_DIR)
        if (!base.isDirectory) return
        val cutoff = System.currentTimeMillis() - CLEANUP_TTL_MS
        base.listFiles()?.forEach { child ->
            if (child.isDirectory && child.name.startsWith("op_") && child.lastModified() < cutoff) {
                child.deleteRecursively()
            }
        }
    }

    private fun hasEnoughSpace(requiredBytes: Long): Boolean {
        return try {
            val stat = StatFs(context.cacheDir.absolutePath)
            stat.availableBytes >= requiredBytes
        } catch (_: Exception) {
            true
        }
    }

    private data class CopyStats(val bytes: Long, val sha256: String)

    private fun streamCopyWithSha256(inp: InputStream, dst: File): CopyStats {
        val digest = MessageDigest.getInstance("SHA-256")
        var total = 0L
        FileOutputStream(dst).use { out ->
            val buf = ByteArray(8192)
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                out.write(buf, 0, n)
                digest.update(buf, 0, n)
                total += n
            }
            out.flush()
        }
        return CopyStats(total, digest.digest().joinToString("") { "%02x".format(it) })
    }

    private fun sha256OfFile(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { inp ->
            val buf = ByteArray(8192)
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                digest.update(buf, 0, n)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            context.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0 && !c.isNull(idx)) c.getString(idx) else null
                } else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun persistOpState(
        opId: String,
        values: Map<String, Any?>,
        merge: Boolean = false,
    ) {
        val obj = if (merge) {
            val prev = prefs.getString("$OP_PREFIX$opId", null)
            try {
                if (prev != null) JSONObject(prev) else JSONObject()
            } catch (_: Exception) {
                JSONObject()
            }
        } else {
            JSONObject()
        }
        for ((k, v) in values) {
            obj.put(k, v)
        }
        prefs.edit().putString("$OP_PREFIX$opId", obj.toString()).apply()
    }

    private fun readOpState(opId: String): Map<String, Any?>? {
        val raw = prefs.getString("$OP_PREFIX$opId", null) ?: return null
        return try {
            val obj = JSONObject(raw)
            val map = mutableMapOf<String, Any?>()
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val v = obj.opt(k)
                map[k] = if (v == JSONObject.NULL) null else v
            }
            map
        } catch (_: Exception) {
            null
        }
    }

    private fun failOp(
        opId: String,
        stage: String,
        code: String,
        error: String,
        status: String = "failed",
    ): Map<String, Any?> = mapOf(
        "ok" to false,
        "status" to status,
        "code" to code,
        "stage" to stage,
        "opId" to opId,
        "error" to error,
    )

    private fun sanitizeOpId(raw: String?): String {
        val clean = raw?.trim()?.replace(Regex("""[^A-Za-z0-9_-]"""), "")
        return if (!clean.isNullOrEmpty()) clean.take(40) else UUID.randomUUID().toString().replace("-", "").take(16)
    }

    private fun sanitizePdfBaseName(raw: String): String {
        return raw.trim()
            .replace(Regex("""[\\/:*?"<>|\u0000-\u001F]+"""), "_")
            .removeSuffix(".pdf")
            .removeSuffix(".PDF")
            .trim('.')
            .ifEmpty { "document" }
    }

    private fun mimeFromName(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty()) return "*/*"
        return android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
    }

    private class ExportCancelledException : Exception()
    private class PageLimitExceededException(val limit: Int) : Exception()
}
