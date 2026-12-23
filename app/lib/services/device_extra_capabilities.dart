// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **Android / 媒体扩展能力宿主实现**（真实接入剪贴板与原生 TTS 播报）。
library;

import 'package:flutter/services.dart';
import 'package:heracles_backend/heracles_backend.dart';

import 'github_auth.dart';
import 'mcp_service.dart';
import 'session_store.dart';
import 'skills_service.dart';
import 'voice_tts.dart';

class DeviceAndroidMediaCapability implements AndroidMediaCapability {
  DeviceAndroidMediaCapability({VoiceTtsService? tts})
      : _tts = tts ?? VoiceTtsService.shared;

  final VoiceTtsService _tts;

  @override
  Future<CapabilityResult> clipboardRead() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      return CapabilitySuccess(text.isEmpty ? '（剪贴板为空）' : text);
    } catch (e) {
      return CapabilityFailure('读取剪贴板失败：$e');
    }
  }

  @override
  Future<CapabilityResult> clipboardWrite(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return const CapabilitySuccess('已写入剪贴板');
    } catch (e) {
      return CapabilityFailure('写入剪贴板失败：$e');
    }
  }

  @override
  Future<CapabilityResult> ttsSpeak(String text) async {
    if (text.trim().isEmpty) return const CapabilityFailure('播报文本不能为空');
    final ok = await _tts.speak(text);
    return ok
        ? const CapabilitySuccess('已开始语音播报')
        : const CapabilityFailure('系统 TTS 播报失败');
  }

  @override
  Future<CapabilityResult> readLogcat({String? tag, int tailLines = 80}) async =>
      const CapabilityFailure('请在受控 shell 中使用 logcat -d -t 80 只读查询');

  @override
  Future<CapabilityResult> shareFile(String path) async =>
      const CapabilityFailure('请从工作区预览页点击原生分享发送该文件');

  @override
  Future<CapabilityResult> openUrl(String url) async =>
      const CapabilityFailure('请在内置浏览器中打开该链接');

  @override
  Future<CapabilityResult> openFile(String path) async =>
      const CapabilityFailure('请在工作区文件列表打开该文件');

  @override
  Future<CapabilityResult> listInstalledApps() async =>
      const CapabilityFailure('需要系统查询权限或 pm list packages（受控 shell）');

  @override
  Future<CapabilityResult> pickMedia() async =>
      const CapabilityFailure('请用户点击输入框「+ → 相册」选择图片');

  @override
  Future<CapabilityResult> pickFile() async =>
      const CapabilityFailure('请用户点击输入框「+ → 文件」选择文件');

  @override
  Future<CapabilityResult> extractVideoFrame(String videoPath, String outputPath) async =>
      const CapabilityFailure('需要沙箱内 ffmpeg 支持抽帧');

  @override
  Future<CapabilityResult> transcribeAudio(String audioPath) async =>
      const CapabilityFailure('音频文件离线转写引擎尚未挂载到此工具');

  @override
  Future<CapabilityResult> ocrImage(String imagePath) async =>
      const CapabilityFailure('离线 OCR 引擎尚未挂载（可用 view_image 交给视觉模型识别）');
}

/// 生态管理真实宿主实现：对接 [SkillsService]、[McpService] 与 [GitHubAuth]。
class DeviceEcosystemCapability implements EcosystemCapability {
  DeviceEcosystemCapability({required this.workspaceRoot});

  final String workspaceRoot;

  SkillsService get _skills => SkillsService(workspace: workspaceRoot);
  McpService get _mcp => McpService();

  @override
  Future<CapabilityResult> listSkills() async {
    final snap = await _skills.listSkills();
    if (!snap.ok) {
      return CapabilityFailure(snap.error ?? '读取技能列表失败');
    }
    final all = snap.all;
    if (all.isEmpty) {
      return const CapabilitySuccess('当前没有已安装的技能');
    }
    final lines = all
        .map((s) => '- ${s.name} [${s.enabled ? 'on' : 'off'}] ${s.description}')
        .toList();
    return CapabilitySuccess(lines.join('\n'));
  }

  @override
  Future<CapabilityResult> toggleSkill(String name, bool enabled) async {
    final r = await _skills.setSkillEnabled(name, enabled);
    return r.ok
        ? CapabilitySuccess('已${enabled ? '启用' : '停用'}技能：$name')
        : CapabilityFailure(r.error ?? '切换技能失败');
  }

  @override
  Future<CapabilityResult> removeSkill(String name) async {
    final r = await _skills.removeSkill(name);
    return r.ok
        ? CapabilitySuccess('已卸载技能：$name')
        : CapabilityFailure(r.error ?? '卸载技能失败');
  }

