package com.heracles.sandbox.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlinx.coroutines.runBlocking

/**
 * **沙箱环境管理测试（V0.4 T0-3）**。
 *
 * 覆盖：profile 只实现 L1 / 网络策略风险标记 / 配方完整性 / 项目识别 / 体积预览。
 */
class SandboxEnvManagerTest {

    // ---- 1. 隔离等级：只实现 process(L1)，container/vm 明确未实现 ----
    @Test
    fun `container and vm are explicitly unimplemented`() {
        val c = SandboxProfile(isolationTier = IsolationTier.CONTAINER)
        assertFalse("container 不许假装已实现", c.implemented)
        assertNotNull(c.unimplementedNote)
        val v = SandboxProfile(isolationTier = IsolationTier.VM)
        assertFalse(v.implemented)
        val p = SandboxProfile()
        assertTrue("process(L1) 是当前唯一实现", p.implemented)
        assertNull(p.unimplementedNote)
    }

    @Test
    fun `tier parse unknown falls back to process`() {
        assertEquals(IsolationTier.PROCESS, IsolationTier.parse("process"))
        assertEquals(IsolationTier.CONTAINER, IsolationTier.parse("container"))
        assertEquals(IsolationTier.PROCESS, IsolationTier.parse("garbage"))
        assertEquals(IsolationTier.PROCESS, IsolationTier.parse(null))
    }

    // ---- 2. 网络策略：默认白名单 / 自由出网=显式+风险标记 / 策略级说明 ----
    @Test
    fun `default network policy is whitelist only and low risk`() {
        val n = NetworkPolicy()
        assertTrue(n.whitelistOnly)
        assertFalse(n.allowAllOutbound)
        assertEquals("low", n.riskLevel)
        assertTrue("UI 必须能看到策略级说明", n.riskNote.contains("策略级"))
        assertTrue("文案必须点明非硬隔离", n.riskNote.contains("非硬隔离"))
    }

    @Test
    fun `allow all outbound is explicit and marked high risk`() {
        val n = NetworkPolicy(allowAllOutbound = true)
        assertEquals("high", n.riskLevel)
        assertTrue(n.riskNote.contains("自由出网"))
        assertTrue("不许宣称硬隔离", n.riskNote.contains("非硬隔离"))
    }

    @Test
    fun `effective hosts include defaults plus extras deduped`() {
        val n = NetworkPolicy(extraHosts = listOf(" Registry.MyCorp.COM ", "registry.npmjs.org"))
        val hosts = n.effectiveHosts()
        assertTrue(hosts.contains("registry.npmjs.org"))
        assertTrue(hosts.contains("registry.mycorp.com"))
        assertEquals(hosts.size.toLong(), hosts.distinct().size.toLong())
    }

    // ---- 3. 配方：Node/Python/Deno/Bun/Go 齐全 + 未知不猜 ----
    @Test
    fun `recipes cover five runtimes with verify commands`() {
        val names = SandboxEnvManager.RECIPES.map { it.name }.toSet()
        assertEquals(setOf("node", "python3", "deno", "bun", "go"), names)
        for (r in SandboxEnvManager.RECIPES) {
            assertTrue("${r.name} 缺安装命令", r.installCommands.isNotEmpty())
            assertTrue("${r.name} 缺校验命令", r.verifyCommand.isNotEmpty())
            assertTrue("${r.name} 缺体积估算", r.approxBytes > 0)
            assertTrue(r.source.isNotEmpty())
        }
    }

    @Test
    fun `unknown recipe returns null instead of guessing`() {
        assertNull(SandboxEnvManager.recipe("ruby"))
        assertNull(SandboxEnvManager.installPreview("ruby"))
        assertNotNull(SandboxEnvManager.recipe("  Node "))
    }

    // ---- 4. 项目识别 ----
    @Test
    fun `detectProject maps manifests to envs`() {
        assertEquals(listOf("node"), SandboxEnvManager.detectProject(listOf("package.json")))
        assertEquals(listOf("python3"), SandboxEnvManager.detectProject(listOf("pyproject.toml")))
        assertEquals(listOf("go"), SandboxEnvManager.detectProject(listOf("go.mod")))
        assertEquals(listOf("deno"), SandboxEnvManager.detectProject(listOf("deno.json")))
        // Flutter 先于 Android（pubspec + gradle 同时存在）
        assertEquals(listOf("flutter"), SandboxEnvManager.detectProject(listOf("pubspec.yaml", "build.gradle")))
        assertEquals(listOf("android"), SandboxEnvManager.detectProject(listOf("build.gradle")))
        // 路径输入取 basename
        assertEquals(listOf("node"), SandboxEnvManager.detectProject(listOf("app/package.json")))
        // 认不出 ⇒ 空（不猜）
        assertTrue(SandboxEnvManager.detectProject(listOf("README.md")).isEmpty())
    }

