// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **后台长任务进程管理能力**（纯 Dart，对标 Codex 交互式后台终端）。
//
// 支持 start / list / read / send / stop，带每进程有界输出缓冲与统一 kill 清理。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'capabilities.dart';

abstract class ProcessManagerCapability {
  Future<CapabilityResult> startProcess(String command, {String? workingDirectory});
  Future<CapabilityResult> listProcesses();
  Future<CapabilityResult> readOutput(String processId, {int tailLines = 80});
  Future<CapabilityResult> sendInput(String processId, String input);
  Future<CapabilityResult> stopProcess(String processId);
}

class _ManagedProcess {
  _ManagedProcess({
    required this.id,
    required this.command,
    required this.process,
  });

  final String id;
  final String command;
  final Process process;
  final ListQueue<String> lines = ListQueue<String>();
  bool exited = false;
  int? exitCode;

  static const int maxLines = 300;

  void append(String chunk) {
    for (final line in chunk.split('\n')) {
      final t = line.trimRight();
      if (t.isEmpty) continue;
      if (lines.length >= maxLines) lines.removeFirst();
      lines.addLast(t);
    }
  }
}

/// 纯 Dart 进程管理器实现（安全复用系统 shell，支持后台常驻与实时日志读取）。
class LocalProcessManager implements ProcessManagerCapability {
  LocalProcessManager({this.defaultWorkingDirectory});

  final String? defaultWorkingDirectory;
  final Map<String, _ManagedProcess> _procs = <String, _ManagedProcess>{};
  int _seq = 0;

  @override
  Future<CapabilityResult> startProcess(
    String command, {
    String? workingDirectory,
  }) async {
    final cmd = command.trim();
    if (cmd.isEmpty) return const CapabilityFailure('command 不能为空');
    final id = 'proc-${++_seq}';
    try {
      final isWin = Platform.isWindows;
      final proc = await Process.start(
        isWin ? 'cmd.exe' : '/bin/sh',
        isWin ? <String>['/c', cmd] : <String>['-c', cmd],
        workingDirectory: workingDirectory ?? defaultWorkingDirectory,
      );
      final managed = _ManagedProcess(id: id, command: cmd, process: proc);
      _procs[id] = managed;
      proc.stdout.transform(utf8.decoder).listen(managed.append, onError: (_) {});
      proc.stderr.transform(utf8.decoder).listen(
            (s) => managed.append('[stderr] $s'),
            onError: (_) {},
          );
      unawaited(
        proc.exitCode.then((code) {
          managed.exited = true;
          managed.exitCode = code;
        }),
      );
      return CapabilitySuccess(
        '已启动后台进程 $id (pid=${proc.pid})：$cmd',
        metadata: <String, dynamic>{'process_id': id, 'pid': proc.pid},
      );
    } catch (e) {
      return CapabilityFailure('启动后台进程失败：$e');
    }
  }

  @override
  Future<CapabilityResult> listProcesses() async {
    if (_procs.isEmpty) {
      return const CapabilitySuccess('当前没有后台进程');
    }
    final lines = _procs.values.map((p) {
      final state = p.exited ? 'exited(${p.exitCode})' : 'running';
      return '${p.id} [$state] pid=${p.process.pid} cmd=${p.command}';
    }).toList();
    return CapabilitySuccess(lines.join('\n'));
  }

  @override
  Future<CapabilityResult> readOutput(String processId, {int tailLines = 80}) async {
    final p = _procs[processId.trim()];
    if (p == null) return CapabilityFailure('未找到进程：$processId');
    final list = p.lines.toList(growable: false);
    final start = (list.length - tailLines).clamp(0, list.length);
    final slice = list.sublist(start);
    final header = p.exited
        ? '[${p.id} 已退出 exitCode=${p.exitCode}]'
        : '[${p.id} 运行中 pid=${p.process.pid}]';
    return CapabilitySuccess(
      slice.isEmpty ? '$header\n（暂无输出）' : '$header\n${slice.join('\n')}',
    );
  }

  @override
  Future<CapabilityResult> sendInput(String processId, String input) async {
    final p = _procs[processId.trim()];
    if (p == null) return CapabilityFailure('未找到进程：$processId');
    if (p.exited) return CapabilityFailure('进程 $processId 已退出，无法写入 stdin');
    try {
      p.process.stdin.writeln(input);
      await p.process.stdin.flush();
      return CapabilitySuccess('已向 $processId 发送输入');
    } catch (e) {
      return CapabilityFailure('写入 stdin 失败：$e');
    }
  }

  @override
  Future<CapabilityResult> stopProcess(String processId) async {
    final p = _procs[processId.trim()];
    if (p == null) return CapabilityFailure('未找到进程：$processId');
    if (p.exited) return CapabilitySuccess('进程 $processId 早已退出（exitCode=${p.exitCode}）');
    final killed = p.process.kill(ProcessSignal.sigterm);
    if (!killed) p.process.kill(ProcessSignal.sigkill);
    return CapabilitySuccess('已停止进程 $processId');
  }

  Future<void> disposeAll() async {
    for (final p in _procs.values) {
      if (!p.exited) p.process.kill(ProcessSignal.sigterm);
    }
    _procs.clear();
  }
}
