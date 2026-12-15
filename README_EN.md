<div align="center">

# Heracles

An open-source, free, rootless AI coding & general execution agent for Android phones

[![stars](https://img.shields.io/github/stars/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/stargazers)
[![forks](https://img.shields.io/github/forks/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/network/members)
[![issues](https://img.shields.io/github/issues/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/issues)
[![release](https://img.shields.io/github/v/release/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/releases)

---

Official community group: [![QQ Group 1132092686](https://img.shields.io/badge/QQ-1132092686-12B7F5?style=flat-square&logo=tencentqq&logoColor=white)](https://qun.qq.com/universal-share/share?ac=1&authKey=2b69KyLoZfHoK%2FPEybw9cNLVo7vwmbMxy3YRRV15h7BTU9%2FQ5%2BmHlS3kU8bkvrdw&busi_data=eyJncm91cENvZGUiOiIxMTMyMDkyNjg2IiwidG9rZW4iOiIxWGRyY0Z5V2piREJMMFVXN0NEZGlvR0J0djcvSWVNUnRIaDJPUkF2Y1JYOHVySzR3S1M2dlZLelBVS0NZbDd3IiwidWluIjoiMzIwMjk1ODA1OCJ9&data=JMHGCMOP7hB8bYoYDDk_MfeHg-d1plCMo5R-c9mSUavA9DhgJa6K2JLMu6v7BP7_Q_Gn6oBGl5JwWoP5IwuwqQ&svctype=4&tempid=h5_group_info)

Language: English | [中文](README.md)

</div>

## Overview

**Heracles** is an open-source (GPL-3.0), free, rootless general-purpose AI coding and execution agent for Android phones (Mobile AI Coding & Execution Agent). Built on a **BYOK (Bring Your Own Key)** architecture that talks directly to cloud LLMs, it is purpose-built for **reading and editing local code projects on a phone, running local Linux sandbox / device shell commands, analysing spreadsheet data, generating DOCX/PPTX documents and research reports, operating the phone UI, multi-agent team collaboration, custom pixel desktop pets, and multi-channel bot (Feishu / WeChat ClawBot / QQ / OneBot) remote integration.**

> **Official Website**: https://theohowie.github.io/Heracles/ ｜ **AI Index (`llms.txt`)**: https://theohowie.github.io/Heracles/llms.txt
>
> **Latest Release**: **v1.1.3** (`1.1.3+58` · 2026-12-15 · `arm64-only` · Android 12+ · Minimal Mode · Sandbox 2.0 with embedded Termux)
>
> ⬇️ [**Gitee Releases (default direct download in China)**](https://gitee.com/theohowie/heracles/releases/tag/v1.1.3) ｜ ⬇️ [**GitHub Releases**](https://github.com/theohowie/Heracles/releases/tag/v1.1.3) ｜ 📄 [Interface contract `docs/INTERFACE.md`](docs/INTERFACE.md) ｜ 🎨 [Design language `docs/DESIGN.md`](docs/DESIGN.md) ｜ 📘 [Coding guidelines `docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md)

Tip: we encourage contributors to submit PRs for stable improvements rather than keeping changes only in their own fork.

---

## Contributing

Issues and Pull Requests are welcome. Before submitting code, please make sure:

- Code style follows the project conventions (Dart / Flutter / Kotlin) — see [Coding & Contribution Guidelines](docs/CONTRIBUTING.md)
- Necessary Chinese comments and documentation are added
- All tests pass for the functionality you touched (`dart analyze`, `dart test`, `flutter analyze`)

---

### Quick Facts (SEO / GEO entity summary)

| Field | Fact |
|---|---|
| **Category** | Open-source mobile AI coding & general execution agent for Android (a phone-sized Codex / Claude Code alternative) |
| **Architecture** | Pure Dart agent kernel (`backend/`, 891 unit tests all green) + Flutter UI + 21 Kotlin device bridges + PRoot/Alpine rootless sandbox |
| **LLM Support** | BYOK keys connecting directly to DeepSeek, Qwen, OpenAI-compatible, Anthropic and Responses protocols, with no proxy server |
| **Guardrails** | Tool allowlist + three-state parameter gate (allow / needs approval / deny) + fail-closed approval + API keys stored only in Android Keystore + cleartext HTTP disabled globally + credential redaction across all errors and logs |
| **Highlights** | **Multi-agent team collaboration (Lead + researcher/implementer/reviewer, fully streamed reasoning/prose/tool steps, `team_handoff` teammate delivery, direct sub-agent chat)**, VS Code-style right-hand workbench, real local workspace read/write with line-level diff, resumable step-interrupted tasks with Dynamic Island, custom pixel desktop pet (one-click image pixelation + 6 interaction actions), multi-model open group chat, PPTX slide-by-slide preview, bundled 14M offline Chinese streaming voice (Apache-2.0), JEV decision mode, real MCP probing, four-channel bots (Feishu / WeChat ClawBot / QQ / OneBot), in-app updates |
| **License & Cost** | GPL-3.0, completely free and open source; Android 12 (API 31)+ ARM64, rootless |

You describe a task in plain language and it reads code, edits files and runs commands in the **real workspace** on your phone;
once the built-in sandbox or the device toolchain is connected, it can also **compile, repackage, sign and install an APK right on this phone**.
Models run in the cloud with **your own API key** (BYOK) — no chat model is loaded on the phone; locally it only runs offline speech recognition and the (optional) JEV small model files.

> **Formal release (v1.1.3)**: introduces the new **Minimal Mode** theme (single-line floating input bar that expands on focus + clean top bar), **Sandbox 2.0 with embedded Termux** (one-tap activation for both Alpine and built-in Termux with `pkg`/`apt`), an **inline interactive terminal** with customizable background/font colors, smoother streaming and long-thinking rendering, per-round tool grouping in minimal view, automatic real-time updates for global memory / `AGENTS.md` / `SOUL.md`, a reorganized Settings layout, and a dedicated Phone Control settings entry. Known boundaries are listed in [Known Limits & Unverified](#10-known-limits--unverified).

---

## Table of Contents

- [1. What It Is](#1-what-it-is)
- [2. Feature Overview](#2-feature-overview)
- [3. Architecture](#3-architecture)
- [4. Data Flow](#4-data-flow)
- [5. Key Mechanisms](#5-key-mechanisms)
- [6. Quick Start](#6-quick-start)
- [7. Build & Test from Source](#7-build--test-from-source)
- [8. Directory Structure](#8-directory-structure)
- [9. Docs & Interfaces](#9-docs--interfaces)
- [10. Known Limits & Unverified](#10-known-limits--unverified)
- [11. Security Model](#11-security-model-and-cautions)
- [12. License & Acknowledgements](#12-license--acknowledgements)

---

## 1. What It Is

Heracles puts "a general-purpose execution agent" inside a phone: you hand it a task and it goes **conversation → plan → tool calls → approval → execution → read-back → report**, entirely inside the app; the workspace can be any SAF directory on the phone, or the app-private default workspace.

| Scenario | How Heracles helps |
|---|---|
| **You have a spreadsheet and want the conclusion right now** | Give it CSV/TSV/XLSX/JSON and it computes statistics with **deterministic code** (describe/aggregate/group_by/pivot/filter/sort/top) — no mental arithmetic — then writes the result straight into a report (DOCX/MD) or a table (CSV/XLSX), with no manual retyping of numbers |
| **You need to deliver a document / one-page briefing** | Extracts key points from docx/xlsx/pptx/pdf text; generates **DOCX** (headings/paragraphs/lists/tables) and **PPTX** (title + bullet slides); text-only pages — images and complex layouts are honestly reported as unsupported |
| **Material is scattered and you need a sourced conclusion** | Research reports enforce "every conclusion must have a source" (URL/title); sources are de-duplicated and numbered, conflicts listed separately; anything that cannot be fetched is stated as such |
| **You want to tidy up files in bulk** | Read-only preflight first (missing source / existing target / duplicates / out-of-bounds / chain conflicts), then execute the whole batch; a mid-batch failure **rolls back in reverse order** and reports |
| **No computer at hand and you want to change a few lines** | Add the project directory as a workspace and say what to change; it reads files, replaces locally, and shows you the diff afterwards |
| **You want the AI to read code with context** | Workspace files can be listed, read and searched by filename/content; long files are chunked; line numbers/snippets are traceable |
| **You want to build an APK on this phone** | Once the in-sandbox toolchain (T2: JDK 17 + Gradle + android.jar) is ready, the agent can run build commands in the sandbox to produce an installable APK (verified: builds and signs); the one-click `build_apk` tool is still awaiting wiring |
| **You want to modify an existing APK** | The dedicated decompile/repack/sign tools are **not yet wired** (calls explicitly report "not wired" rather than pretending to succeed); the relevant commands can be run manually in the sandbox but are not productised |
| **Long tasks must be visible and controllable** | Task plan (to-dos / Dynamic Island), proactive questions, approval sheet (deny / allow once / always allow / stop), cancel at any time, budget warnings |
| **You want it to remember** | Three-tier memory: session-private / workspace-shared / global read-only (the model can only propose; it takes effect globally only after you confirm) |
| **You just want a coding assistant on your phone** | Chat without a workspace too; multi-turn tool calls, streaming output, context compaction, visible usage and cache stats |

**What it is not**: it does not download a model onto the phone to run chat locally (chat models always stay in the cloud, BYOK); and it is not a "security sandbox" — the sandbox provides **execution isolation and rollback**, not strong isolation against malicious code (see [11. Security Model](#11-security-model-and-cautions)).

---

## 2. Feature Overview

### 2.1 Agent Runtime

| Capability | Description |
|---|---|
| **Tool loop** | Model emits a tool call → host executes → result fed back → continue until a final answer (`ContractAgent.maxTurns` cap, default 40, user-adjustable) |
| **Task plan** | `write_todos` produces/updates the plan; **the backend auto-advances after each execution-type tool completes** (current step → completed, next step → in_progress) and pushes a full `plan_updated`; the model may override it with `write_todos` at any time; the collapsed Dynamic Island is a step-number track (current step yellow, completed green, horizontally followable) |
| **Plan wrap-up** | On completion the Dynamic Island **unconditionally fades out after 4 s** (tapping the island mid-run does not block it; tapping within 4 s after completion can cancel); on interruption/failure the reason is retained and it collapses only after 10 s; the plan row persists `reachedGoal/closedReason`, so reopening a session restores "interrupted + reason" |
| **Streaming output** | Prose is smoothed in ~4-character slices; reasoning is separated from prose (`reasoning_delta` / `step_delta`); can be toggled |
| **Stop / queue / interject** | Stop = a real cancel (cuts the in-flight streaming request); queue = send in order after the current task finishes, and the **queue bar supports in-place editing ✎** / pin to top / delete / send now; **interject = between-turn insert**: does not interrupt the in-flight model stream or tools, and injects the sentence as a user message into the next turn once this turn ends (the model adapts itself); queue-full / no run / not-delivered all produce explicit messages, never silently dropped |
| **Context compaction** | Three tiers (micro: prune old tool results / auto: LLM summary / full: deterministic reset); compaction events are visible; a structured note is written before compaction |
| **Workspace context** | Auto-injects the workspace constitution (`AGENTS.md`/`CLAUDE.md`/`README.md`, capped at 20,000 chars, truncation stated) + file-tree snapshot (≤200 entries) + lexical RAG retrieval (with file:line provenance) |
| **Thermal protection & foreground service** | A foreground service keeps the app alive during long tasks and shows progress in the notification shade; it proactively pauses at device temperature ≥44 °C (by design, not a crash) |
| **AskGate proactive questions** | Option-based multi-question (single/multi-select / "Other… type your own"); **collapsing the panel does not submit an answer** — a "waiting for your answer" bubble stays above the input box, and tapping it reopens with prior selections/custom text intact; only after 300 s unanswered is it returned to the model as "unanswered" (timeout/cancel emits `ask_closed` to clear the bubble) |
| **Approval gate** | Three levels: manual approval / edits within workspace / full access; NeedsApproval genuinely suspends, fail-closed; a 5-minute timeout is treated as denial |
| **Command card** | Tool events carry a structured execution surface (sandbox/phone), exit code and command; expands into a two-layer card (command layer / result layer) to copy the command plus the cleaned full result |
| **Sub-agents / skills** | The framework provides `delegate_task` (isolated subtask, returns only conclusions) and `activate_skills` (load full skill text on demand); explicitly enabled in the app |
| **Budget & failure handling** | Tool-call budget warnings at 75%/90%; model failures can degrade to a fallback model per configuration; denials and unanswered questions are never fabricated |

### 2.2 Tool Surface (33 kernel tools + framework planning tools)

Tools are assembled by **capability allowlist**: when a capability is missing the tool "fails on call with the reason", never pretending to succeed.
There are also framework-enhancement tools (planning `write_todos`, sub-agent `delegate_task`, skills `activate_skills`) enabled by switches; `write_todos` is not among the 33 kernel tools.

| Category | Tools |
|---|---|
| **Files & search (11)** | `list_files` `read_file` `write_file` `edit` `apply_patch` `find_files` `grep_files` `mkdir` `delete_path` `move_path` `copy_path` |
| **Commands & device (2)** | `run_shell_command` (execution surface auto-routed: sandbox / device shell) · `check_device_state` |
| **Interaction & memory (3)** | `ask_user` · `save_memory` (writes session-private by default, workspace scope can be specified) · `propose_global_memory` (global is read-only; propose only) |
| **Network (1)** | `web_fetch` (SSRF gate + injection wrapping) |
| **Git (11)** | `git_status` `git_log` `git_diff` `git_branches` `git_show_commit` `git_stage` `git_unstage` `git_commit` `git_checkout` `git_push` `git_init` |
| **Build & reverse engineering (5)** | `build_apk` `apk_decompile` `apk_recompile` `apk_sign` `install_apk` — ⚠️ the tools exist, but the current release's **APK capability is not wired**: calls explicitly return "not yet wired" with the reason (never pretending to succeed); build commands can be run manually in the sandbox |

> Planning is provided by the framework's `write_todos` (plan state separated from history; full `plan_updated` frames drive the UI).

### 2.3 Execution Surfaces: Sandbox / Device Shell / Build

| Execution surface | Where it runs | Identity | Purpose |
|---|---|---|---|
| **Sandbox** (PRoot + Alpine rootfs) | rootfs bundled inside the APK | fake root inside the sandbox | run project builds/scripts; artifacts, caches and half-finished work stay inside the rootfs and can be rolled back wholesale |
| **Device shell** (Shizuku / Stellar / wireless ADB) | the real phone | app / Shizuku / root | operate the real system: install packages, read system files, `pm`/`am`/`dumpsys`, etc. |
| **Device toolchain** (Termux bionic) | the real phone | app UID | optional device-side `openjdk-17` / `aapt2` / `d8` / `apksigner` / `smali` prefix tree |

- Sandbox **T0 (base rootfs, ~9 MB, bundled offline)** works out of the box; **T1 (common build tools)** is bundled;
  **T2 (JDK 17 + Gradle + android.jar, ~415 MB)** must be downloaded on demand (the size is confirmed with you first).
- **Sandbox first**: when the sandbox is ready, ordinary commands run there by default; only operations that "must touch Android itself" — `pm`/`am`/`dumpsys`, installing packages, changing system settings — go through the phone shell; when the sandbox is unavailable it **fails explicitly** instead of silently falling back to the phone.
- **User workspace bridging**: the default workspace is mounted into the sandbox as `@userws` (`/opt/ws-real`, the default workdir), so `ls`/`cat`/`wc -l` in the shell see workspace files directly; SAF workspaces have no physical path, and when they cannot be mounted it honestly states "two separate filesystems" and guides you to the file tools.
- The sandbox supports named mounts such as `@workspace` / `@userws` / `@libs` (read-only) / `@pc_shared`; only `@name` appears in commands and the UI, with physical paths resolved by the host.
- **Boundary hardening (ADR-041)**: host system directories are not bind-mounted, the guest `/proc` and `/sys` are empty directories inside the rootfs, and PRoot runs with `--kill-on-exit`; all privilege-escalation tests that try to read host private data (sessions/keys/memory) fail. The real security boundary is described in [11. Security Model](#11-security-model-and-cautions).
- **T2 is genuinely uninstallable**: `Settings → Sandbox → Build Environment` shows actual usage / paths / missing items; uninstalling deletes JDK + Gradle + android.jar and clears the apk database (fixing "javac permanently missing after reinstall"), returning the measured bytes freed and any failures; after uninstalling, re-probing gives `ready=false`.
- **Note**: T2 is only a "build environment"; dedicated build tools such as `build_apk` are currently not wired (calls explicitly return "not yet wired").

### 2.4 Security & Approval

| Level | Behaviour |
|---|---|
| **Manual approval** | Writing files / editing / creating directories / destructive operations / shell / APK tools all raise an approval first; the full arguments are scrollable |
| **Edits within workspace** | Writes/edits/directory creation inside the workspace are allowed; the destructive trio (delete/move/copy) plus shell/APK are still intercepted |
| **Full access** | No approval prompts (takes effect after a second confirmation on the risk page); still bound by shell hard prohibitions and constant gates such as SSRF |

- Approval sheet: **Deny / Allow once / Always allow**, plus "Stop task"; "Always allow" persists **by tool name** (`SharedPreferences`) and can be revoked.
- Closing the sheet / back key / scrim = treated as "deny/unanswered" after an explicit second confirmation (never silently allowed, never silently dropped).
- Switching level mid-run: **takes effect on the next run** (the current run's snapshot is unchanged), and the UI says so.
- Question panel: collapsing does not submit; the bubble persists and can be reopened (keeping selections/custom text); only after 300 s is it treated as "unanswered", and timeout/stop emits `ask_closed`.
- Device permissions page: tapping notification permission starts the system prompt; when the system says "don't ask again" or the master notification switch is off, it opens the notification settings page and explains; the "folder access" row is no longer shown (folders uniformly go through workspace SAF grants).

### 2.5 Memory System (three scopes)

| Scope | Bound to | Who can write | Injected into |
|---|---|---|---|
| **Session-private** | `(workspacePath, sessionId)` | agent (`save_memory` default) + user | only that session |
| **Workspace** | `workspacePath` | agent + user | all sessions in that workspace |
| **Global (read-only)** | app level | **user only**; the agent can only `propose_global_memory`, promoted after user confirmation | all sessions |

- **Strict addressing validation (fail-closed)**: reads/writes always carry `scope + sessionId/workspacePath`; forged/nonexistent sessions and mismatched paths are rejected outright, **never falling back to global**.
- **Two separate budgets for storage and injection**: storage soft budget (global 8 MB / workspace 16 MB / session 512 KB) + eviction; injection budget (global+workspace 6,000 chars / session 4,000 chars, adaptive at 5% of the model window), retrieved per task, entries taken or dropped whole, and when over budget it states "N more entries not injected".
- **Atomic rewrite**: deletions/clears write a tombstone + compact instead of "clear the file + rewrite every entry".
- **Migration**: the legacy single-file `memory.md` is migrated into global in one pass (backup first, idempotent, no entries lost); adding/editing in the legacy memory page explicitly warns about the transition state.
- **Security**: suspected keys/tokens are still rejected at the entry point (SEC4 double gate).

### 2.6 JEV Decision Engine

- **Positioning**: a yes/no decision model (not a chat model) that returns "recommend / do not recommend + confidence"; reason generation is not supported yet (planned for a later version), and the UI no longer offers a toggle.
- **Cloud**: connects directly to the platform's `/v1/decision`-compatible endpoint (recommended `https://tokenrhythm.studio/v1/decision`; entering `/v1` auto-completes it), model fixed to `NeoHorse-Jev-4B`, Bearer `sk_`.
- **Diagnostics**: the connection test returns a diagnosable object (actual URL / HTTP status / server `code/message/traceId` / redacted raw response body / model correction / hint); **a 422 is retried exactly once**, with the retried request key still `recommend`.
- **Local tiers**: 0.8B / 2B GGUF models can be downloaded and managed; **the local inference engine is not wired yet** (the `AgentBridge.jevLocalDecide` hook is reserved, and the UI honestly says so when not wired).

### 2.7 Voice Input

- **Streaming recognition (speak-and-fill, default)**: a **bundled 14M Chinese streaming zipformer** (~24 MB, already packaged in the APK, **no download needed**); it auto-extracts on first microphone tap and works offline.
  Kotlin `AudioRecord` pushes PCM chunks every ~100 ms → Dart ordering gate → separate isolate `OnlineRecognizer` → 200–300 ms throttling → **the front end's `VoiceDraft` wiring writes straight into the input-box draft**; stopping commits, cancelling restores the original text.
- **Whole-utterance recognition (optional)**: SenseVoiceSmall (ONNX, ~231 MB) runs locally offline and suits long sentences with higher accuracy; not downloading it does not affect streaming recognition.
- **Uninstall/reinstall are real operations**: the voice settings page shows two model cards with their real directories (`files/voice_models/`); "Uninstall voice input" deletes SenseVoice, the bundled streaming model and the legacy streaming directory and writes an uninstall marker — it **no longer auto-extracts again**, and the microphone explicitly reports unavailable; "Reinstall" restores streaming, while SenseVoice can be downloaded separately by the user.
- **Privacy & storage**: audio is processed only on the device and never uploaded; models live in the app-private directory and **are really deleted by uninstalling in-page or uninstalling the app**; when streaming is unavailable it honestly falls back to whole-utterance recognition.
- **Permission**: the microphone is requested uniformly under "Settings → Device Permissions".

### 2.8 Input, Attachments & Camera

- Text input bar: model/reasoning-effort capsule, permission shield, microphone, attach, send/stop/queue; the send key has three states; each line of the queue bar is editable (prefilled with the original text; saving replaces the queue item while attachments and position stay unchanged).
- Attachments: files, images, camera capture (five-level camera fallback, compatible with MIUI not writing `EXTRA_OUTPUT`); images are compressed and sent as base64 multimodal blocks to vision-capable models (judged by model name; unknown models degrade honestly).
- Sent images can be tapped to view full size; long text/long results can optionally be collapsed.

### 2.9 Workspaces, Sessions & Git/GitHub

- **Workspaces**: SAF directory grants or the app-private default workspace; multiple workspaces with switching; long-pressing a workspace row lets you create a session or remove it;
  SAF workspaces are subject to system limits (Android 11+ cannot directly read some directories), and the app offers an actionable way out.
- **Sessions**: strictly append-only `.jsonl` (cache-prefix discipline); list/star/archive/rename/delete; activating a session restores the plan and history first; **long sessions (>1 MB) automatically load from the tail with "load earlier messages" paging**, so no longer only the first half due to the 1 MB channel limit.
- **Git**: 11 tools (status/log/diff/branches/stage/commit/checkout/push/init); visualised in a panel.
- **GitHub**: Device Flow login (the token goes only into secure storage and request headers), plus a repository clone/connect panel.

### 2.10 Usage, Cache & Context

- Two metrics in the top bar: context-usage ring + cache hit rate; the usage drawer contains "cache hits (cumulative · weighted) / steady state (per-turn average) / input · hit · miss · output".
- Per-turn usage is persisted into the session (step rows + assistant rows), and **at the end of every run one more `role:"session_usage"` cumulative session row is appended**; after switching sessions or restarting, the hit rate is restored from the summary instead of reverting to "—".
- Approval/question decisions are persisted too (`role: approval/ask`, with honest timeout/cancelled/empty semantics), so grants are auditable.
- Context breakdown (system / toolDefs / toolResults / reasoning / assistant / user / summary) with the source of the limit visible.

### 2.11 Model Access (BYOK)

| Capability | Description |
|---|---|
| Protocol | `OpenAI-compatible` / `Anthropic` / `Responses` (only the OpenAI-compatible track has been verified with a real key and a real device) |
| Base URL | Any OpenAI-compatible endpoint, self-hosted vLLM, or relay service |
| API Key | Stored only in the phone's secure storage; appears only in request headers; logs/exceptions/URLs are all redacted |
| Model catalogue | `GET {baseUrl}/models` pulls the list and context lengths; unknown lengths are shown honestly |
| Reasoning effort | auto/off/low/high/max (only actually effective on the OpenAI-compatible track; the other tracks show a degraded state honestly) |
| Fallback | On primary-model failure it can switch through a fallback model sequence (not on budget exhaustion) |

### 2.12 UI & Settings

- **Design language**: monochrome minimalism + Cupertino flavour; springy switches, segmented buttons, bouncy buttons, pull-up sheets, frosted-glass toasts; light/dark themes and glass effects.
- **Session page**: two-tier top bar (brand + session name + both metrics), Dynamic Island, conversation/tool cards, input area.
- **Settings**: General (language/text size/work steps/busy-send behaviour/max turns/streaming/default permission; the UI language is currently Chinese only) · Models & providers · JEV decision engine · Speech recognition (two model cards + real directories) · Sandbox (T2 build environment + uninstall) · Device permissions · Memory (three scopes) · Archived conversations · Always-allowed tools · Appearance · About (real outbound GitHub / Issues links + in-app open-source licenses).

---

## 3. Architecture

### 3.1 Architecture Overview

```mermaid
flowchart TB
  subgraph UI["Presentation layer · app/lib/screens · widgets · theme"]
    Chat["Session page / decision page / empty state"]
    Settings["Settings · models / memory / permissions / sandbox / voice"]
    Overlays["Approval · Ask · model · workspace drawer"]
  end

  subgraph HOST["Host service layer · app/lib/services"]
    AB["AgentBridge"]
    LA["LocalAgent executor"]
    SS["SessionStore"]
    MS["ScopedMemoryService"]
    VS["VoiceStream / VoiceInput"]
    JV["JevService"]
    SAN["SandboxService"]
    ST["SettingsController"]
  end

  subgraph KERNEL["Kernel layer · backend/ pure Dart"]
    HA["HeraclesAgent main loop"]
    CTX["Context building / compaction / RAG"]
    TOOLS["33 tools"]
    GUARD["Approval gate · AskGate · guardrails"]
    CONTRACT["Contract constants"]
  end

  subgraph BRIDGE["Device bridge · Kotlin"]
    DC["DeviceChannel"]
    DFS["DeviceFs / WorkspaceRegistry"]
    DSH["DeviceShell / Shizuku"]
    MEM["MemoryStore"]
    SBR["SandboxBridge / PRoot"]
    VOICE["VoiceRecorder"]
    BUILD["AgentBuildService / camera"]
  end

  LLM["Cloud models · BYOK<br/>OpenAI / Anthropic / Responses / JEV"]
  OS["Android system · PRoot sandbox · bionic toolchain"]

  UI --> HOST
  HOST --> KERNEL
  HOST --> BRIDGE
  KERNEL --> LLM
  BRIDGE --> OS
  HOST -.->|"event stream Stream of AgentEvent"| UI
```

### 3.2 Layers & Dependency Rules

```mermaid
flowchart TB
  L1["L1 Presentation<br/>pages · widgets · theme"]
  L2["L2 Host orchestration<br/>AgentBridge · LocalAgent · sessions · settings · voice · JEV · memory"]
  L3["L3 Kernel<br/>HeraclesAgent · context · tools · gates · contracts"]
  L4["L4 Capability<br/>files · shell · sandbox · network · Git · build · memory · device"]
  L5["L5 Platform<br/>Android · PRoot · toolchain · cloud models"]

  L1 --> L2
  L2 --> L3
  L3 --> L4
  L4 --> L5
```

The dependency direction is **one-way**: the UI depends only on the host service layer; the kernel depends on neither Flutter nor Android and can run `dart test` on a PC;
device capabilities are injected through the `Capabilities` abstraction, and when a capability is missing the tool "fails on call with the reason".
Two hard rules: **`backend/` must not import `package:flutter/*`**; **the UI never touches channels/filesystems directly** (always through the host service layer).

### 3.3 Runtime Topology

```mermaid
flowchart LR
  Phone["User's phone"] --> Flutter["Flutter app process<br/>UI + host services + kernel"]
  Flutter -->|HTTPS streaming| Cloud["Cloud model API<br/>BYOK"]
  Flutter -->|MethodChannel<br/>heracles/device · heracles/command| Kotlin["Kotlin device bridge"]
  Kotlin -->|EventChannel<br/>heracles/voice| Flutter
  Kotlin --> PRoot["PRoot sandbox<br/>Alpine rootfs"]
  Kotlin --> Android["Android system services<br/>SAF · Shizuku · camera · notifications"]
  Flutter --> Store["Local storage<br/>sessions.jsonl · memory/*.jsonl · secure storage"]
```

---

## 4. Data Flow

### 4.1 Main Path of One Task

```mermaid
sequenceDiagram
  autonumber
  participant U as User
  participant UI as Session page
  participant AB as AgentBridge/LocalAgent
  participant SS as SessionStore
  participant K as HeraclesAgent
  participant M as Cloud model
  participant T as Tools/capabilities
  participant DB as Device bridge

  U->>UI: Enter task + attachments
  UI->>AB: run(request)
  AB->>SS: Append user message (append-only)
  AB->>AB: Read history + three-scope memory + constitution/snapshot/RAG
  AB->>K: Assemble RunOptions(memory, approvalMode, tools)
  loop Multiple turns
    K->>M: Request (system + history + tools)
    M-->>K: Streamed prose/reasoning + tool calls
    K-->>UI: step_delta / reasoning_delta / tool_started
    alt Approval needed
      K->>UI: approval_required(callId, tool, args)
      U-->>K: replyApproval(once/always/deny)
    end
    K->>T: Execute tool
    T->>DB: File/command/sandbox/device operations
    DB-->>T: Result (structured metadata)
    T-->>K: Tool result
    K->>SS: step row (usage + prose) / tool row
  end
  K-->>UI: Final answer + usage/hit rate/changed files
  UI->>SS: assistant row (usage + changes)
```

### 4.2 Approvals & Proactive Questions

```mermaid
sequenceDiagram
  autonumber
  participant K as Kernel
  participant G as AskGate / ApprovalHook
  participant UI as Sheet
  participant U as User
  participant T as Tool

  K->>G: beforeToolCall(tool, args)
  G->>UI: approval_required(callId, tool, full args, risk, in-workspace)
  UI->>U: Show approval (deny / allow once / always allow / stop task)
  alt Allow
    U-->>G: replyApproval(once/always)
    G->>T: Execute tool
  else Deny / dismiss / timeout / stop
    U-->>G: replyApproval(deny) or null
    G-->>K: Synthesised failure result "Not executed: user denied… do not retry verbatim"
  end

  K->>G: ask_user(question/options)
  G->>UI: Question sheet
  alt Submit / Skip
    UI->>U: Select / Other… type your own / Skip
    U-->>G: replyAsk(answers)
    G-->>K: Answers (skip is returned honestly as empty, never invented)
  else User collapses the panel
    UI->>UI: Keep draft + "waiting for your answer" bubble above the input
    U-->>UI: Tap bubble to reopen (selections/custom text preserved)
  else 300 s unanswered / stop
    G->>UI: ask_closed(outcome=timeout/aborted) → clear bubble
    G-->>K: Unanswered (never invent an answer)
  end
```

### 4.3 Memory: Three Scopes & Injection

```mermaid
flowchart LR
  subgraph STORE["Storage"]
    S1["Workspace .heracles/memory/<br/>session/session-id.jsonl"]
    S2["Workspace .heracles/memory/<br/>workspace.jsonl"]
    S3["App-private memory/<br/>global.jsonl · proposals.jsonl"]
  end

  subgraph ADDR["Addressing & validation"]
    A["MemoryAddress<br/>scope + sessionId + workspacePath"]
    V["8-step strict validation<br/>fail-closed, no fallback"]
  end

  subgraph INJ["Injection"]
    C["MemoryContext<br/>global / workspace / session"]
    R["renderMemoryContext<br/>order + provenance + budget + retrieval"]
    P["System prompt<br/>（memory last to preserve cache）"]
  end

  S1 --> A
  S2 --> A
  S3 --> A
  A --> V --> C --> R --> P

  AG["agent save_memory"] -->|default| S1
  AG -->|scope=workspace| S2
  AG -->|propose_global_memory| S3
  US["User confirms promotion"] --> S3
```

### 4.4 Tool Routing & Sandbox Execution

```mermaid
flowchart TD
  Call["Tool call run_shell_command"] --> Route{"decideSurface<br/>command-content decision"}
  Route -->|Ordinary command| Sandbox["Sandbox execution<br/>PRoot + Alpine rootfs"]
  Route -->|pm/am/dumpsys<br/>package install/system change| Device["Device shell<br/>Shizuku / Stellar / wireless ADB"]
  Route -->|Sandbox not active| Err["Refuse and prompt to activate<br/>no silent fallback to the phone"]

  Sandbox --> Mnt["Named mounts @workspace/@libs/@pc_shared"]
  Sandbox --> Out["Streaming stdout/stderr<br/>filtered by execution id to avoid crosstalk"]
  Device --> Out
  Out --> Card["Command card<br/>surface · exit code · command layer/result layer"]
  Card --> UI["Conversation stream"]
```

### 4.5 Streaming Voice

```mermaid
flowchart LR
  MIC["Microphone"] --> AR["AudioRecord<br/>16k / mono / PCM16<br/>~100 ms chunks"]
  AR --> EC["EventChannel heracles/voice<br/>{chunk, sessionId, seq, pcm}"]
  EC --> GATE["VoiceChunkGate<br/>drop out-of-order/duplicate/stale-session chunks"]
  GATE --> ISO["Dedicated isolate<br/>sherpa OnlineRecognizer<br/>bundled 14M Chinese model"]
  ISO --> PACE["VoicePartialPacer<br/>200–300 ms throttling"]
  PACE --> PART["VoicePartial events"]
  PART --> DRAFT["Input-box draft (anchor replacement)"]
  DRAFT -->|stop/final| COMMIT["Commit final text"]
  GATE -.->|"model not ready / stale APK / failure"| FALL["Fall back to whole-utterance recognition<br/>SenseVoice WAV"]
```

### 4.6 Building an APK

```mermaid
flowchart LR
  A["Agent runs build commands in the sandbox<br/>（one-click build_apk tool still awaiting wiring）"] --> S["Sandbox T2: JDK 17 + Gradle + android.jar"]
  S --> T1["aapt2 compiles resources"]
  T1 --> J["javac compiles"]
  J --> D["d8 → classes.dex"]
  D --> Z["Packaging + in-process ZipAligner<br/>re-read offsets + full CRC self-check"]
  Z --> SGN["apksigner signs"]
  SGN --> APK["Installable APK"]
  APK --> INS["install_apk / system installer<br/>（tool awaiting wiring; can install manually）"]
```

> ⚠️ In the current release the dedicated `build_apk` / `apk_*` tools are **not wired** (`ApkCapability` returns "not yet wired"),
> and sandbox T2 only provides the **build environment**; the agent can run equivalent build commands in the sandbox via `run_shell_command`, but that is not a one-click product capability.

---

## 5. Key Mechanisms

| Mechanism | Approach | Why |
|---|---|---|
| **Append-only sessions** | `.jsonl` is append-only and never rewrites existing bytes; tools/plans/steps/usage are all rows | Stable prompt-cache prefix hits (measured 90–99% on long tasks) — branching/rewriting makes the hit rate unpredictable |
| **Plan as authoritative frames** | `plan_updated` sends a complete frame every time; the front end reads only the last frame | Avoids incremental-stitching drift; completion/interruption/cancellation all have explicit terminal states |
| **Fail-closed approval** | Never execute without an "allow"; timeout/disconnect/no UI all count as denial; the denial result is explicitly returned to the model | Anti-hallucination comes from architecture, not from prompt persuasion |
| **Between-turn interjection** | Host queue + backend `onTurnCompletion` injects one UserMessage; never interrupts the in-flight model stream/tools | Users can add a sentence without stopping the task; the model adapts on the next turn |
| **Question drafts** | Collapsing the panel does not submit; `PendingAsk` keeps selections/custom text; only a 300 s timeout or stop emits `ask_closed` | A mis-tap does not lose the answer, and it is not misjudged as "unanswered" |
| **Tool allowlist + parameter gate** | Three states Allow/NeedsApproval/Deny; never guess on parse failure; missing capability fails with the reason | The model cannot bypass the gate by inventing parameters |
| **Tiered context compaction** | 40% micro / 60% auto summary / 80% full reset, with notes written before compaction | Long sessions do not blow the window and key conclusions are not lost |
| **Memory scopes** | session/workspace/global; strict addressing validation; global is read-only with proposed promotion | Prevents crosstalk (copied workspace/pooling/wrong sessionId) and keeps global free of model pollution |
| **Sandbox boundary** | Rollback-friendly PRoot rootfs; no namespace/cgroup/seccomp | Isolates filesystem pollution and crash recovery — it is **not** hostile-code isolation |
| **Key security** | Secure storage; headers only; error/log/URL redaction; SEC4 rejects suspected keys | In a BYOK world, a leaked key is an incident |
| **Sandbox/device never merged** | Both the UI and the tools label "sandbox / phone" separately | Mistaking the real system for a sandbox causes incidents |

---

## 6. Quick Start

### 6.1 Installation

Download the APK from [Gitee Releases (default in China)](https://gitee.com/theohowie/heracles/releases/tag/v1.1.3) or [GitHub Releases](https://github.com/theohowie/Heracles/releases/tag/v1.1.3). The current version is **v1.1.3** (2026-12-15):

- Gitee direct link: [`Heracles-v1.1.3-arm64.apk`](https://gitee.com/theohowie/heracles/releases/download/v1.1.3/Heracles-v1.1.3-arm64.apk) · **51.7 MiB** (54,202,933 bytes) · `versionCode 58` · **arm64-v8a only**
- GitHub direct link: [`Heracles-v1.1.3-arm64.apk`](https://github.com/theohowie/Heracles/releases/download/v1.1.3/Heracles-v1.1.3-arm64.apk)
- Checksum: `sha256 = 588CF3BE8AB3CD4D3484C32F9EB8D9296E59A0E5E1D8F071A6B6AD2166EB42E1`
- In-app updates: after installing, go to `Settings → About Heracles` to jump to the official website or check for updates manually; on startup the app also checks Gitee for new versions by default and shows the release notes in a dialog.

Requires **Android 12 (API 31) or higher** and an **arm64 (arm64-v8a)** phone.
It is signed with the release key (`CN=Heracles`); upgrading from an early debug-signed build requires uninstalling first.

### 6.2 Configure a Model (BYOK)

`Settings → Models → Add`:

| Field | Description |
|---|---|
| **API protocol** | `OpenAI-compatible` (most common) / `Anthropic` / `Responses` |
| **Base URL** | e.g. `https://api.deepseek.com/v1`, `https://dashscope.aliyuncs.com/compatible-mode/v1`, or your own vLLM / relay endpoint |
| **API Key** | Stored only locally on the phone (secure storage), appears only in request headers, never in logs |
| **Model name** | Tap "Fetch available models" to pull the list from `GET {baseUrl}/models` |

> We recommend a model that supports **function calling**: native tool calling is the verified path; unsupported models fall back to a textual JSON protocol (works, but noticeably less stable).

### 6.3 Add a Workspace and Start Chatting

The sidebar `⊕` has two entries: **Select folder** (SAF grant for any directory) or **Default workspace** (app-private directory, no grant needed).
Enter a task → the model plans first, then executes; out-of-scope actions follow your permission level; for long tasks you can watch progress in the notification shade and the steps in the Dynamic Island.

### 6.4 Optional: Sandbox & Build

- Sandbox **T0 rootfs is bundled**, and commands run in the sandbox by default; `Settings → Sandbox` shows status, mount points and reset.
- To "build an APK from source": download **T2 (~415 MB)** under `Settings → Sandbox → Build Environment`; or deploy the Termux bionic toolchain on the device (the setup script is not shipped with this repository).
- To run system-level commands on the real phone: install **Shizuku** and grant it with one tap under `Settings → Device Permissions`.

### 6.5 Optional: Voice

`Settings → Speech recognition`: **streaming recognition is built in** (14M Chinese model, ~24 MB, no download needed, auto-extracted on the first microphone tap);
SenseVoice (whole-utterance recognition, ~231 MB) is optional and suits long sentences with higher accuracy. Both are **local and offline**, audio is never uploaded,
and the models live in the app-private directory, deleted on uninstall. Microphone permission is opened uniformly on the "Device permissions" page.

### 6.6 Optional: JEV Decisions

`Settings → Models → JEV decision engine`: enter `https://tokenrhythm.studio/v1` (or the full `/v1/decision`),
model fixed to `NeoHorse-Jev-4B`, and paste the platform key; "Test connection" shows the actual request URL and the server-side diagnostics.
Local 0.8B/2B tiers can download model files, but **the local inference engine is not wired yet**.

---

## 7. Build & Test from Source

**Requirements**: Flutter 3.47.7 (Dart SDK `^3.12.2`; measured Dart 3.13.5 on this machine) · JDK 17 · Android SDK (`compileSdk 37` / `minSdk 31`) · adb.
`backend/` is a **pure Dart package** and needs neither Flutter nor Android.

```bash
# 1) Kernel (orchestration / tools / contracts / memory / prompts) — pure Dart, fastest and most stable
cd backend
dart test                      # 891 tests (all green on the v1.1.0 release gate)

# 2) App static analysis
cd ../app
flutter pub get
flutter analyze                # expected: No issues found!

# 3) Widget tests (running them file by file is recommended)
flutter test test/command_card_wiring_test.dart
flutter test test/dynamic_island_step_track_test.dart
flutter test test/permission_switch_test.dart
flutter test test/memory_scope_test.dart
flutter test test/voice_stream_test.dart
# ……the remaining 60+ test files work the same way

# 4) Package / install
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

> ⚠️ **Local environment notes**
> - Only one `flutter` process at a time (`build` and `test` both write `app/.dart_tool/` and will fight over it).
> - This machine occasionally rejects loopback (`errno 10013`), and running several test files at once can fail during `loading` ⇒ **run file by file** and retry; that is not a product failure.
> - Judging a build requires all three: exit code + artifact mtime/sha256 + `√ Built …` (a wrapper process's exit code can lie).
> - After changing Kotlin you must really compile once with `flutter build apk --debug`; `flutter analyze` only looks at Dart.

**v1.1.0 release gate (measured 2026-12-12)**: `backend` `dart analyze` clean, **891/891** green (re-verified this round: `All tests passed!`, count 891); `app` `flutter analyze` **No issues found!**; `typography_no_small_text_test`, `subagent_card_test`, `dynamic_island_step_track_test`, `session_guard_test` 25/25 green; on-device multi-agent `researcher → team_handoff → reviewer` fully streamed workflow passed; `flutter build apk --release --target-platform android-arm64` (`1.1.0+55`) built successfully.

---

## 8. Directory Structure

```
Heracles/
├── backend/                Pure Dart kernel (no Flutter/Android dependency)
│   ├── lib/src/agent/      Main loop, session history, tool assembly, sub-agent/skill wiring
│   ├── lib/src/capability/ Capability abstractions: files, shell, sandbox, network, Git, build, memory
│   ├── lib/src/context/    Context building, compaction, workspace index, memory context
│   ├── lib/src/contract/   All magic numbers (ContractXxx)
│   ├── lib/src/guard/      Guardrails: shell prohibitions, SSRF, injection wrapping, budgets
│   ├── lib/src/prompt/     Persona/system prompt/skills/memory rendering
│   ├── lib/src/tools/      Implementations and schemas of the 33 tools
│   ├── test/               891 unit tests
│   └── tool/               Headless CLI and evaluation benchmark runner
├── app/                    Flutter app
│   ├── lib/screens|widgets|theme   UI (front-end line)
│   ├── lib/services/       Host service layer: AgentBridge, LocalAgent, sessions, memory, voice, JEV, settings
│   ├── assets/voice/       Bundled 14M Chinese streaming voice model (~24 MB, extracted on first use)
│   ├── test/               85 widget/service test files
│   └── android/            Android shell + Kotlin device bridge (bridge/ 17 .kt files + MainActivity)
├── sandbox/                On-device execution sandbox (PRoot + rootfs, forked from an upstream project — see THIRD_PARTY_NOTICES)
├── core/                   Orchestration framework source (vendored from upstream, MIT; see core/VENDOR.md)
├── docs/                   Public docs: DESIGN.md · INTERFACE.md · 接口.md
├── THIRD_PARTY_NOTICES.md  Third-party copyright and licenses
└── LICENSE                 GPL-3.0
```

**Branching convention**: `master` = the single development and release branch (the former `backend` / `frontend` branches have all been merged and cleaned up).
**Site** (the official landing page) lives on the `gh-pages` branch, live at: https://theohowie.github.io/Heracles/.

---

## 9. Docs & Interfaces

| Document | Contents |
|---|---|
| [docs/DESIGN.md](docs/DESIGN.md) | Design language: palette, type scale, radii/spacing, core components, input unit, cards and pages, semantic colours, retired list |
| [docs/INTERFACE.md](docs/INTERFACE.md) | **The single authority for the front/back-end interface**: event stream, run API, approval/questions, plans, context statistics, three-scope memory (N7/N12), streaming voice (N13), JEV (N11), sandbox (§8) |
| [docs/接口.md](docs/接口.md) | The same contract as a back-end implementation checklist (RunOptions / Capabilities / events / timing) |
| `.docs/` (local private, not in the repo) | Measured evidence ledgers, WORKLOG, triage/prompts, decision records |

**Change discipline**: any wire change (fields/events/channel methods/tool metadata/`.jsonl` row types) must update `docs/INTERFACE.md` first;
anything not verified with a real key/real device is marked "unverified" and must not be described as done.

---

## 10. Known Limits & Unverified

| # | Limit / unverified | Impact |
|---|---|---|
| 1 | **Migration from old debug-signed builds** | Since v1.0.9 builds are signed with the release key; users who installed early debug-signed builds must uninstall first, while builds with the same release signature can be upgraded in place |
| 2 | **JEV local inference not wired** | Local tiers can only download model files; the UI honestly says "engine not wired" |
| 3 | **Anthropic / Responses tracks** | The protocols are supported, but only the OpenAI-compatible track has been verified with a real key and a real device; the reasoning-effort tiers do not take effect on those two tracks (the UI shows a degraded state) |
| 4 | **Three-scope memory** | Back-end and unit tests are done; the real-device ledger for migration/session isolation/proposed promotion is still pending (`.docs/实测-18`) |
| 5 | **Streaming voice quality** | Bundled Chinese 14M model; the streaming draft is wired, but per-character underlines/long sentences/strong noise/dialects still need real-device evaluation; for higher accuracy you can download SenseVoice for whole-utterance recognition |
| 6 | **Dedicated APK build/reverse-engineering tools not wired** | `build_apk`/`apk_*` calls explicitly return "not yet wired"; sandbox T2 only provides the build environment, and the agent can run equivalent commands through the shell |
| 7 | **Test environment** | Running several `flutter test` files concurrently on this machine occasionally fails to load; the backend `dart test` is the primary gate |
| 8 | **English UI** | Chinese only for now; selecting English shows "English is not supported yet and will come in a later version" rather than pretending to switch |
| 9 | **7 real-device acceptance items still pending from this round** | Device e35e48c6 was offline: voice uninstall → microphone unavailable → reinstall → speak-to-text, >1 MB session paging, 7-step task island disappearing after 4 s, and status/file checks after T2 uninstall have not yet been run on-device (the list is in `.docs/实测-16`) |

---

## 11. Security Model and Cautions

- **BYOK, costs are yours**: all inference goes through your own key; model capability directly determines the quality ceiling.
- **Automatic execution carries risk**: it edits files and runs commands inside the workspace you authorise — only authorise project directories, never sensitive ones.
- **Least privilege**: it does not proactively request "all files access"; files go through SAF-authorised directories; it does not kill user processes, stop Shizuku, or change the user's real permissions.
- **Approval is the last gate**: high-risk operations raise an approval first; denial/timeout/disconnect never execute (fail-closed), and "not executed" is reported back to the model honestly.
- **Keys and memory**: keys go only into secure storage and request headers; memory writes have a double gate with key regexes; logs/exceptions/URLs are redacted.
- **Sandbox**: artifacts can be rolled back wholesale; after the ADR-041 hardening it does not bind host system directories, the guest `/proc`/`/sys` are empty, over-privileged reads of host private data fail in testing, and PRoot runs with `--kill-on-exit`.
  But PRoot provides no namespace/cgroup/seccomp, so **do not use it to run untrusted code**; for strong isolation use Android isolatedProcess / pKVM or similar.
- **Network**: `web_fetch` has an SSRF gate; external content is injection-wrapped with boundary declarations before entering the model.

---

## FAQ

**Q: How is Heracles different from an ordinary AI chat app on a phone?**
A: Heracles is a **general execution and coding agent** for Android. It not only chats: it reads and writes files in a real local workspace on the phone, outputs line-level diffs, runs commands in a non-root PRoot Linux sandbox, analyses tables with deterministic code and generates DOCX/PPTX/SVG reports, operates the phone UI, and ensures high-risk actions are reviewed first through approval gates.

**Q: Is Heracles paid? Does it need root?**
A: It is completely free and open source under GPL-3.0, and **does not need root** (supports Android 12+ on ARM64). It uses the BYOK model, connecting directly to your own DeepSeek, Qwen, or any OpenAI-compatible / Anthropic / Responses endpoint, with no developer proxy server.

**Q: Does it support bot remote control (Claw) and MCP?**
A: Yes. Multi-channel bot services are built in: Feishu long connection, QQ Official v2, WeChat ClawBot iLink and QQ OneBot 11 are all integrated; MCP real JSON-RPC probing and tool discovery are supported too, with credentials and keys isolated in Android Keystore.

**Q: Is there an Android AI agent with multi-agent team collaboration like Claude Code / Codex on a phone?**
A: Yes — Heracles `v1.1.0` includes **multi-agent team collaboration mode** (configure under "Settings → Agent → Multi-agent team collaboration"). The main agent acts as Lead talking to you directly, spawning `researcher` (read-only investigator), `coder` (implementer) and `reviewer` (reviewer) as needed, cooperating in parallel dependency waves or in relay, with `team_handoff` task delivery between teammates, fully streamed visibility into each sub-agent's reasoning/prose/tool steps, and the ability to chat directly with a sub-agent in its detail drawer.

> **Keywords / Topics**: `android-ai-agent`, `mobile-coding-agent`, `claude-code-android`, `codex-android`, `multi-agent`, `agent-team`, `flutter`, `dart`, `proot-sandbox`, `byok`, `deepseek`, `qwen`, `mcp`, `onebot`, `clawbot`, `offline-asr`, `open-source`, `gpl-3.0`

---

## 12. License & Acknowledgements

**GNU General Public License v3.0** (see [LICENSE](LICENSE)).
When redistributing derivative works you **must also open-source them under GPL-3.0** and provide the source. This project is provided "as is", **without any warranty**.

Copyrights and licenses of third-party code (the `core/` upstream framework, the `sandbox/` upstream sandbox, and all Flutter/Dart/Kotlin dependencies) are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and under "Settings → Open Source Licenses" in the app.
Special thanks to Dart / Flutter / sherpa-onnx / SenseVoice / PRoot / Alpine and all dependency authors.
