// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **GitHub PR / Issue 工具**（单工具多动作，复用 [GitHubPrClient]）。
library;

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../git/github_pr_client.dart';
import '../../tools/tool_factory.dart';

/// 构建紧凑型 `github_pr` 工具。
List<Tool> buildGitHubPrTools(ToolFactory f, Capabilities caps) {
  final client = caps.githubPr is GitHubPrClient
      ? caps.githubPr as GitHubPrClient
      : null;
  return [
    f.build(
      name: 'github_pr',
      description: 'PR/Issue。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'list_prs',
              'create_pr',
              'get_pr_diff',
              'list_issues',
              'comment_issue',
              'list_ci_runs',
            ],
          },
          'owner': {'type': 'string'},
          'repo': {'type': 'string'},
          'title': {'type': 'string'},
          'head': {'type': 'string'},
          'base': {'type': 'string'},
          'body': {'type': 'string'},
          'issue_number': {'type': 'integer'},
        },
        'required': ['action', 'owner', 'repo'],
      },
      isAvailable: () => client != null,
      unavailableReason: '未连接 GitHub（请先在仓库连接中完成登录授权）',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        final owner = requireString(args, 'owner').trim();
        final repo = requireString(args, 'repo').trim();
        switch (action) {
          case 'list_prs':
            return client!.listPullRequests(owner: owner, repo: repo);
          case 'get_pr_diff':
            final num = optionalInt(args, 'issue_number');
            if (num == null) return const CapabilityFailure('缺少 issue_number');
            return client!.getPullRequestDiff(
              owner: owner,
              repo: repo,
              pullNumber: num,
            );
          case 'list_ci_runs':
            return client!.listCiRuns(owner: owner, repo: repo);
          case 'create_pr':
            return client!.createPullRequest(
              owner: owner,
              repo: repo,
              title: optionalString(args, 'title') ?? '',
              head: optionalString(args, 'head') ?? '',
              base: optionalString(args, 'base') ?? 'main',
              body: optionalString(args, 'body') ?? '',
            );
          case 'list_issues':
            return client!.listIssues(owner: owner, repo: repo);
          case 'comment_issue':
            final num = optionalInt(args, 'issue_number');
            if (num == null) return const CapabilityFailure('缺少 issue_number');
            return client!.commentIssue(
              owner: owner,
              repo: repo,
              issueNumber: num,
              body: optionalString(args, 'body') ?? '',
            );
          default:
            return CapabilityFailure('未知 github_pr action：$action');
        }
      },
    ),
  ];
}
