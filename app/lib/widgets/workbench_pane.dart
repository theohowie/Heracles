// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 平板端内嵌工作台面板：直接承载 5 大工具内容（文件 / 浏览器 / 终端 / Git / 团队），
// 支持顶部一键切换、与中间对话区互换位置（swap）以及收起。
// 严格遵守两级字号（kTitleSize / kBodySize），无说明性标语。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/pressable.dart';
import 'git_panel.dart';
import 'in_app_browser_sheet.dart';
import 'subagent_card.dart';
import 'terminal_sheet.dart';
import 'workspace_files_sheet.dart';

/// 平板工作台当前激活的工具标签。
enum WorkbenchTool {
  files,
  browser,
  terminal,
  git,
  subagents,
}

class WorkbenchPane extends StatelessWidget {
  const WorkbenchPane({
    super.key,
    required this.activeTool,
    required this.onSelectTool,
    required this.swapped,
    required this.onToggleSwap,
    required this.onClose,
    required this.liveSubAgents,
    required this.leadTitle,
    required this.leadModel,
    required this.leadRunning,
    required this.viewingSubAgentId,
    required this.sharedTasks,
    required this.sharedDone,
    required this.sharedActive,
    required this.sharedCancelled,
    required this.onSelectLead,
    required this.onOpenSubAgent,
    this.workspaceName,
    this.workspacePath,
  });

  final WorkbenchTool activeTool;
  final ValueChanged<WorkbenchTool> onSelectTool;
  final bool swapped;
  final VoidCallback onToggleSwap;
  final VoidCallback onClose;

  final ValueListenable<List<SubAgentRunItem>> liveSubAgents;
  final String leadTitle;
  final String leadModel;
  final bool leadRunning;
  final String? viewingSubAgentId;
  final List<String> sharedTasks;
  final int sharedDone;
  final int sharedActive;
  final Set<int> sharedCancelled;
  final VoidCallback onSelectLead;
  final void Function(SubAgentRunItem item) onOpenSubAgent;

  final String? workspaceName;
  final String? workspacePath;

  static const _tabs = <(WorkbenchTool, IconData, String)>[
    (WorkbenchTool.files, AppIcons.folder, '文件'),
    (WorkbenchTool.browser, Icons.language_rounded, '浏览器'),
    (WorkbenchTool.terminal, Icons.terminal_rounded, '终端'),
    (WorkbenchTool.git, Icons.account_tree_rounded, 'Git'),
    (WorkbenchTool.subagents, Icons.hub_outlined, '团队'),
  ];

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Material(
      key: const Key('workbench-embedded-pane'),
      color: h.bg,
      child: SafeArea(
        left: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(h),
            Divider(height: 1, thickness: 1, color: h.border),
            Expanded(child: _buildToolBody(h)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(Hue h) {
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (tool, icon, label) in _tabs) ...[
                    _ToolTabButton(
                      key: Key('workbench-tab-${tool.name}'),
                      h: h,
                      icon: icon,
                      tooltip: tr(label),
                      selected: activeTool == tool,
                      onTap: () => onSelectTool(tool),
                    ),
                    const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          _HeaderIconButton(
            key: const Key('workbench-swap-button'),
            h: h,
            icon: Icons.swap_horiz_rounded,
            tooltip: tr('与工作区互换位置'),
            active: swapped,
            onTap: onToggleSwap,
          ),
          const SizedBox(width: 4),
          _HeaderIconButton(
            key: const Key('workbench-close-button'),
            h: h,
            icon: Icons.close_rounded,
            tooltip: tr('收起工作台'),
            active: false,
            onTap: onClose,
          ),
        ],
      ),
    );
  }

  Widget _buildToolBody(Hue h) {
    switch (activeTool) {
      case WorkbenchTool.files:
        final path = workspacePath;
        if (path == null || path.isEmpty) {
          return _emptyWorkspace(h);
        }
        return WorkspaceFilesSheet(
          key: ValueKey('embedded-files-$path'),
          rootPath: path,
          workspaceName: workspaceName ?? tr('工作区'),
          onClose: onClose,
          embedded: true,
        );
      case WorkbenchTool.browser:
        return InAppBrowserSheet(
          key: const Key('embedded-browser'),
          onClose: onClose,
          embedded: true,
        );
      case WorkbenchTool.terminal:
        return TerminalPane(
          key: ValueKey('embedded-terminal-${workspacePath ?? ''}'),
          workdir: workspacePath,
        );
      case WorkbenchTool.git:
        final path = workspacePath;
        if (path == null || path.isEmpty) {
          return _emptyWorkspace(h);
        }
        return GitPanelPane(
          key: ValueKey('embedded-git-$path'),
          workspacePath: path,
        );
      case WorkbenchTool.subagents:
        return SubAgentTeamPane(
          liveItems: liveSubAgents,
          leadTitle: leadTitle,
          leadModel: leadModel,
          leadRunning: leadRunning,
          viewingSubAgentId: viewingSubAgentId,
          sharedTasks: sharedTasks,
          sharedDone: sharedDone,
          sharedActive: sharedActive,
          sharedCancelled: sharedCancelled,
          onSelectLead: onSelectLead,
          onSelect: onOpenSubAgent,
        );
    }
  }

  Widget _emptyWorkspace(Hue h) {
    return Center(
      child: Text(
        tr('请先选择工作区'),
        style: TextStyle(fontSize: kBodySize, color: h.textDim),
      ),
    );
  }
}

class _ToolTabButton extends StatelessWidget {
  const _ToolTabButton({
    super.key,
    required this.h,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final Hue h;
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        borderRadius: BorderRadius.circular(10),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? h.text : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 19,
                color: selected ? h.bg : h.textDim,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    super.key,
    required this.h,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onTap,
  });

  final Hue h;
  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        borderRadius: BorderRadius.circular(10),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? h.text : h.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 18,
                color: active ? h.bg : h.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
