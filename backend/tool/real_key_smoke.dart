// **真 Key 冒烟（B1 / E4 证据生成器）** —— 一条命令跑通"表格 → 成表 + 报告"。
//
// ## 为什么有这个脚本
//
// 发布阻断项 B1 是"**真 Key 零验证**"：tools 形状、提示词、provider 装配都改过，
// 但一次真实请求都没跑过。人工跑 App 复验成本高、证据也不统一。这个脚本把
// 同一件事变成**一条命令 + 一份可粘贴的脱敏证据**：
//
// ```bash
// cd backend
// dart run tool/real_key_smoke.dart \
//   --base-url https://api.deepseek.com/v1 --model deepseek-chat --api-key sk-xxx
// # 或：HERACLES_CLI_BASE_URL / HERACLES_CLI_MODEL / HERACLES_CLI_API_KEY
// ```
//
// ## 它做什么（固定场景，不靠模型自觉）
//
// 1. 在系统临时目录造一个工作区，写死 `sales.csv`（已知答案：华东 300、华南 50、合计 350）；
// 2. 用**真实 HTTP**、真实工具表跑一个任务：算合计 → `write_table` 出 xlsx → `write_data_report` 出 md；
// 3. **自己核对产物**（不看模型怎么说）：xlsx 回读后的分组值、报告里是否含 350；
// 4. 打印一段**脱敏证据**（端点只留 scheme+host、Key 一律不出现、工具调用序列、文件大小与指纹）。
//
// 退出码：0 = 通过；1 = 失败（附原因）；2 = 参数缺失。
//
// ## 注意
//
// · 不写任何工作区之外的文件（临时目录默认删掉，`--keep` 保留以便人工查看）；
// · 端点只打印 `scheme://host[:port]`，**不打印 path/query/Key**（对齐 GATE-SEC-01）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:heracles_backend/src/capability/local_workspace_capability.dart';

const _csv = '区域,金额\n华东,100\n华东,200\n华南,50\n';

Future<void> main(List<String> args) async {
  String opt(String name, String env) {
    final i = args.indexOf('--$name');
    if (i >= 0 && i + 1 < args.length) return args[i + 1];
    return Platform.environment[env] ?? '';
  }

  final baseUrl = opt('base-url', 'HERACLES_CLI_BASE_URL');
  final apiKey = opt('api-key', 'HERACLES_CLI_API_KEY');
  final model = opt('model', 'HERACLES_CLI_MODEL');
  final keep = args.contains('--keep');

  if (args.contains('--selftest')) {
    exit(_selfTest());
  }

  if (baseUrl.isEmpty || apiKey.isEmpty || model.isEmpty) {
    stderr.writeln('缺少 --base-url / --api-key / --model（或环境变量 HERACLES_CLI_*）。');
    exit(2);
  }

  final dir = Directory.systemTemp.createTempSync('heracles-smoke-');
  final root = dir.absolute.path;
  File('$root/sales.csv').writeAsStringSync(_csv);

  stdout.writeln('工作区：$root');
  stdout.writeln('端点：${_redactUrl(baseUrl)}  模型：$model');
  stdout.writeln('任务：分析 sales.csv 的分组合计 → write_table 出 out.xlsx → write_data_report 出 report.md');
  stdout.writeln('');

  final caps = Capabilities(workspace: LocalWorkspaceCapability(root));
  final agent = HeraclesAgent(
    config: BackendConfig(
      apiKey: apiKey,
      modelName: model,
      baseUrl: baseUrl,
    ),
    capabilities: caps,
    options: const RunOptions(
      maxTurns: 12,
      maxToolCalls: 12,
      // 只写工作区，不需要 shell/APK ⇒ workspaceAuto 足够；
      // 且没有 askGate ⇒ 破坏性操作会被 fail-closed 拒绝（不会误伤）。
      approvalMode: ApprovalMode.workspaceAuto,
    ),
  );

  final tools = <String>[];
  final failed = <String>[];
  String? failure;

  const task = '请按步骤做完这件事，不要跳步：\n'
      '1) 用 analyze_table 对 sales.csv 做 group_by（分组列 区域，数值列 金额，agg=sum），确认合计；\n'
      '2) 用 write_table 把同一分析直接写成 out.xlsx（**不要手抄数字**）；\n'
      '3) 用 write_data_report 把同一分析写成 report.md（sections 里放一个 group_by，合计为 350）；\n'
      '4) 最后用一两句话汇报你做了什么。';

  try {
    await for (final ev in agent.run(task)) {
      switch (ev) {
        case HeraclesToolRequested(:final toolName):
          tools.add(toolName);
          stdout.writeln('  → $toolName');
        case HeraclesToolFinished(:final toolName, :final isError):
          if (isError) {
            failed.add(toolName);
            stdout.writeln('  ✗ $toolName 失败');
          }
        case HeraclesFinished():
          break;
        case HeraclesFailed(:final reason):
          failure = reason;
        default:
          break;
      }
    }
  } catch (e) {
    failure = '$e';
  }

  // ---------- 自己核对产物（不看模型怎么说） ----------
  final problems = <String>[];
  final xlsx = File('$root/out.xlsx');
  final report = File('$root/report.md');

  if (failure != null) problems.add('运行失败：$failure');
  problems.addAll(verifyArtifacts(root));

  // ---------- 脱敏证据 ----------
  final xlsxSize = xlsx.existsSync() ? '${xlsx.lengthSync()}' : '0';
  final xlsxFnv = xlsx.existsSync() ? _fnv(xlsx.readAsBytesSync()) : '—';
  final mdSize = report.existsSync() ? '${report.lengthSync()}' : '0';
  final mdFnv = report.existsSync()
      ? _fnv(utf8.encode(report.readAsStringSync()))
      : '—';

  stdout.writeln('');
  stdout.writeln('── E4 证据（脱敏，可直接贴进 WORKLOG）──');
  stdout.writeln('· 时间：${DateTime.now().toIso8601String()}');
  stdout.writeln(
      '· 端点：${_redactUrl(baseUrl)}（provider 类别：OpenAI 兼容）');
  stdout.writeln('· 模型：$model');
  stdout.writeln(
      '· 工具调用序列：${tools.isEmpty ? '（无）' : tools.join(' → ')}');
  if (failed.isNotEmpty) {
    stdout.writeln('· 失败工具：${failed.join(', ')}');
  }
  stdout.writeln('· out.xlsx：$xlsxSize 字节 / FNV $xlsxFnv');
  stdout.writeln('· report.md：$mdSize 字节 / FNV $mdFnv');

  stdout.writeln('');
  if (problems.isEmpty) {
    stdout.writeln('结论：✅ 通过（真实 provider 跑通「分析 → 成表 → 报告」，产物已回读核对）');
  } else {
    stdout.writeln('结论：❌ 失败');
    for (final p in problems) {
      stdout.writeln('  · $p');
    }
  }

  if (!keep) {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // 清理失败不影响结论，只是留个目录
    }
  } else {
    stdout.writeln('（--keep：工作区保留在 $root）');
  }
  exit(problems.isEmpty ? 0 : 1);
}

