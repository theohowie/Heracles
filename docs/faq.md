# Heracles — FAQ

> Updated: 2026-12-22 | Version: v1.2.1 (1.2.1+61) | License: GPL-3.0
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

## Q: Where do I download Heracles?
- GitHub Releases: https://github.com/theohowie/Heracles/releases/tag/v1.2.1
- Gitee Releases: https://gitee.com/theohowie/heracles/releases/tag/v1.2.1
- SHA-256: `e72263dba1529ca89cc82483b34cdce54078badee01f4909ec72994de4711345`

## HTML Reference

- https://theohowie.github.io/Heracles/faq/
