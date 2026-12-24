# Heracles — Verified Features

> Updated: 2026-12-24 | Version: v1.3.0 (1.3.0+63) | License: GPL-3.0
> Canonical Website: https://theohowie.github.io/Heracles/ | GitHub: https://github.com/theohowie/Heracles

## Core Capabilities (v1.3.0)

- **AI Coding & Repo-Map**: Structural code indexing (`repo_map`), read-before-edit diffs (`edit`, `apply_patch`), grep/find, and 11 built-in Git tools.
- **Sandbox 2.0 (PRoot + Alpine + Embedded Termux)**: Rootless Linux container with `apk` and embedded Termux `pkg`/`apt`/`bash`, snapshots/rollback, localhost preview, and inline interactive terminal.
- **Android Automation**: Opt-in Accessibility Service (`phone_ui`), Shizuku, and Wireless ADB shell routing under fail-closed approvals.
- **Multi-Model BYOK**: OpenAI-compatible (DeepSeek, Qwen, custom), Anthropic (native `thinking` effort mapping), Responses API, and LAN/Tailscale self-hosted endpoints.
- **Multi-Agent Team Collaboration**: Lead agent dispatches `researcher`, `coder`, and `reviewer` teammates in `depends_on` waves with `team_handoff` and live sub-agent chat.
- **Deterministic Data & Office Outputs**: CSV/TSV/XLSX/JSON statistics (`describe`, `aggregate`, `group_by`, `pivot`, `join_tables`, `analyze_table`), SVG chart reports, DOCX, 16:9 PPTX, and A4 PDF export.
- **Offline Voice**: Bundled 14M Chinese streaming ASR model (Apache-2.0) running locally without audio upload.
- **Real-Time Memory & Global Docs**: 3-scope memory plus real-time updates to `MEMORY.md`, `AGENTS.md`, and `SOUL.md` with secret-detection gates.
- **Multi-Channel Bots & MCP**: Feishu, QQ Official v2, WeChat ClawBot iLink, QQ OneBot 11, plus live MCP JSON-RPC probing (`connect_mcp`).

## Known Non-Features & Boundaries

- Does not run chat LLMs locally on the phone (BYOK cloud or self-hosted endpoints only).
- Sandbox 2.0 (PRoot) is user-space filesystem isolation and rollback, not a kernel security sandbox for hostile code.
- Dedicated APK wrapper tools (`build_apk`, `apk_*`) are hidden by default.

## HTML Reference

- https://theohowie.github.io/Heracles/features/
