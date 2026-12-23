// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **扩展工具能力抽象集**（覆盖 LSP / 会话与记忆 / 多代理编排与定时 / 生态管理 /
// Android 系统与多模态 / 工作区检查点与测试工具链）。
//
// · 纯 Dart，零 Flutter 依赖；
// · 未挂载对应宿主实现时一律 fail-closed 如实返回原因，绝不假装成功。
library;

import 'capabilities.dart';

abstract class WorkspaceExtraCapability {
  Future<CapabilityResult> listChangedFiles();
  Future<CapabilityResult> diffSummary();
  Future<CapabilityResult> listCheckpoints();
  Future<CapabilityResult> revertTurn(String turnId);
  Future<CapabilityResult> revertFile(String path);
  Future<CapabilityResult> runTests({String? target, bool failedOnly = false});
  Future<CapabilityResult> getCoverage();
  Future<CapabilityResult> installPackage(String ecosystem, String packageName);
  Future<CapabilityResult> sandboxSnapshot(String name);
  Future<CapabilityResult> sandboxRollback(String name);
}

abstract class LspCapability {
  Future<CapabilityResult> diagnostics({String? path});
  Future<CapabilityResult> definition(String path, int line, int column);
  Future<CapabilityResult> references(String path, int line, int column);
  Future<CapabilityResult> hover(String path, int line, int column);
  Future<CapabilityResult> symbols(String path);
  Future<CapabilityResult> rename(String path, int line, int column, String newName);
  Future<CapabilityResult> codeAction(String path, int line, int column);
}

abstract class SessionMemoryCapability {
  Future<CapabilityResult> searchSessions(String query);
  Future<CapabilityResult> readTranscript(String sessionId);
  Future<CapabilityResult> listSessions();
  Future<CapabilityResult> renameSession(String sessionId, String title);
  Future<CapabilityResult> archiveSession(String sessionId);
  Future<CapabilityResult> forkSession(String sessionId);
  Future<CapabilityResult> compactNow();
  Future<CapabilityResult> listMemories();
  Future<CapabilityResult> deleteMemory(String memoryId);
  Future<CapabilityResult> upsertArtifact(String name, String content);
}

abstract class OrchestrationCapability {
  Future<CapabilityResult> defineSubagent(String name, String role, String prompt);
  Future<CapabilityResult> listSubagents();
  Future<CapabilityResult> subagentStatus(String id);
  Future<CapabilityResult> sendToSubagent(String id, String message);
  Future<CapabilityResult> killSubagent(String id);
  Future<CapabilityResult> runWorkflow(String spec);
  Future<CapabilityResult> swarmStatus();
  Future<CapabilityResult> scheduleOnce(int delaySeconds, String prompt);
  Future<CapabilityResult> automationList();
  Future<CapabilityResult> automationCreate(String cron, String prompt, String? title);
  Future<CapabilityResult> automationToggle(String id, bool enabled);
  Future<CapabilityResult> automationDelete(String id);
  Future<CapabilityResult> cancelSchedule(String id);
}

abstract class EcosystemCapability {
  Future<CapabilityResult> searchMarketplace(String query);
  Future<CapabilityResult> listSkills();
  Future<CapabilityResult> toggleSkill(String name, bool enabled);
  Future<CapabilityResult> removeSkill(String name);
  Future<CapabilityResult> listMcpServers();
  Future<CapabilityResult> disconnectMcp(String name);
  Future<CapabilityResult> listMcpResources(String serverName);
  Future<CapabilityResult> readMcpResource(String serverName, String uri);
  Future<CapabilityResult> listConnectedAccounts();
}

abstract class AndroidMediaCapability {
  Future<CapabilityResult> readLogcat({String? tag, int tailLines = 80});
  Future<CapabilityResult> shareFile(String path);
  Future<CapabilityResult> openUrl(String url);
  Future<CapabilityResult> openFile(String path);
  Future<CapabilityResult> clipboardRead();
  Future<CapabilityResult> clipboardWrite(String text);
  Future<CapabilityResult> listInstalledApps();
  Future<CapabilityResult> pickMedia();
  Future<CapabilityResult> pickFile();
  Future<CapabilityResult> ttsSpeak(String text);
  Future<CapabilityResult> extractVideoFrame(String videoPath, String outputPath);
  Future<CapabilityResult> transcribeAudio(String audioPath);
  Future<CapabilityResult> ocrImage(String imagePath);
}