    // ---- 5. 安装预览 ----
    @Test
    fun `installPreview exposes source and size before install`() {
        val p = requireNotNull(SandboxEnvManager.installPreview("node"))
        assertEquals("node", p["name"])
        assertTrue((p["approxBytes"] as Long) > 0)
        assertTrue((p["installCommands"] as List<*>).isNotEmpty())
    }

    @Test
    fun `install prepares network before install and verifies version`() = runBlocking {
        val commands = mutableListOf<String>()
        val result = SandboxEnvManager.installEnv("node", exec = { command, _ ->
            commands += command
            when {
                command == SandboxNetwork.PREPARE_NETWORK -> "wrote\n---\nnameserver 223.5.5.5"
                command == "apk add nodejs npm" -> "installed"
                command == "node --version" -> "v22.1.0"
                else -> error("unexpected command: $command")
            }
        })

        assertEquals(SandboxNetwork.PREPARE_NETWORK, commands.first())
        assertEquals(listOf(SandboxNetwork.PREPARE_NETWORK, "apk add nodejs npm", "node --version"), commands)
        assertEquals(true, result["ok"])
        assertEquals("wrote", result["networkPrep"])
        assertEquals("v22.1.0", result["verifiedVersion"])
    }

    @Test
    fun `install stops on DNS error and reports actionable network failure`() = runBlocking {
        val commands = mutableListOf<String>()
        val result = SandboxEnvManager.installEnv("node", exec = { command, _ ->
            commands += command
            if (command == SandboxNetwork.PREPARE_NETWORK) {
                "temporary error (try again later)"
            } else {
                error("install must not continue after DNS failure")
            }
        })

        assertEquals(listOf(SandboxNetwork.PREPARE_NETWORK), commands)
        assertEquals(false, result["ok"])
        assertTrue((result["error"] as String).contains("沙箱无法联网"))
        assertTrue((result["error"] as String).contains("只能走内网 DNS"))
    }

    @Test
    fun `unknown install environment does not prepare network or guess`() = runBlocking {
        val commands = mutableListOf<String>()
        val result = SandboxEnvManager.installEnv("ruby", exec = { command, _ ->
            commands += command
            error("unknown environment must not execute")
        })

        assertTrue(commands.isEmpty())
        assertEquals(false, result["ok"])
        assertTrue((result["error"] as String).contains("未知环境（不猜）"))
    }

    // ---- 6. 已安装环境**真实探测**（2026-12-03，用户报识别异常）----
    //
    // 背景：旧实现只认 App 登记表 ⇒ agent 在沙箱里 `apk add nodejs` 装好后
    // UI 仍显示「未安装」（真机复现）。这里钉住探测输出的解析规则：
    // · 看到什么报什么（agent 装的也算）；
    // · **没看到哨兵 = 输出不完整 ⇒ null**（调用方退回登记表，不能当成"都没装"）。

    @Test
    fun `probe parses agent-installed environments from real filesystem`() {
        val out = """
            env:node
            env:python3
            env:__probe_done__
        """.trimIndent()
        assertEquals(listOf("node", "python3"), SandboxEnvManager.parseProbeOutput(out))
    }

    @Test
    fun `probe reports empty list only when sentinel is present`() {
        assertEquals(
            emptyList<String>(),
            SandboxEnvManager.parseProbeOutput("env:__probe_done__"),
        )
    }

    @Test
    fun `probe without sentinel is inconclusive (null, fall back to registry)`() {
        assertNull(
            "输出被截断/命令没跑完时不许断言'都没装'",
            SandboxEnvManager.parseProbeOutput("env:node"),
        )
    }

    @Test
    fun `probe ignores unknown names and keeps recipe order`() {
        val out = "env:go\nenv:ruby\nenv:node\nenv:__probe_done__"
        assertEquals(listOf("node", "go"), SandboxEnvManager.parseProbeOutput(out))
    }
}