  @override
  Future<CapabilityResult> listMcpServers() async {
    final servers = await _mcp.listServers();
    if (servers.isEmpty) {
      return const CapabilitySuccess('当前没有已连接的 MCP 服务器');
    }
    final lines = servers
        .map((s) => '- ${s.name} (${s.transport}) ${s.url}')
        .toList();
    return CapabilitySuccess(lines.join('\n'));
  }

  @override
  Future<CapabilityResult> disconnectMcp(String name) async {
    final r = await _mcp.deleteServer(name);
    return r.ok
        ? CapabilitySuccess('已断开 MCP 服务器：$name')
        : CapabilityFailure(r.error ?? '断开 MCP 失败');
  }

  @override
  Future<CapabilityResult> listConnectedAccounts() async {
    final gh = GitHubAuth(clientId: '');
    final connected = await gh.isConnected();
    final login = connected ? await gh.readLogin() : '';
    return CapabilitySuccess(
      connected
          ? 'GitHub: 已连接${login.isNotEmpty ? ' ($login)' : ''}'
          : 'GitHub: 未连接',
    );
  }

  @override
  Future<CapabilityResult> searchMarketplace(String query) async =>
      const CapabilityFailure('在线插件市场检索接口尚未配置');

  @override
  Future<CapabilityResult> listMcpResources(String serverName) async =>
      const CapabilityFailure('MCP Resources 读取协议尚未接入');

  @override
  Future<CapabilityResult> readMcpResource(String serverName, String uri) async =>
      const CapabilityFailure('MCP Resources 读取协议尚未接入');
}

/// 会话与记忆真实宿主实现：对接 [SessionStore]。
class DeviceSessionMemoryCapability implements SessionMemoryCapability {
  DeviceSessionMemoryCapability({required this.workspaceRoot});

  final String workspaceRoot;

  SessionStore get _store => SessionStore(workspaceRoot: workspaceRoot);

  @override
  Future<CapabilityResult> listSessions() async {
    final list = await _store.listSessions();
    if (list.isEmpty) {
      return const CapabilitySuccess('当前工作区暂无会话');
    }
    final lines = list
        .map((s) => '${s.id} [${s.archived ? 'archived' : 'active'}] ${s.title}')
        .toList();
    return CapabilitySuccess(lines.join('\n'));
  }

  @override
  Future<CapabilityResult> searchSessions(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const CapabilityFailure('query 不能为空');
    final list = await _store.listSessions();
    final hits = <String>[];
    for (final s in list) {
      if (s.title.toLowerCase().contains(q)) {
        hits.add('${s.id}: ${s.title}');
        continue;
      }
      final msgs = await _store.loadMessages(s.id);
      for (final m in msgs) {
        final content = (m['text'] ?? m['content'] ?? '').toString();
        if (content.toLowerCase().contains(q)) {
          final snippet = content.length > 100 ? '${content.substring(0, 100)}…' : content;
          hits.add('${s.id} (${s.title}): $snippet');
          break;
        }
      }
      if (hits.length >= 15) break;
    }
    return CapabilitySuccess(
      hits.isEmpty ? '未找到匹配会话：$query' : hits.join('\n'),
    );
  }

  @override
  Future<CapabilityResult> readTranscript(String sessionId) async {
    final msgs = await _store.loadMessages(sessionId);
    if (msgs.isEmpty) {
      return CapabilityFailure('会话无内容或不存在：$sessionId');
    }
    final lines = msgs.take(60).map((m) {
      final role = m['role'] ?? 'msg';
      final text = (m['text'] ?? m['content'] ?? '').toString();
      return '[$role] $text';
    }).toList();
    return CapabilitySuccess(lines.join('\n'));
  }

  @override
  Future<CapabilityResult> renameSession(String sessionId, String title) async {
    final ok = await _store.renameSession(sessionId, title);
    return ok
        ? CapabilitySuccess('已将会话 $sessionId 重命名为：$title')
        : CapabilityFailure('重命名会话失败：$sessionId');
  }

  @override
  Future<CapabilityResult> archiveSession(String sessionId) async {
    final ok = await _store.toggleArchive(sessionId);
    return ok
        ? CapabilitySuccess('已切换会话归档状态：$sessionId')
        : CapabilityFailure('归档会话失败：$sessionId');
  }

  @override
  Future<CapabilityResult> forkSession(String sessionId) async =>
      const CapabilityFailure('会话分叉尚未挂载至后台执行面');

  @override
  Future<CapabilityResult> compactNow() async =>
      const CapabilityFailure('请通过会话顶栏触发显式上下文压缩');

  @override
  Future<CapabilityResult> listMemories() async =>
      const CapabilityFailure('请通过全局记忆页或 read_file(MEMORY.md) 查看');

  @override
  Future<CapabilityResult> deleteMemory(String memoryId) async =>
      const CapabilityFailure('请通过全局记忆页手动删除');

  @override
  Future<CapabilityResult> upsertArtifact(String name, String content) async =>
      const CapabilityFailure('请用 write_file 写入工作区并预览');
}
