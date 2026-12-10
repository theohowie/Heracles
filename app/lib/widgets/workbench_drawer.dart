// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 右侧功能侧边栏（仿 VS Code 工作台入口）：
// · 左侧边栏管「菜单与会话」；右侧边栏管「功能工具入口」：
//   子智能体（含实时子代理列表，点击直接进入全屏子会话页）· 文件 · 浏览器 · 终端 · Git 提交管理；
// · 严格遵守两级字号（kTitleSize = 21 / kBodySize = 15），无说明性标语。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import 'subagent_card.dart';

class WorkbenchDrawer extends StatelessWidget {
  const WorkbenchDrawer({
    super.key,
    required this.liveSubAgents,
    required this.onOpenSubAgent,
    required this.onOpenMultiAgentSettings,
    required this.onOpenFiles,
    required this.onOpenBrowser,
    required this.onOpenTerminal,
    required this.onOpenGit,
    this.workspaceName,
    this.gitBranch,
  });

  final ValueListenable<List<SubAgentRunItem>> liveSubAgents;
  final void Function(SubAgentRunItem item) onOpenSubAgent;
  final VoidCallback onOpenMultiAgentSettings;
  final VoidCallback onOpenFiles;
  final VoidCallback onOpenBrowser;
  final VoidCallback onOpenTerminal;
  final VoidCallback onOpenGit;
  final String? workspaceName;
  final String? gitBranch;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Drawer(
      key: const Key('workbench-end-drawer'),
      backgroundColor: h.bg,
      elevation: 0,
      width: MediaQuery.sizeOf(context).width.clamp(280.0, 332.0),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            HSpace.lg,
            HSpace.md,
            HSpace.lg,
            HSpace.lg,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: HSpace.md),
              child: Text(
                tr('工作台'),
                style: TextStyle(
                  fontSize: kTitleSize,
                  fontWeight: FontWeight.w700,
                  color: h.text,
                ),
              ),
            ),

            // 1. 子智能体（含实时/最近子代理列表，点击直达全屏子会话页）
            ValueListenableBuilder<List<SubAgentRunItem>>(
              valueListenable: liveSubAgents,
              builder: (context, items, _) {
                final runningCount = items.where((e) => e.running).length;
                final trailingLabel = items.isEmpty
                    ? null
                    : (runningCount > 0
                        ? '$runningCount/${items.length}'
                        : '${items.length}');
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _WorkbenchTile(
                      key: const Key('workbench-entry-subagents'),
                      icon: Icons.hub_outlined,
                      title: tr('子智能体'),
                      trailing: trailingLabel,
                      onTap: () {
                        Navigator.of(context).pop();
                        if (items.isNotEmpty) {
                          onOpenSubAgent(items.last);
                        } else {
                          onOpenMultiAgentSettings();
                        }
                      },
                    ),
                    if (items.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          left: HSpace.md,
                          bottom: HSpace.sm,
                        ),
                        child: Column(
                          children: [
                            for (final item in items)
                              GestureDetector(
                                key: ValueKey<String>(
                                  'workbench-subagent-${item.id}',
                                ),
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  Navigator.of(context).pop();
                                  onOpenSubAgent(item);
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(top: HSpace.xs),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: HSpace.sm + 2,
                                    vertical: HSpace.sm,
                                  ),
                                  decoration: BoxDecoration(
                                    color: h.surfaceAlt,
                                    borderRadius: BorderRadius.circular(
                                      HRadius.md,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        item.roleLabel,
                                        style: TextStyle(
                                          fontSize: kBodySize,
                                          fontWeight: FontWeight.w600,
                                          color: h.text,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: kBodySize,
                                            color: h.textDim,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      if (item.running)
                                        SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: h.textDim,
                                          ),
                                        )
                                      else
                                        Icon(
                                          item.ok
                                              ? Icons.check_rounded
                                              : Icons.close_rounded,
                                          size: 16,
                                          color: item.ok ? h.textDim : h.accent,
                                        ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: h.textFaint,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),

            // 2. 文件
            _WorkbenchTile(
              key: const Key('workbench-entry-files'),
              icon: Icons.folder_outlined,
              title: tr('文件'),
              trailing: workspaceName,
              onTap: () {
                Navigator.of(context).pop();
                onOpenFiles();
              },
            ),

            // 3. 浏览器
            _WorkbenchTile(
              key: const Key('workbench-entry-browser'),
              icon: Icons.language_rounded,
              title: tr('浏览器'),
              onTap: () {
                Navigator.of(context).pop();
                onOpenBrowser();
              },
            ),

            // 4. 终端
            _WorkbenchTile(
              key: const Key('workbench-entry-terminal'),
              icon: Icons.terminal_rounded,
              title: tr('终端'),
              onTap: () {
                Navigator.of(context).pop();
                onOpenTerminal();
              },
            ),

            // 5. Git 提交管理
            _WorkbenchTile(
              key: const Key('workbench-entry-git'),
              icon: Icons.account_tree_outlined,
              title: tr('Git 提交管理'),
              trailing: (gitBranch != null && gitBranch!.trim().isNotEmpty)
                  ? gitBranch!.trim()
                  : null,
              onTap: () {
                Navigator.of(context).pop();
                onOpenGit();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkbenchTile extends StatelessWidget {
  const _WorkbenchTile({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.md),
              ),
              child: Icon(icon, size: 19, color: h.text),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w500,
                  color: h.text,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailing != null && trailing!.isNotEmpty) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 108),
                child: Text(
                  trailing!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            ],
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 18, color: h.textFaint),
          ],
        ),
      ),
    );
  }
}
