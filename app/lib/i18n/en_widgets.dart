/// `app/lib/widgets/**` 的英文词条。
///
/// **归属：前端组件线（fe-ix）**。别人不要往这里加。
///
/// 规则：
/// - key = 代码里的中文原文，**逐字一致**（含全角标点、空格、`…`）。
/// - 只放**用户可见**的文案；注释、日志、debugPrint、异常技术细节不翻。
/// - 技术名词保留原样：MCP / JSONL / append-only / BYOK / PRoot / token / diff / commit。
/// - 缺失的条目在英文模式下会退回中文（安全回退），所以可以分批补。
library;

Map<String, String> get enWidgets => const <String, String>{
      // ---- 子智能体栏 / 通知 ----
      '操作失败 {err}': 'Action failed: {err}',
      '无法读取任务详情，请重新打开会话。': 'Unable to load task details; please reopen the chat.',
      '卸载「{name}」': 'Uninstall "{name}"',
      '同时清除该功能数据': 'Also clear feature data',
      '卸载': 'Uninstall',
      '导入声明式功能清单': 'Import feature JSON',
      '粘贴 JSON 清单': 'Paste JSON manifest',
      '解析并试用': 'Parse & try',
      'JSON 格式无效': 'Invalid JSON',
      '{name} · 偏好': '{name} · Preferences',
      '「{name}」的配置与已保存的 API Key 都会被清除，无法恢复。':
          'Configuration and saved API key for "{name}" will be removed and cannot be undone.',
      '(未命名)': '(Unnamed)',
      // ---- 通用组件高频词条 ----
      '允许一次': 'Allow once',
      '始终允许': 'Always allow',
      '拒绝': 'Deny',
      '审批': 'Approval',
      '发送': 'Send',
      '停止': 'Stop',
      '排队': 'Queue',
      '插队': 'Interject',
      '工作区': 'Workspace',
      '终端': 'Terminal',
      '沙箱': 'Sandbox',
      '手机': 'Phone',
      '选择分支': 'Select branch',
      '连接 GitHub': 'Connect GitHub',
      '复制': 'Copy',
      '展开': 'Expand',
      '收起': 'Collapse',
      '清空': 'Clear',
      '导出': 'Export',
      '分享': 'Share',
      '保存': 'Save',
      '编辑': 'Edit',
      '详情': 'Details',
    };
