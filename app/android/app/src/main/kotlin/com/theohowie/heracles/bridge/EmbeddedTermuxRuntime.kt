/*
 * Copyright (C) 2026 The Heracles Authors
 *
 * SPDX-License-Identifier: GPL-3.0
 */

package com.theohowie.heracles.bridge

import android.content.Context
import android.os.Build
import android.system.Os
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.BufferedReader
import java.io.File
import java.io.FileOutputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit
import java.util.zip.ZipFile

/**
 * 沙箱 2.0 内嵌 Termux 运行时（基于 GitHub `termux/termux-packages` 官方 bootstrap + 内置 PRoot）。
 *
 * 工作原理：
 * 1. 从 `https://github.com/termux/termux-packages/releases/latest/download/bootstrap-<arch>.zip`
 *    下载对应 CPU 架构的官方 Termux bootstrap 压缩包到 App 私有目录 `sandbox/termux/`；
 * 2. 解包到 `sandbox/termux/usr`，解析 `SYMLINKS.txt` 重建符号链接并赋予二进制可执行权限；
 * 3. 执行命令时通过内置 `libproot.so` 将 `sandbox/termux/usr` bind-mount 到
 *    `/data/data/com.termux/files/usr`、`sandbox/termux/home` bind-mount 到
 *    `/data/data/com.termux/files/home`，使官方 Termux 二进制与 `pkg` / `apt`
 *    无需安装外部 Termux App 即可在 Heracles 进程内直接运行。
 */
