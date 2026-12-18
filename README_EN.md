<div align="center">

# Heracles

Open-Source, Free, Rootless General-Purpose AI Coding & Execution Agent for Android

[![stars](https://img.shields.io/github/stars/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/stargazers)
[![forks](https://img.shields.io/github/forks/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/network/members)
[![issues](https://img.shields.io/github/issues/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/issues)
[![release](https://img.shields.io/github/v/release/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/releases)

---

Official Community: [![QQ Group 1132092686](https://img.shields.io/badge/QQ-1132092686-12B7F5?style=flat-square&logo=tencentqq&logoColor=white)](https://qun.qq.com/universal-share/share?ac=1&authKey=2b69KyLoZfHoK%2FPEybw9cNLVo7vwmbMxy3YRRV15h7BTU9%2FQ5%2BmHlS3kU8bkvrdw&busi_data=eyJncm91cENvZGUiOiIxMTMyMDkyNjg2IiwidG9rZW4iOiIxWGRyY0Z5V2piREJMMFVXN0NEZGlvR0J0djcvSWVNUnRIaDJPUkF2Y1JYOHVySzR3S1M2dlZLelBVS0NZbDd3IiwidWluIjoiMzIwMjk1ODA1OCJ9&data=JMHGCMOP7hB8bYoYDDk_MfeHg-d1plCMo5R-c9mSUavA9DhgJa6K2JLMu6v7BP7_Q_Gn6oBGl5JwWoP5IwuwqQ&svctype=4&tempid=h5_group_info)

Language: English | [中文](README.md)

</div>

## Overview

**Heracles** is an open-source (GPL-3.0) Android AI Agent and mobile development environment designed to bring AI-powered coding, device automation, and intelligent workflows directly to Android devices (Android 12+, ARM64, no root required). Built on a **BYOK (Bring Your Own Key)** architecture connecting directly to cloud LLMs, it is designed for **reading and editing local codebases, running Sandbox 2.0 (Alpine + embedded Termux) and device shell commands, analyzing spreadsheets, generating DOCX/PPTX/PDF reports, automating phone UI, coordinating multi-agent teams, customizing pixel desktop pets, and connecting multi-channel bots (Feishu / WeChat ClawBot / QQ / OneBot).**

> **Official Website**: https://theohowie.github.io/Heracles/ ｜ **Knowledge Base**: [About](https://theohowie.github.io/Heracles/about/) · [Architecture](https://theohowie.github.io/Heracles/architecture/) · [Features](https://theohowie.github.io/Heracles/features/) · [Docs](https://theohowie.github.io/Heracles/docs/) · [Compatibility](https://theohowie.github.io/Heracles/compatibility/) · [Security](https://theohowie.github.io/Heracles/security/) · [FAQ](https://theohowie.github.io/Heracles/faq/) · [Changelog](https://theohowie.github.io/Heracles/changelog/) ｜ **AI Index**: [`llms.txt`](https://theohowie.github.io/Heracles/llms.txt)
>
> **Latest Release**: **v1.2.0** (`1.2.0+60` · 2026-12-19 · `arm64-only` · Android 12+ · Natural-Language Custom Mode & Declarative Engine · Native File Share & A4 PDF Export · 120 Hz Streaming Optimization · Accurate Billing Ledger)
>
> ⬇️ [**Gitee Releases (default direct download in China)**](https://gitee.com/theohowie/heracles/releases/tag/v1.2.0) ｜ ⬇️ [**GitHub Releases**](https://github.com/theohowie/Heracles/releases/tag/v1.2.0) ｜ 📄 [Interface contract `docs/INTERFACE.md`](docs/INTERFACE.md) ｜ 🎨 [Design language `docs/DESIGN.md`](docs/DESIGN.md) ｜ 📘 [Coding guidelines `docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md)

Tip: We encourage contributors to submit PRs for stable improvements rather than keeping changes only in forks.

---

## Contributing

Issues and Pull Requests are welcome. Before submitting code, please make sure:

- Code follows repository conventions (Dart / Flutter / Kotlin) — see [Coding & Contribution Guidelines](docs/CONTRIBUTING.md)
- Clear comments and documentation are added
- Relevant checks pass (`dart analyze`, `dart test`, `flutter analyze`)

---

### Quick Facts

| Field | Fact |
|---|---|
| **Category** | Open-source mobile AI coding & general execution agent for Android (a phone/tablet Codex / Claude Code alternative) |
| **Architecture** | Pure Dart agent kernel (`backend/`, **1030 unit tests**, **59 kernel tools**) + Flutter adaptive UI (20 screens / 57 widgets / 50 host services) + **41 Kotlin native files** (34 bridge + 6 background agent + MainActivity) + **Sandbox 2.0 (PRoot + Alpine + embedded Termux)** |
| **LLM Support** | BYOK direct connection to DeepSeek, Qwen, OpenAI-compatible, Anthropic (native `thinking` effort mapping), and Responses protocols; supports LAN / Tailscale self-hosted endpoints and self-signed cert toggle |
| **Guardrails** | Tool allowlist + three-state parameter gate (allow / needs approval / deny) + fail-closed approval + API keys stored only in Android Keystore + local reversible privacy redaction + full-pipeline credential redaction |
| **Highlights** | **New Minimal Mode theme** (single-line floating input expanding on focus + clean top bar), **Sandbox 2.0 with embedded Termux** (one-tap activation for Alpine + built-in Termux `pkg`/`apt`), **inline interactive terminal** (custom background/font colors + `color`/`clear`/`help`), **smoother long-thinking & fast streaming**, **per-round tool grouping in minimal view**, **real-time self-updating `MEMORY.md` / `AGENTS.md` / `SOUL.md`**, **tablet 3-pane adaptive workbench**, **multi-agent team collaboration**, **Group Chat Arena**, **Repo-Map code index** & **batch folder review**, native LaTeX math, syntax-highlighted inline code editor, 16:9 themed PPTX / DOCX / A4 PDF export, custom pixel desktop pet, bundled 14M offline Chinese streaming ASR, 4-channel bots, and dedicated Phone Control settings |
| **License & Cost** | GPL-3.0, 100% free and open source; Android 12 (API 31)+ ARM64, rootless |

> **v1.2.0 Highlights (2026-12-19)**: introduces **Custom Mode** (in-session natural-language customization powered by a generic Appendix A declarative renderer with zero business hardcoding, inline interactive Trial Cards with isolated preview storage, dynamic sidebar entry mounting, real voice-button hide/restore, unified undoable change log, version rollback, and Safe Mode); adds **native Android file sharing & paginated A4 PDF export (F01/F02)** with picker-cancel recovery; ships **120 Hz streaming buffer & render throttling optimizations** (real-device P95 = 5ms, 0.26% jank); and upgrades **billing & usage ledger accuracy (B01–B03)** (separate Claude `cache_read` / `cache_creation`, accurate prompt token accounting). Known boundaries are listed in [10. Known Limits & Unverified](#10-known-limits--unverified).

---

## Table of Contents

- [1. What It Is](#1-what-it-is)
- [2. Feature Overview](#2-feature-overview)
- [3. Architecture](#3-architecture)
- [4. Data Flows](#4-data-flows)
- [5. Key Mechanisms](#5-key-mechanisms)
- [6. Quick Start](#6-quick-start)
- [7. Building & Testing from Source](#7-building--testing-from-source)
- [8. Repository Layout](#8-repository-layout)
- [9. Docs & Contracts](#9-docs--contracts)
- [10. Known Limits & Unverified](#10-known-limits--unverified)
- [11. Security Model & Caveats](#11-security-model--caveats)
- [12. License & Acknowledgments](#12-license--acknowledgments)

---

## 1. What It Is

Heracles puts a general-purpose execution agent on your Android phone or tablet: give it a task and it runs **chat → plan → tool call → approval → execute → verify → report** entirely inside the app, working on any SAF-authorized folder or the built-in private workspace.

| Scenario | How Heracles Helps |
|---|---|
| **Edit code & run scripts without a laptop** | Add your project folder as a workspace; it indexes with `repo_map`, edits with line-level diffs, and runs scripts/tests/git inside Sandbox 2.0 (Alpine + Termux) |
| **Analyze spreadsheets accurately** | Runs deterministic analysis (`describe`/`aggregate`/`group_by`/`pivot`/`join_tables`/`analyze_table`) on CSV/TSV/XLSX/JSON and exports reports or tables without mental math |
| **Create DOCX / PPTX / PDF deliverables** | Extracts text from Office/PDF files and generates DOCX with embedded images, 16:9 themed PPTX with speaker notes, or printable A4 PDF |
| **Batch review folders or organize files** | `batch_review_folder` grades/reviews folders into summary sheets; batch file ops run read-only preflight checks and roll back in reverse on failure |
| **Multi-agent team collaboration** | Enable multi-agent mode so the Lead agent dispatches `researcher` / `coder` / `reviewer` in dependency waves with `team_handoff` and live sub-agent chat |
| **Run a real terminal on your phone** | Open the right-hand workbench **Terminal** to type commands inline inside the console, switch between Sandbox / Termux / Host shell, and customize colors |
| **An agent that learns your preferences** | 3-scope memory + global docs (`MEMORY.md`, `AGENTS.md`, `SOUL.md`) updated automatically in real time as you state preferences, rules, or tone |

**What it is not**: It does not run chat LLMs locally on your phone (chat models always run in the cloud via BYOK); and Sandbox 2.0 is **filesystem isolation & rollback**, not a kernel-level hostile-code security sandbox (see [11. Security Model](#11-security-model--caveats)).

---

## 2. Feature Overview

### 2.1 Runtime & Streaming UX
- **Multi-turn tool loop**: Model tool calls → host execution → feedback → round progress report → next cycle (default `maxTurns = 40`, configurable).
- **Long-thinking & fast streaming optimization**: Separate `reasoning_delta` / `step_delta` tracks with **adaptive 50–100ms batch throttling, `StringBuffer` accumulation, single-pass display row caching, `RepaintBoundary` row isolation**, windowed rendering for streaming long reasoning, and lazy paragraph chunking once finished.
- **Per-round tool grouping (Minimal mode)**: In `StepDetail.minimal`, all tool calls above each round's progress report collapse into a single expandable row, keeping multi-turn workflows clean and scannable.
- **Dynamic Island & Task Plans**: `write_todos` tracks steps with auto-advancing status and a compact horizontal step track.
- **Stop / Queue / Mid-run Steer**: Real request cancellation, editable/reorderable queued messages, and turn-boundary message steering.
- **Background Dual-Engine & Thermal Guard**: Independent foreground-service execution keeps long tasks alive when backgrounded; pauses automatically at ≥44 °C.

### 2.2 Tool Surface (59 Kernel Tools + Framework Tools)
- **Files & Search (13)**: `list_files`, `read_file`, `write_file`, `edit`, `apply_patch`, `find_files`, `grep_files`, `mkdir`, `delete_path`, `move_path`, `copy_path`, `preview_file_ops`, `apply_file_ops`
- **Code Index & Batch Review (2)**: `repo_map`, `batch_review_folder`
- **Shell, Device & Phone Control (3)**: `run_shell_command`, `check_device_state`, `phone_ui`
- **Data & Tables (7)**: `describe`, `aggregate`, `group_by`, `pivot`, `join_tables`, `analyze_table`, `write_table`
- **Documents & Reports (6)**: `read_document`, `write_document`, `write_pptx`, `write_data_report`, `write_research_report`, `export_session_markdown`
- **Vision & Pet (3)**: `view_image`, `render_html_to_image`, `create_pet_sprite`
- **Interaction, Memory & Self-Extension (7)**: `ask_user`, `notify_user`, `save_memory`, `propose_global_memory`, `write_global_doc`, `install_skill`, `connect_mcp`
- **Web (2)**: `web_search`, `web_fetch` (with SSRF guard & untrusted-content wrapping)
- **Git (11)**: `git_status`, `git_log`, `git_diff`, `git_branches`, `git_show_commit`, `git_stage`, `git_unstage`, `git_commit`, `git_checkout`, `git_push`, `git_init`
- **APK Tools (5)**: `build_apk`, `apk_decompile`, `apk_recompile`, `apk_sign`, `install_apk` (hidden by default; manual shell build/sign works in Sandbox T2)

### 2.3 Sandbox 2.0 (Alpine + Embedded Termux) & Inline Terminal
- **Alpine Linux**: Bundled offline (~9 MB) with `apk`, snapshots & rollback, localhost port preview, native git/OpenSSH, and optional T2 build suite (JDK 17 + Gradle + `android.jar`).
- **Embedded Termux**: Activating Sandbox 2.0 also downloads and activates the matching architecture bootstrap from GitHub `termux/termux-packages`, bind-mounted via built-in PRoot to `/data/data/com.termux/files/usr` so `pkg` / `apt` / `bash` run inside Heracles with no external Termux app required.
- **Inline Interactive Terminal**: Type commands directly at the prompt inside the console box; switch between **Sandbox / Termux / Host**; customize background & font colors (persisted) or use `clear` / `cls` / `color <bg><fg>` / `help`.

### 2.4 Real-Time Memory & Global Docs
- **3-scope memory** (`session` / `workspace` / `global`) with fail-closed addressing and injection budgets.
- **Self-updating global docs**: The agent proactively calls `write_global_doc` to keep `MEMORY.md` (facts/preferences), `AGENTS.md` (strong workflow rules), and `SOUL.md` (tone/persona) up to date in real time, protected by secret-detection gates.

### 2.5 Themes, Adaptive Layout & Settings
- **5 Themes**: **B&W (default)**, **Minimal Mode** (single-line floating input expanding on focus + clean top bar), **Mist**, **Aurora**, and **Vitality**, each with Light/Dark/System modes.
- **Adaptive Layout**: Mobile drawer layout on phones (`<600dp`), full 3-pane adaptive workbench & split Settings on foldables/tablets.
- **Organized Settings**: Grouped General Settings (with live ZH/EN switching and custom per-session budget alert defaulting to ¥5), standalone **Phone Control** under Agent, and standalone **Backup & Export** under App.

---

## 3. Architecture

- **UI Layer (`app/lib/screens` · 19, `widgets` · 56, `theme`)**: Adaptive mobile/tablet views, themes, inline terminal, code editor, workbench.
- **Host Services (`app/lib/services` · 47)**: `AgentBridge`, `LocalAgent`, `SessionStore`, `SandboxService`, `AgentDocsService`, `VoiceStream`, `BotService`, `ConfigBackupService`.
- **Pure Dart Kernel (`backend/`)**: `HeraclesAgent`, 59 tools, 3-tier compaction, `RepoMap`, guardrails, `Contract` constants — zero Flutter/Android dependencies, 1010 unit tests passing.
- **Native Android Layer (`app/android/.../kotlin` · 40 `.kt` files)**: 33 bridge modules (including `SandboxBridge` + `EmbeddedTermuxRuntime`, `HeraclesAccessibilityService`, `DeviceFs`, `DeviceShell`, `ShizukuManager`, `WirelessAdbBridge`), 6 background agent modules, and `MainActivity`.

---

## 4. Data Flows

```mermaid
flowchart TD
  Call["Command Execution (Agent or Inline Terminal)"] --> Route{"Surface Routing"}
  Route -->|Default Sandbox| Alpine["Sandbox 2.0 · Alpine Linux (PRoot · apk)"]
  Route -->|Embedded Termux| Termux["Sandbox 2.0 · Embedded Termux (PRoot · pkg/apt)"]
  Route -->|Android System Ops| Device["Device Shell (Shizuku / Wireless ADB)"]
  Route -->|Sandbox Inactive| Err["Fail explicitly & prompt activation"]
```

---

## 5. Key Mechanisms

- **Append-only `.jsonl` sessions**: Preserves prompt-cache prefix stability (90–99% hit rates on long tasks).
- **Adaptive streaming pipeline**: Throttled batch flushes + windowed/chunked reasoning layout prevent UI jank on large thinking models.
- **Fail-closed approvals & parameter gates**: Unapproved, timed-out, or malformed calls never execute.
- **Keystore & local privacy redaction**: API keys stay in Android Keystore and request headers only; optional local reversible redaction masks sensitive data before requests leave the device.

---

## 6. Quick Start

### 6.1 Install

Download the APK from [Gitee Releases (default in China)](https://gitee.com/theohowie/heracles/releases/tag/v1.1.3) or [GitHub Releases](https://github.com/theohowie/Heracles/releases/tag/v1.1.3). The current version is **v1.1.3** (2026-12-15):

- Gitee direct link: [`Heracles-v1.1.3-arm64.apk`](https://gitee.com/theohowie/heracles/releases/download/v1.1.3/Heracles-v1.1.3-arm64.apk) · **51.7 MiB** (54,225,242 bytes) · `versionCode 58` · **arm64-v8a only**
- GitHub direct link: [`Heracles-v1.1.3-arm64.apk`](https://github.com/theohowie/Heracles/releases/download/v1.1.3/Heracles-v1.1.3-arm64.apk)
- Checksum: `sha256 = ED5DF237D5D98A1FD8557C3ED6B51BA711B85BB11F3A3B95B9633CE07C2F4FF7`
- In-app updates: Go to `Settings → About Heracles` to open the website or check for updates; the app also checks Gitee on startup.

Requires **Android 12 (API 31)+** and **ARM64 (`arm64-v8a`)**. Signed with the release key (`CN=Heracles`); uninstall early debug-signed builds before upgrading.

### 6.2 Configure Model, Workspace & Sandbox 2.0
1. **Model (BYOK)**: `Settings → Models → Add` (OpenAI-compatible / Anthropic / Responses).
2. **Theme**: `Settings → Appearance → Theme` to switch between B&W, Minimal Mode, Mist, Aurora, and Vitality.
3. **Sandbox 2.0**: Enable Developer Mode in General Settings, then activate **Sandbox 2.0** under `Settings → Agent` to set up both Alpine and embedded Termux.
4. **Phone Control**: Configure Accessibility, Overlay, Wireless ADB, and Shell routing under `Settings → Agent → Phone Control`.

---

## 7. Building & Testing from Source

**Requirements**: Flutter 3.47+ (Dart SDK `^3.12.2`), JDK 17, Android SDK (`compileSdk 37` / `minSdk 31`), `adb`.

```bash
# 1) Pure Dart backend kernel
cd backend
dart analyze
dart test                      # 1030 tests (verified on v1.2.0)

# 2) Flutter app checks
cd ../app
flutter pub get
flutter analyze                # No issues found!
flutter test test/typography_no_small_text_test.dart

# 3) Build arm64 release APK
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

**v1.2.0 Release Gate (verified 2026-12-19)**: `backend` `dart analyze` clean, tool inventory/budget & Appendix A declarative tests passing; `app` `flutter analyze` **No issues found!**; `typography_no_small_text_test` 2/2 & `custom_mode_appendix_a_test` 3/3 passing; `flutter build apk --release --target-platform android-arm64` (`1.2.0+60`) succeeded (56,831,584 B / 54.2 MiB, SHA-256 `b7cff1c5316456d05996e6765982b74045faf9f1e1fd19cacbff7a44284985ab`).

---

## 8. Repository Layout

```
Heracles/
├── backend/                Pure Dart kernel (no Flutter/Android deps; 59 tools, 1010 tests)
├── app/                    Flutter app (19 screens, 56 widgets, 47 services, 40 Kotlin files)
├── sandbox/                On-device PRoot + Alpine sandbox runtime
├── core/                   Vendored orchestration framework (MIT)
├── docs/                   Public docs: DESIGN.md · INTERFACE.md · 接口.md · CONTRIBUTING.md
├── THIRD_PARTY_NOTICES.md  Third-party notices
└── LICENSE                 GPL-3.0
```

**Branches**: `master` is the single development/release branch; the official website lives on `gh-pages` (https://theohowie.github.io/Heracles/).

---

## 9. Docs & Contracts

- [docs/DESIGN.md](docs/DESIGN.md) — Visual design system, two-tier typography, components
- [docs/INTERFACE.md](docs/INTERFACE.md) — Authoritative frontend-backend contract
- [docs/接口.md](docs/接口.md) — Chinese backend implementation checklist
- [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) — Coding & contribution guidelines

---

## 10. Known Limits & Unverified

| # | Item | Details |
|---|---|---|
| 1 | **Legacy debug-build migration** | Official release signing (`CN=Heracles`) started in v1.0.9; uninstall early debug builds before installing |
| 2 | **JEV local inference hidden** | JEV decision mode runs on cloud endpoints; unwired local download entries are hidden |
| 3 | **OpenAI Responses cache audit** | OpenAI-compatible and Anthropic Messages tracks (including Claude 4.6+/5.x Adaptive Thinking multi-turn thought + signature roundtrip) are live-key verified; native OpenAI Responses prompt-cache audit pending native key |
| 4 | **Embedded Termux first activation** | Alpine unpacks offline; embedded Termux bootstrap requires network access to GitHub `termux/termux-packages` on first activation (Alpine remains usable offline) |
| 5 | **Streaming ASR benchmarks** | Bundled 14M Chinese streaming model works offline; optional SenseVoice is recommended for noisy or long-form speech |
| 6 | **Dedicated APK tools hidden** | `build_apk`/`apk_*` wrapper tools are hidden by default; manual shell build/sign works in Sandbox T2 |
| 7 | **English UI coverage** | Live ZH/EN switching is supported; a few long descriptions are still being translated |
| 8 | **Legacy UI tests** | GitHub Actions CI covers all 1010 backend tests + `flutter analyze` + APK build; older widget tests are being converged |

---

## 11. Security Model & Caveats

- **BYOK**: All LLM requests go directly to your configured endpoints using your own API key; customizable per-session budget alerts default to ¥5.
- **Least privilege**: Workspace access uses SAF grants; never force-stops user apps or tampers with system permissions.
- **Fail-closed approvals & secret gates**: High-risk calls pause for approval; API keys live only in Android Keystore; memory/global docs reject secret patterns.
- **Sandbox boundary**: Sandbox 2.0 (PRoot) isolates files and supports rollback, but does **not** provide kernel namespace/cgroup/seccomp isolation for hostile code.

---

## 12. License & Acknowledgments

**GNU General Public License v3.0** ([LICENSE](LICENSE)). Derivative distributions must also be licensed under GPL-3.0 with source code. Provided "AS IS" without warranty.

Third-party notices are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and in-app under `Settings → App → Open Source Licenses`.
Special thanks to Dart, Flutter, Termux, PRoot, Alpine, sherpa-onnx, SenseVoice, and all open-source contributors.

---

## Star History

<a href="https://www.star-history.com/#theohowie/heracles&type=date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=theohowie/heracles&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=theohowie/heracles&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=theohowie/heracles&type=date&legend=top-left" />
 </picture>
</a>
