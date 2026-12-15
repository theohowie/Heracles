# Heracles — Architecture

> Updated: 2026-12-15 | Version: v1.1.3 (1.1.3+58) | License: GPL-3.0
> Canonical Website: https://theohowie.github.io/Heracles/ | GitHub: https://github.com/theohowie/Heracles

## Four-Layer Design

1. **Flutter Adaptive UI (`app/lib/screens`: 19, `widgets`: 56)**: Mobile drawer layout (<600dp) and tablet 3-pane adaptive workbench, 5 themes (B&W, Minimal Mode, Mist, Aurora, Vitality), inline interactive terminal, and syntax-highlighted code editor.
2. **Host Services (`app/lib/services`: 47)**: `AgentBridge`, `LocalAgent`, `SessionStore` (append-only `.jsonl`), `SandboxService`, `AgentDocsService`, `VoiceStream`, `BotService`, `ConfigBackupService`.
3. **Pure Dart Kernel (`backend/` + vendored MIT `core/`)**: `HeraclesAgent`, 59 kernel tools, tool allowlist + 3-state parameter gate (`Allow` / `NeedsApproval` / `Deny`), 3-tier context compaction (`micro` / `auto` / `full`), `RepoMap`, and multi-agent team orchestration. Zero `package:flutter/*` imports; 899/899 `dart test` passing.
4. **Native Android Bridge (`app/android/.../kotlin`: 40 `.kt` files)**:
   - Files & Workspaces: `DeviceFs.kt`, `WorkspaceRegistry.kt`, `FolderPickerBridge.kt` (SAF grants + app-private workspace mounted at `/opt/ws-real`)
   - Local Dev Sandbox 2.0: `SandboxBridge.kt`, `EmbeddedTermuxRuntime.kt` (PRoot Alpine Linux ~9 MB offline + embedded Termux bootstrap at `/data/data/com.termux/files/usr`)
   - Accessibility: `HeraclesAccessibilityService.kt` (`flagRetrieveInteractiveWindows|flagReportViewIds`, `canPerformGestures="true"`)
   - Device Shell: `ShizukuManager.kt`, `WirelessAdbBridge.kt`, `WirelessPairingService.kt`, `DeviceShell.kt`
   - Background & Thermal: `AgentBackgroundEngine.kt`, `AgentChatService.kt`, `AgentBuildService.kt`, `DeviceHealth.kt` (auto-pauses at >=44.0 C)

## Platform Channels

- `heracles/command`: workspace registry, permission guidance, notification return
- `heracles/device`: `fs.*`, `exec.run`, `health.read`, `memory.*`, `picker.*`, `buildNotify.*`
- `heracles/sandbox` & `heracles/sandbox/output`: PRoot Alpine & embedded Termux execution
- `heracles/voice`: EventChannel for bundled 14M offline streaming ASR
- Agent event stream runs in-process via `AgentBridge.events`

## HTML Reference

- https://theohowie.github.io/Heracles/architecture/
- https://github.com/theohowie/Heracles/blob/master/docs/INTERFACE.md
