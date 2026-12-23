// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **GitHub Issue / Pull Request 纯 Dart 客户端**（零 Flutter 依赖）。
//
// 安全红线：Token 只放 `Authorization` 请求头，绝不进入异常或日志。
library;

import 'package:dio/dio.dart';

import '../capability/capabilities.dart';

String _redactToken(String raw, String token) {
  var s = raw;
  if (token.isNotEmpty) s = s.replaceAll(token, '***');
  return s.replaceAll(
    RegExp(r'(ghp_[A-Za-z0-9]{10,}|github_pat_[A-Za-z0-9_]{10,}|Bearer\s+[A-Za-z0-9._-]{8,})'),
    '***',
  );
}

class GitHubPrClient {
  GitHubPrClient({
    required this.token,
    this.apiBase = 'https://api.github.com',
    Dio? dio,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
              ),
            );

  final String token;
  final String apiBase;
  final Dio _dio;

  Map<String, String> get _headers => <String, String>{
        'Authorization': 'Bearer ${token.trim()}',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      };

  Future<CapabilityResult> listPullRequests({
    required String owner,
    required String repo,
    String state = 'open',
  }) async {
    if (token.trim().isEmpty) return const CapabilityFailure('GitHub Token 未配置');
    final url = '$apiBase/repos/$owner/$repo/pulls?state=$state&per_page=20';
    try {
      final resp = await _dio.get<dynamic>(url, options: Options(headers: _headers));
      final list = resp.data;
      if (list is! List) return const CapabilityFailure('GitHub PR 响应格式异常');
      final lines = list.whereType<Map>().map((m) {
        final num = m['number'];
        final title = m['title'];
        final st = m['state'];
        return '#$num [$st] $title';
      }).toList();
      return CapabilitySuccess(
        lines.isEmpty ? '暂无 Pull Request' : lines.join('\n'),
        metadata: <String, dynamic>{'count': lines.length},
      );
    } on DioException catch (e) {
      return CapabilityFailure(
        '获取 PR 列表失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${_redactToken(e.message ?? e.type.name, token.trim())}',
      );
    }
  }

  Future<CapabilityResult> createPullRequest({
    required String owner,
    required String repo,
    required String title,
    required String head,
    required String base,
    String body = '',
  }) async {
    if (token.trim().isEmpty) return const CapabilityFailure('GitHub Token 未配置');
    final url = '$apiBase/repos/$owner/$repo/pulls';
    try {
      final resp = await _dio.post<dynamic>(
        url,
        data: <String, dynamic>{
          'title': title.trim(),
          'head': head.trim(),
          'base': base.trim(),
          'body': body,
        },
        options: Options(headers: _headers),
      );
      final data = resp.data;
      if (data is Map) {
        return CapabilitySuccess(
          '已创建 PR #${data['number']}：${data['html_url']}',
          metadata: <String, dynamic>{
            'number': data['number'],
            'url': data['html_url'],
          },
        );
      }
      return const CapabilityFailure('创建 PR 响应格式异常');
    } on DioException catch (e) {
      return CapabilityFailure(
        '创建 PR 失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${_redactToken(e.message ?? e.type.name, token.trim())}',
      );
    }
  }

  Future<CapabilityResult> listIssues({
    required String owner,
    required String repo,
    String state = 'open',
  }) async {
    if (token.trim().isEmpty) return const CapabilityFailure('GitHub Token 未配置');
    final url = '$apiBase/repos/$owner/$repo/issues?state=$state&per_page=20';
    try {
      final resp = await _dio.get<dynamic>(url, options: Options(headers: _headers));
      final list = resp.data;
      if (list is! List) return const CapabilityFailure('GitHub Issue 响应格式异常');
      final lines = list
          .whereType<Map>()
          .where((m) => m['pull_request'] == null)
          .map((m) => '#${m['number']} [${m['state']}] ${m['title']}')
          .toList();
      return CapabilitySuccess(
        lines.isEmpty ? '暂无 Issue' : lines.join('\n'),
        metadata: <String, dynamic>{'count': lines.length},
      );
    } on DioException catch (e) {
      return CapabilityFailure(
        '获取 Issue 列表失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${_redactToken(e.message ?? e.type.name, token.trim())}',
      );
    }
  }

  Future<CapabilityResult> commentIssue({
    required String owner,
    required String repo,
    required int issueNumber,
    required String body,
  }) async {
    if (token.trim().isEmpty) return const CapabilityFailure('GitHub Token 未配置');
    final url = '$apiBase/repos/$owner/$repo/issues/$issueNumber/comments';
    try {
      final resp = await _dio.post<dynamic>(
        url,
        data: <String, dynamic>{'body': body},
        options: Options(headers: _headers),
      );
      final data = resp.data;
      if (data is Map) {
        return CapabilitySuccess('已回复 #$issueNumber：${data['html_url']}');
      }
      return const CapabilityFailure('回复评论响应格式异常');
    } on DioException catch (e) {
      return CapabilityFailure(
        '回复 #$issueNumber 失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${_redactToken(e.message ?? e.type.name, token.trim())}',
      );
    }
  }

  Future<CapabilityResult> getPullRequestDiff({
    required String owner,
    required String repo,
    required int pullNumber,
  }) async {
    if (token.trim().isEmpty) return const CapabilityFailure('GitHub Token 未配置');
    final url = '$apiBase/repos/$owner/$repo/pulls/$pullNumber';
    try {
      final resp = await _dio.get<String>(
        url,
        options: Options(
          headers: <String, String>{
            ..._headers,
            'Accept': 'application/vnd.github.v3.diff',
          },
          responseType: ResponseType.plain,
        ),
      );
      final diff = resp.data ?? '';
      final clipped = diff.length > 12000
          ? '${diff.substring(0, 12000)}\n…（已截断，原长 ${diff.length} 字符）'
          : diff;
      return CapabilitySuccess(clipped.isEmpty ? '（空 diff）' : clipped);
    } on DioException catch (e) {
      return CapabilityFailure(
        '获取 PR diff 失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${_redactToken(e.message ?? e.type.name, token.trim())}',
      );
    }
  }

  Future<CapabilityResult> listCiRuns({
    required String owner,
    required String repo,
  }) async {
    if (token.trim().isEmpty) return const CapabilityFailure('GitHub Token 未配置');
    final url = '$apiBase/repos/$owner/$repo/actions/runs?per_page=10';
    try {
      final resp = await _dio.get<dynamic>(url, options: Options(headers: _headers));
      final data = resp.data;
      final runs = data is Map ? data['workflow_runs'] : null;
      if (runs is! List) return const CapabilityFailure('CI runs 响应格式异常');
      final lines = runs.whereType<Map>().map((m) {
        return '#${m['id']} [${m['status']}/${m['conclusion'] ?? '-'}] '
            '${m['name']} (${m['head_branch']})';
      }).toList();
      return CapabilitySuccess(
        lines.isEmpty ? '暂无 CI 运行记录' : lines.join('\n'),
      );
    } on DioException catch (e) {
      return CapabilityFailure(
        '获取 CI 运行记录失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${_redactToken(e.message ?? e.type.name, token.trim())}',
      );
    }
  }
}