/// **产物核对**（纯逻辑，可单测）：xlsx 分组值必须是 300/50，报告必须含 350。
///
/// 返回空列表 = 通过。**不看模型怎么说**，只看文件内容 —— 这是本脚本的核心价值。
List<String> verifyArtifacts(String root) {
  final problems = <String>[];
  final xlsx = File('$root/out.xlsx');
  final report = File('$root/report.md');

  if (!xlsx.existsSync()) {
    problems.add('out.xlsx 没生成（模型可能用了别的工具/路径）');
  } else {
    try {
      final back = TableData.parseXlsx(xlsx.readAsBytesSync());
      final byRegion = <String, String>{
        for (final r in back.rows) r.first: r.length > 1 ? r[1] : '',
      };
      if (byRegion['华东'] != '300') {
        problems.add('out.xlsx 里华东合计应为 300，实际 ${byRegion['华东'] ?? '（缺）'}');
      }
      if (byRegion['华南'] != '50') {
        problems.add('out.xlsx 里华南合计应为 50，实际 ${byRegion['华南'] ?? '（缺）'}');
      }
    } catch (e) {
      problems.add('out.xlsx 读不回来（不是合法 xlsx）：$e');
    }
  }

  if (!report.existsSync()) {
    problems.add('report.md 没生成');
  } else if (!report.readAsStringSync().contains('350')) {
    problems.add('report.md 里没有合计 350');
  }
  return problems;
}

/// `--selftest`：不联网，用**正确**与**错误**两份产物各跑一次核对，
/// 证明"通过分支"和"失败分支"都不是空跑（否则冒烟脚本自己可能是假的）。
int _selfTest() {
  final dir = Directory.systemTemp.createTempSync('heracles-smoke-selftest-');
  final root = dir.absolute.path;
  try {
    // 正确产物
    File('$root/out.xlsx').writeAsBytesSync(buildTableXlsx(
      const ['区域', 'sum(金额)', '非空行数'],
      const [
        ['华东', '300', '2'],
        ['华南', '50', '1'],
      ],
    ));
    File('$root/report.md').writeAsStringSync('合计 350\n');
    final okProblems = verifyArtifacts(root);
    if (okProblems.isNotEmpty) {
      stderr.writeln('selftest ✗：正确产物被判失败 → $okProblems');
      return 1;
    }

    // 错误产物：数值被抄错 + 报告缺合计
    File('$root/out.xlsx').writeAsBytesSync(buildTableXlsx(
      const ['区域', 'sum(金额)'],
      const [
        ['华东', '299'],
        ['华南', '50'],
      ],
    ));
    File('$root/report.md').writeAsStringSync('这里没有那个数\n');
    final badProblems = verifyArtifacts(root);
    if (badProblems.length < 2) {
      stderr.writeln('selftest ✗：错误产物应报至少 2 项，实际 $badProblems');
      return 1;
    }
    stdout.writeln(
        'selftest ✅：正确产物通过、错误产物被拦（${badProblems.length} 项）');
    return 0;
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// 只留 scheme://host[:port] —— **绝不**打印 path / query / Key（GATE-SEC-01）。
String _redactUrl(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.host.isEmpty) return '（无法解析的端点）';
  final port = uri.hasPort ? ':${uri.port}' : '';
  return '${uri.scheme}://${uri.host}$port';
}

/// 32 位 FNV-1a —— 只为"两次跑的是同一份字节"留下可比较的指纹，不是安全哈希。
String _fnv(List<int> bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h = (h ^ b) & 0xffffffff;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}
