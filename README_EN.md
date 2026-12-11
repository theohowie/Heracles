<div align="center">

# Heracles

An open-source, rootless AI Coding & General Execution Agent for Android

[![stars](https://img.shields.io/github/stars/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/stargazers)
[![forks](https://img.shields.io/github/forks/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/network/members)
[![issues](https://img.shields.io/github/issues/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/issues)
[![release](https://img.shields.io/github/v/release/theohowie/Heracles?style=flat-square&logo=github)](https://github.com/theohowie/Heracles/releases)

---

Official QQ Group: [![QQ Group 1132092686](https://img.shields.io/badge/QQ-1132092686-12B7F5?style=flat-square&logo=tencentqq&logoColor=white)](https://qun.qq.com/universal-share/share?ac=1&authKey=2b69KyLoZfHoK%2FPEybw9cNLVo7vwmbMxy3YRRV15h7BTU9%2FQ5%2BmHlS3kU8bkvrdw&busi_data=eyJncm91cENvZGUiOiIxMTMyMDkyNjg2IiwidG9rZW4iOiIxWGRyY0Z5V2piREJMMFVXN0NEZGlvR0J0djcvSWVNUnRIaDJPUkF2Y1JYOHVySzR3S1M2dlZLelBVS0NZbDd3IiwidWluIjoiMzIwMjk1ODA1OCJ9&data=JMHGCMOP7hB8bYoYDDk_MfeHg-d1plCMo5R-c9mSUavA9DhgJa6K2JLMu6v7BP7_Q_Gn6oBGl5JwWoP5IwuwqQ&svctype=4&tempid=h5_group_info)

Language: English | [中文](README.md)

</div>

## Overview

**Heracles** brings a full-featured AI coding and general-purpose execution agent directly to your Android phone — **open-source (GPL-3.0), free, and rootless**. Connect your own cloud LLM API keys (**BYOK**: DeepSeek, Qwen, OpenAI-compatible, Anthropic, Responses) and let Heracles read/edit real local projects, run commands inside an embedded PRoot/Alpine Linux sandbox or Shizuku/Stellar/Wireless ADB shell, analyze tables, generate DOCX/PPTX/research reports, operate phone UI, collaborate via multi-agent teams, and connect to Feishu / WeChat ClawBot / QQ / OneBot bots.

> **Official Release `v1.1.0` (`1.1.0+55`)**: Starting from `v1.1.0`, Heracles enters formal release maintenance with full pre-launch security hardening, complete in-app open-source license attributions, and 891/891 backend unit tests passing.
>
> ⬇️ [**GitHub Releases**](https://github.com/theohowie/Heracles/releases/tag/v1.1.0) ｜ ⬇️ [**Gitee Releases (China Mirror)**](https://gitee.com/theohowie/heracles/releases/tag/v1.1.0) ｜ 🌐 [**Official Website**](https://theohowie.github.io/Heracles/) ｜ 📄 [**Interface Spec**](docs/INTERFACE.md) ｜ 🎨 [**Design Language**](docs/DESIGN.md)

Tip: We encourage contributors to submit PRs for stable improvements rather than keeping changes only in personal forks.

---

## Contributing

Issues and Pull Requests are welcome. Before submitting code, please make sure:

- Code style follows the project standards (Dart / Flutter / Kotlin) — see [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md)
- Necessary Chinese doc comments and documentation are added for new functions and public APIs
- All static analysis checks and tests pass (`dart analyze`, `dart test`, `flutter analyze`)

---

## Key Capabilities

| Area | Highlights |
|---|---|
| **Agent Kernel & Multi-Agent Teams** | Pure Dart kernel (`backend/`, 891 tests) with 83 tools (including aliases), tool whitelist, fail-closed 3-tier approval gate, dynamic island step tracker, queued & mid-turn steering messages, and multi-agent team collaboration (`spawn_agents` + `team_handoff` + direct sub-agent chat). |
| **Local Workspace & Workbench** | Direct read/edit/patch/grep/Git on SAF folders or app workspace with line-level diffs; VS Code-style right workbench drawer (Sub-agents, Files, Built-in Browser, Terminal, Git). |
| **Execution Surfaces** | Built-in offline PRoot + Alpine Linux sandbox (optional T2 JDK 17 + Gradle + `android.jar`) plus device shell via Shizuku, Stellar, or built-in Wireless ADB (`libadb.so`). |
| **Documents, Data & Visual QA** | Deterministic CSV/TSV/XLSX/JSON analysis, DOCX/PPTX/chart generation, PPTX slide-by-slide preview, multimodal `view_image` & offscreen `render_html_to_image`. |
| **Voice, Bots, Group Chat & Pet** | Bundled 14M offline Sherpa-ONNX Chinese streaming ASR, JEV decision mode, multi-model group chat, 4-channel Bot gateway (Feishu / WeChat ClawBot / QQ / OneBot), MCP & Skills extensibility, and customizable pixel desktop pet (`create_pet_sprite`). |
| **Security & Privacy** | API keys stored exclusively in Android Keystore (`FlutterSecureStorage`), global cleartext HTTP disabled (`network_security_config.xml`), automatic credential redaction in logs/errors, SSRF-protected web fetch, and `allowBackup="false"`. |

---

## Architecture

```text
app/        Flutter UI + Services + 21 Kotlin Device Bridges (Android 12+ / API 31, arm64)
backend/    Pure Dart Agent Kernel (zero Flutter dependency, 891 unit tests)
core/       LLM Protocol Clients (OpenAI / Anthropic / Responses / Gemini) & StatefulAgent
sandbox/    PRoot + Alpine Linux Rootless Sandbox Runtime (GPL-3.0)
docs/       Public Specifications (DESIGN.md, INTERFACE.md, 接口.md, CONTRIBUTING.md)
```

---

## Quick Start

1. Download `Heracles-v1.1.0-arm64.apk` from [GitHub Releases](https://github.com/theohowie/Heracles/releases/tag/v1.1.0) or [Gitee Releases](https://gitee.com/theohowie/heracles/releases/tag/v1.1.0) (Android 12+ ARM64).
2. Complete the onboarding wizard and enter your own cloud LLM API key (DeepSeek, Qwen, OpenAI, Anthropic, etc.).
3. Pick a workspace folder (or use the built-in app workspace) and start giving tasks.

---

## Build & Test from Source

```bash
# Backend static analysis & unit tests (pure Dart)
cd backend
dart analyze
dart test

# Flutter static analysis & release APK build (ARM64)
cd ../app
flutter analyze
flutter build apk --release --target-platform android-arm64
```

> Release signing requires `app/android/key.properties` (gitignored).

---

## License & Third-Party Notices

Heracles is licensed under **GNU General Public License v3.0 (GPL-3.0)** — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Complete in-app attributions for all Dart, Android, sandbox, and voice model components are available under **Settings → Open Source Licenses**.