class EmbeddedTermuxRuntime(
    private val context: Context,
    private val baseDir: File,
) {
    private val termuxRoot: File = File(baseDir, "termux")
    val usrDir: File = File(termuxRoot, "usr")
    val homeDir: File = File(termuxRoot, "home")
    private val tmpDir: File = File(termuxRoot, "tmp")
    private val readyMarker: File = File(termuxRoot, ".termux-bootstrap-ready")

    private val prootBinary: File
        get() = File(context.applicationInfo.nativeLibraryDir, "libproot.so")

    private val loaderBinary: File
        get() = File(context.applicationInfo.nativeLibraryDir, "libproot-loader.so")

    /** 检测当前设备对应的 Termux bootstrap 架构名。 */
    fun detectTermuxArch(): String {
        val abis = Build.SUPPORTED_ABIS ?: emptyArray()
        for (abi in abis) {
            when (abi.lowercase()) {
                "arm64-v8a" -> return "aarch64"
                "armeabi-v7a" -> return "arm"
                "x86_64" -> return "x86_64"
                "x86" -> return "i686"
            }
        }
        return "aarch64"
    }

    /** 官方 GitHub `termux/termux-packages` 最新 bootstrap 下载地址。 */
    fun bootstrapUrl(): String =
        "https://github.com/termux/termux-packages/releases/latest/download/bootstrap-${detectTermuxArch()}.zip"

    /** 内嵌 Termux 是否已完整安装并可执行。 */
    fun isInstalled(): Boolean {
        if (!readyMarker.isFile) return false
        val sh = File(usrDir, "bin/sh")
        val bash = File(usrDir, "bin/bash")
        return sh.exists() || bash.exists()
    }

    /** 返回面向用户的一行摘要。 */
    fun summary(): String {
        if (!isInstalled()) return "未安装"
        val arch = detectTermuxArch()
        val hasPkg = File(usrDir, "bin/pkg").exists()
        val hasApt = File(usrDir, "bin/apt").exists()
        val tools = buildList {
            if (hasPkg) add("pkg")
            if (hasApt) add("apt")
        }.joinToString("/")
        return if (tools.isNotEmpty()) {
            "Termux ($arch · $tools)"
        } else {
            "Termux ($arch)"
        }
    }

    /**
     * 下载并激活内嵌 Termux bootstrap。
     * 已安装时幂等直接返回成功。
     */
    fun activate(
        onProgress: (done: Long, total: Long, stage: String) -> Unit,
    ): ActivateResult {
        if (isInstalled()) {
            return ActivateResult(ok = true, summary = summary())
        }
        termuxRoot.mkdirs()
        homeDir.mkdirs()
        tmpDir.mkdirs()

        val zipFile = File(termuxRoot, "bootstrap-${detectTermuxArch()}.zip")
        val partFile = File(termuxRoot, "bootstrap-${detectTermuxArch()}.zip.part")

        try {
            // 1. 下载官方 Termux bootstrap（若本地没有有效缓存）
            if (!zipFile.isFile || zipFile.length() < 1024 * 1024L) {
                onProgress(0L, -1L, "下载 Termux (${detectTermuxArch()})")
                downloadWithRedirects(bootstrapUrl(), partFile) { done, total ->
                    onProgress(done, total, "下载 Termux")
                }
                if (zipFile.exists()) zipFile.delete()
                if (!partFile.renameTo(zipFile)) {
                    partFile.copyTo(zipFile, overwrite = true)
                    partFile.delete()
                }
            }

            // 2. 解包 bootstrap 到 usr/
            onProgress(0L, -1L, "解压 Termux 环境")
            if (usrDir.exists()) usrDir.deleteRecursively()
            usrDir.mkdirs()
            val symlinks = extractBootstrapZip(zipFile, usrDir)

            // 3. 根据 SYMLINKS.txt 重建软链接
            onProgress(0L, -1L, "配置 Termux 链接")
            applySymlinks(symlinks, usrDir)

            // 4. 赋予 bin / libexec / apt methods 可执行权限
            markExecutables(File(usrDir, "bin"))
            markExecutables(File(usrDir, "libexec"))
            markExecutables(File(usrDir, "lib/apt/methods"))
            File(usrDir, "tmp").mkdirs()

            readyMarker.writeText("arch=${detectTermuxArch()}\n")
            // 清理 zip 省空间
            runCatching { zipFile.delete() }
            onProgress(1L, 1L, "Termux 已就绪")
            return ActivateResult(ok = true, summary = summary())
        } catch (e: Throwable) {
            runCatching { partFile.delete() }
            return ActivateResult(
                ok = false,
                summary = "未安装",
                error = "Termux 激活失败：${e.message ?: e.javaClass.simpleName}",
            )
        }
    }

    /** 清理内嵌 Termux 目录（随沙箱重置一并调用）。 */
    fun reset() {
        runCatching { termuxRoot.deleteRecursively() }
    }

    /**
     * 在内嵌 Termux 环境中流式执行命令（通过内置 PRoot 虚拟绑定 `/data/data/com.termux/files/usr`）。
     */
    fun executeStreaming(
        command: String,
        workdir: String,
        timeoutMs: Long,
        onOutput: (stream: Int, chunk: String) -> Unit,
    ): ExecOutcome {
        if (!isInstalled()) {
            return ExecOutcome(
                exitCode = -1,
                stdout = "",
                stderr = "内嵌 Termux 尚未激活，请先在「设置 → 沙箱 2.0」中激活沙箱。",
                durationMs = 0L,
                timedOut = false,
            )
        }
        val proot = prootBinary
        if (!proot.isFile) {
            return ExecOutcome(
                exitCode = -1,
                stdout = "",
                stderr = "内置 PRoot 不可用（缺少 libproot.so）",
                durationMs = 0L,
                timedOut = false,
            )
        }

        homeDir.mkdirs()
        tmpDir.mkdirs()
        File(usrDir, "tmp").mkdirs()

        val effectiveWorkdir = workdir.trim().ifEmpty { TERMUX_HOME }
        val shellBin = if (File(usrDir, "bin/bash").exists()) {
            "$TERMUX_PREFIX/bin/bash"
        } else {
            "$TERMUX_PREFIX/bin/sh"
        }

        val cmdArgs = mutableListOf(
            proot.absolutePath,
            "--link2symlink",
            "-0",
            "-b", "${usrDir.absolutePath}:$TERMUX_PREFIX",
            "-b", "${homeDir.absolutePath}:$TERMUX_HOME",
            "-b", "/dev",
            "-b", "/proc",
            "-b", "/system",
            "-w", effectiveWorkdir,
            shellBin,
            "-lc",
            command,
        )

        val pb = ProcessBuilder(cmdArgs)
        val env = pb.environment()
        env["PREFIX"] = TERMUX_PREFIX
        env["HOME"] = TERMUX_HOME
        env["TMPDIR"] = "$TERMUX_PREFIX/tmp"
        env["PATH"] = "$TERMUX_PREFIX/bin:/system/bin:/system/xbin"
        env["LD_LIBRARY_PATH"] = "$TERMUX_PREFIX/lib"
        env["TERM"] = "xterm-256color"
        env["LANG"] = "en_US.UTF-8"
        env["PROOT_TMP_DIR"] = tmpDir.absolutePath
        if (loaderBinary.isFile) {
            env["PROOT_LOADER"] = loaderBinary.absolutePath
        }

        val startedAt = System.currentTimeMillis()
        val proc = pb.start()
        val stdoutBuf = StringBuilder()
        val stderrBuf = StringBuilder()

        val outThread = Thread {
            BufferedReader(InputStreamReader(proc.inputStream, Charsets.UTF_8)).use { reader ->
                val buf = CharArray(2048)
                while (true) {
                    val n = reader.read(buf)
                    if (n < 0) break
                    val chunk = String(buf, 0, n)
                    synchronized(stdoutBuf) { stdoutBuf.append(chunk) }
                    onOutput(1, chunk)
                }
            }
        }
        val errThread = Thread {
            BufferedReader(InputStreamReader(proc.errorStream, Charsets.UTF_8)).use { reader ->
                val buf = CharArray(2048)
                while (true) {
                    val n = reader.read(buf)
                    if (n < 0) break
                    val chunk = String(buf, 0, n)
                    synchronized(stderrBuf) { stderrBuf.append(chunk) }
                    onOutput(2, chunk)
                }
            }
        }
        outThread.start()
        errThread.start()

        val finished = proc.waitFor(timeoutMs.coerceAtLeast(1000L), TimeUnit.MILLISECONDS)
        if (!finished) {
            proc.destroyForcibly()
        }
        outThread.join(2000L)
        errThread.join(2000L)

        val duration = System.currentTimeMillis() - startedAt
        val exitCode = if (finished) proc.exitValue() else 124
        return ExecOutcome(
            exitCode = exitCode,
            stdout = stdoutBuf.toString(),
            stderr = if (finished) stderrBuf.toString() else "${stderrBuf}\n命令执行超时（${timeoutMs}ms）",
            durationMs = duration,
            timedOut = !finished,
        )
    }

    private fun downloadWithRedirects(
        startUrl: String,
        target: File,
        onProgress: (done: Long, total: Long) -> Unit,
    ) {
        var currentUrl = startUrl
        var redirects = 0
        while (redirects < 8) {
            val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = false
                connectTimeout = 20_000
                readTimeout = 60_000
                setRequestProperty("User-Agent", "Heracles-Sandbox/2.0")
            }
            try {
                val code = conn.responseCode
                if (code in 300..399) {
                    val loc = conn.getHeaderField("Location")
                        ?: error("重定向缺少 Location 头（HTTP $code）")
                    currentUrl = URL(URL(currentUrl), loc).toString()
                    redirects++
                    continue
                }
                if (code !in 200..299) {
                    error("下载 Termux bootstrap 失败：HTTP $code")
                }
                val total = conn.contentLengthLong
                var done = 0L
                var lastReport = 0L
                BufferedInputStream(conn.inputStream).use { input ->
                    BufferedOutputStream(FileOutputStream(target)).use { output ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            done += read
                            val now = System.currentTimeMillis()
                            if (now - lastReport >= 250L) {
                                lastReport = now
                                onProgress(done, total)
                            }
                        }
                    }
                }
                onProgress(done, total)
                return
            } finally {
                conn.disconnect()
            }
        }
        error("下载重定向次数过多")
    }

    private fun extractBootstrapZip(zipFile: File, destDir: File): List<Pair<String, String>> {
        val symlinks = mutableListOf<Pair<String, String>>()
        val canonicalDest = destDir.canonicalPath
        ZipFile(zipFile).use { zip ->
            val entries = zip.entries()
            while (entries.hasMoreElements()) {
                val entry = entries.nextElement()
                val name = entry.name
                if (name == "SYMLINKS.txt") {
                    zip.getInputStream(entry).bufferedReader(Charsets.UTF_8).forEachLine { line ->
                        val parts = line.split("←")
                        if (parts.size == 2) {
                            symlinks.add(parts[0].trim() to parts[1].trim())
                        }
                    }
                    continue
                }
                val outFile = File(destDir, name)
                val canonicalOut = outFile.canonicalPath
                if (!canonicalOut.startsWith(canonicalDest)) {
                    error("检测到非法压缩路径：$name")
                }
                if (entry.isDirectory) {
                    outFile.mkdirs()
                } else {
                    outFile.parentFile?.mkdirs()
                    zip.getInputStream(entry).use { input ->
                        FileOutputStream(outFile).use { output ->
                            input.copyTo(output)
                        }
                    }
                }
            }
        }
        return symlinks
    }

    private fun applySymlinks(symlinks: List<Pair<String, String>>, destDir: File) {
        val canonicalDest = destDir.canonicalPath
        for ((target, linkRel) in symlinks) {
            if (target.isEmpty() || linkRel.isEmpty()) continue
            val linkFile = File(destDir, linkRel)
            val parentCanonical = linkFile.parentFile?.canonicalPath ?: continue
            if (!parentCanonical.startsWith(canonicalDest)) continue
            linkFile.parentFile?.mkdirs()
            if (linkFile.exists()) linkFile.delete()
            runCatching {
                Os.symlink(target, linkFile.absolutePath)
            }
        }
    }

    private fun markExecutables(dir: File) {
        if (!dir.isDirectory) return
        dir.listFiles()?.forEach { f ->
            if (f.isFile) {
                runCatching { f.setExecutable(true, false) }
            }
        }
    }

    data class ActivateResult(
        val ok: Boolean,
        val summary: String,
        val error: String? = null,
    )

    data class ExecOutcome(
        val exitCode: Int,
        val stdout: String,
        val stderr: String,
        val durationMs: Long,
        val timedOut: Boolean,
    )

    companion object {
        const val TERMUX_PREFIX = "/data/data/com.termux/files/usr"
        const val TERMUX_HOME = "/data/data/com.termux/files/home"
    }
}
