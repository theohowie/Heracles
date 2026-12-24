# Heracles — FAQ

> Updated: 2026-12-24 | Version: v1.3.0 (1.3.0+63) | License: GPL-3.0
> Canonical Website: https://theohowie.github.io/Heracles/ | GitHub: https://github.com/theohowie/Heracles

## Q: What is Heracles?
Heracles is an open-source (GPL-3.0) Android AI Agent and mobile development environment designed to bring AI-powered coding, device automation, and intelligent workflows directly to Android devices.

## Q: Is Heracles free and open source?
Yes. Heracles is licensed under GNU GPL-3.0 with no subscription fees. It uses BYOK (Bring Your Own Key) to connect directly to your chosen LLM provider.

## Q: Does Heracles require root?
No. It runs rootless on Android 12+ (API 31, ARM64) via SAF folder grants, user-space PRoot (Sandbox 2.0), and optional Shizuku / Wireless ADB.

## Q: Does Heracles run chat LLMs locally?
No. Chat LLMs run via cloud or self-hosted endpoints (BYOK). Only the bundled 14M streaming speech-recognition model runs offline on-device.

## Q: How are API keys and permissions secured?
API keys stay in Android Keystore and request headers only; public cleartext HTTP is disabled; all tool calls pass through a strict allowlist and three-state parameter gate (`Allow` / `NeedsApproval` / `Deny`).

## Q: How is Heracles different from Termux?
Termux is a terminal emulator giving you a Linux shell on Android. Heracles is an AI agent that uses a Linux environment for you: Sandbox 2.0 embeds a Termux toolchain (PRoot + Alpine + embedded Termux), with a pure Dart agent kernel, 98 built-in tools, multi-agent collaboration, and approval gates on top.

## Q: Can I run Claude Code or Codex on my phone?
Claude Code and Codex are desktop/server agents and do not officially run on Android. Heracles is an independent open-source project bringing a similar agent loop natively to Android via BYOK; it is not affiliated with Anthropic or OpenAI.

## Q: Which LLM models are supported?
BYOK with built-in DeepSeek and Qwen presets; OpenAI-compatible, Anthropic (native thinking effort mapping), and Responses protocols; plus self-hosted LAN/Tailscale endpoints. No developer relay server or markup.

## Q: How does rootless Linux work (PRoot)?
PRoot intercepts system calls via ptrace in user space and rewrites paths, so Alpine Linux plus an embedded Termux toolchain run inside the app sandbox without root or unlocking. Trade-offs: I/O overhead and no kernel-level isolation.

## Q: Are API keys uploaded to a server?
No. Keys stay in the Android Keystore, are sent only in request headers to your configured provider, and are redacted from logs and errors.

## Q: Where do I download Heracles?
- GitHub Releases: https://github.com/theohowie/Heracles/releases/tag/v1.3.0
- Gitee Releases: https://gitee.com/theohowie/heracles/releases/tag/v1.3.0
- SHA-256: `a918df5c87a7076103987725e605d043f9f2bd9df5ea3453c148eba431af0545`

## HTML Reference

- https://theohowie.github.io/Heracles/faq/
