import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/message.dart';
import '../models/settings.dart';
import '../services/device_capabilities.dart';
import '../services/link_target.dart';
import '../theme/app_theme.dart';
import 'bw_approval.dart';
import 'file_preview.dart';
import 'math_tex_view.dart';
import 'image_viewer.dart';
import 'v04_tool_card.dart';
import '../theme/cupertino_kit.dart';

// ============================================================================
// 共享：步骤行的统一左侧几何（2026-10-23）
// ============================================================================

/// **步骤行的统一左侧几何**（用户报：「分析请求没和其他工具调用对齐」）。
///
/// ## 为什么要集中定义
///
/// 「分析请求」行（`stream_step.dart`）与工具调用行（本文件）是同一列里的
/// 两条日志，用户会**横向扫视**它们。此前两行各写各的几何，结果对不齐：
///
/// | 项 | 分析行（改前） | 工具行（改前） |
/// |---|---|---|
/// | 水平内边距 | 0 | `HSpace.sm`（8） |
/// | 左侧箭头 | 18 | 18 |
/// | 箭头后间距 | `HSpace.xs`（4） | `HSpace.xs`（4） |
/// | 状态图标 | 12（转圈）/ 14 | 14 |
/// | 图标后间距 | `HSpace.sm`（8） | **6** |
///
/// ⇒ 左起箭头差 8px、标题文字起点差 14px，一屏里两列日志左边缘参差，
/// 看着像渲染错。现在两个组件都从这里取值 —— **只有一套几何**，
/// 改一处两行一起变，不会再出现"各自微调后又不齐"。
///
/// ⚠️ 改这组值之前先确认**两处都跟着变**：这里是唯一真相源。
// ★ 展开箭头已退役（2026-10-26 用户令：所有工具行的展开箭头都
// 去掉、包括合并行的 > 与步骤行的 ∨，且全部行左侧对齐）。箭头槽
// 归零后，所有引用这两个常量的对齐点（分析行占位、展开明细缩进）
// 自动跟随左移，状态图标成一列 —— 行仍可点按展开明细，只是不画
// 箭头。常量保留是为让那套共享几何继续成立，不要删。
const double kStepRowArrowSize = 0.0;
const double kStepRowArrowGap = 0.0;
// ★ 全行统一几何（2026-10-26 用户三报对齐）：步骤行（StreamStepView）
// 与 PlainToolLine 早已是「图标 15 + 间距 8、标签起点 23、无横向
// 内边距」，唯独工具行（本文件）多带一层 HPad 8 且图标 14/间距 6，
// 合并行看着就比别的行多缩进一截 —— 三个常量对齐到步骤行口径：
// 图标左缘全在 0、标签全在 23。引用这套常量的分析行（chat_screen）
// 与展开明细缩进自动跟随。
const double kStepRowStatusSize = 15.0;
const double kStepRowStatusGap = 8.0;
const double kStepRowHPad = 0.0;
// 2026-12-01（用户要求：行间距收紧、统一）
const double kStepRowVPad = 2.0;

/// **工具名 → 人话**（2026-10-13，用户要求）。
///
/// ## 为什么需要
///
/// 用户原话：「生成的代码片段是直接展示到工作步骤里了，应该是
/// 直接显示：**正在修改文件代码**」。
///
/// 卡片标题原来直接渲 `call.tool`（`write_file` / `list_files`）——
/// 那是**给模型看的 schema 名**，不是给人看的。
/// 用户看到的应该是一句能读的动作描述。
///
/// ## 取名规则
///
/// 用**动词 + 对象**的中文短语，与 `FileTools.kt` 的 `description`
/// 语义一致（那里是给模型的正式描述，这里是给用户的短语）。
/// 未登记的工具名**原样回显** —— 宁可露出 schema 名，
/// 也不要编一个可能不准的中文说法（诚实优先）。
/// **工具行的显示名**：`动词 + 目标`（2026-10-22，对齐用户给的参考界面）。
///
/// 工具动词表 —— **唯一真相源**（2026-10-23 抽出）。
///
/// ## 三个字段各用在哪（别混）
///
/// | 字段 | 用途 | 例 |
/// |---|---|---|
/// | `run` / `done` | **单行标题**的动词（后面还会接目标路径/命令） | `读取了` + `app/lib/x.dart` |
/// | `summary` | **折叠行**的独立短语（不接目标） | `读取了文件` |
///
/// ⚠️ 为什么不共用一个字段：单行是「动词 + 目标」，折叠是「一句完整的话」。
/// 单行若写成 `读取了文件 app/lib/x.dart` 就重复啰嗦；折叠若只写 `读取了`
/// 就是半句话。**抽表时差点把已验收的单行措辞改坏**，所以这里显式分开。
({String run, String done, String summary}) toolVerbs(String tool) =>
    switch (tool) {
      'read_file' => (run: '正在读取', done: '读取了', summary: '读取了文件'),
      'list_files' => (
          run: '正在查看目录',
          done: '查看了目录',
          summary: '查看了目录'
        ),
      'find_files' => (run: '正在查找', done: '查找了', summary: '查找了文件'),
      'grep_files' => (run: '正在搜索', done: '搜索了', summary: '搜索了内容'),
      'write_file' => (run: '正在写入', done: '写入了', summary: '写入了文件'),
      'edit' => (run: '正在编辑', done: '编辑了', summary: '编辑了文件'),
      'apply_patch' => (
          run: '正在按补丁修改',
          done: '按补丁修改了',
          summary: '按补丁修改了文件'
        ),
      'mkdir' => (run: '正在创建目录', done: '创建了目录', summary: '创建了目录'),
      'delete_path' => (run: '正在删除', done: '删除了', summary: '删除了文件'),
      'move_path' => (run: '正在移动', done: '移动了', summary: '移动了文件'),
      'copy_path' => (run: '正在复制', done: '复制了', summary: '复制了文件'),
      'run_shell_command' => (
          run: '正在执行命令',
          done: '执行了命令',
          summary: '执行了命令'
        ),
      'web_fetch' => (run: '正在抓取网页', done: '抓取了网页', summary: '抓取了网页'),
      'web_search' => (
          run: '正在联网搜索',
          done: '联网搜索了',
          summary: '联网搜索了'
        ),
      'read_document' => (
          run: '正在读取文档',
          done: '读取了文档',
          summary: '读取了文档'
        ),
      'notify_user' => (
          run: '正在发送通知',
          done: '发送了通知',
          summary: '发送了通知'
        ),
      'check_device_state' => (
          run: '正在读取设备状态',
          done: '读取了设备状态',
          summary: '读取了设备状态'
        ),
      'write_todos' => (run: '正在更新待办', done: '更新了待办', summary: '更新了待办'),
      'ask_user' => (run: '正在向你提问', done: '向你提了问', summary: '向你提了问'),
      'save_memory' => (run: '正在记录', done: '记录了', summary: '记录了要点'),
      'create_pet_sprite' => (run: '正在绘制像素宠物', done: '创建了像素宠物', summary: '创建了像素宠物'),
      'build_apk' => (run: '正在构建 APK', done: '构建了 APK', summary: '构建了 APK'),
      'apk_decompile' => (
          run: '正在反编译',
          done: '反编译了',
          summary: '反编译了 APK'
        ),
      'apk_recompile' => (run: '正在重打包', done: '重打包了', summary: '重打包了 APK'),
      'apk_sign' => (run: '正在签名', done: '签名了', summary: '签名了 APK'),
      'install_apk' => (run: '正在安装', done: '安装了', summary: '安装了 APK'),
      'view_image' => (
          run: '正在查看一张图像',
          done: '查看了一张图像',
          summary: '查看了一张图像'
        ),
      'render_html_to_image' => (
          run: '正在渲染网页图片',
          done: '渲染了网页图片',
          summary: '渲染了网页图片'
        ),
      _ => (run: '正在调用 $tool', done: '调用了 $tool', summary: '调用了 $tool'),
    };

/// 一组**连续**工具调用压成一句话（折叠行的标题）。
///
/// ## 用户要求（原话）
///
/// > 「调用工具太多了，我往下翻全是调用工具，导致观感不好，所以要你做一个折叠。
/// >   就是默认是图片这样合并」
///
/// 参考形态：`>_ 执行了命令并已读取图片` —— 即**只讲做了什么**，
/// 不复述每个调用的路径/参数（那些展开后看）。
///
/// ## 归纳规则
///
/// · 按**首次出现顺序**取动词并去重（同一类只留一个，否则"读取了文件并读取了文件"）
/// · 1 类 ⇒ `读取了文件`
/// · 2 类 ⇒ `执行了命令并读取了图片`
/// · ≥3 类 ⇒ `执行了命令、查看了目录 等 5 项`（用**调用次数**收尾，不是类别数）
String toolGroupSummary(List<String> tools) {
  if (tools.isEmpty) return '没有工具调用';
  final phrases = <String>[];
  for (final t in tools) {
    final s = toolVerbs(t).summary;
    if (!phrases.contains(s)) phrases.add(s);
  }
  if (phrases.length == 1) return phrases.first;
  if (phrases.length == 2) return '${phrases[0]}并${phrases[1]}';
  return '${phrases[0]}，${phrases[1]}，${phrases[2]}等';
}

/// **一组连续工具调用的折叠行**（2026-10-23，用户要求"默认合并"）。
///
/// ## 长什么样
///
/// ```
/// ›  >_ 执行了命令并读取了图片                        3
/// ```
/// 左侧箭头可点（展开 ⇒ 逐条显示原来的工具行），中间 `>_` 图标 + 一句话摘要，
/// 右侧是**调用次数**（一眼知道合并了几条）。
///
/// ## 为什么单独一个 widget 而不是塞进 `ToolCallCard`
///
/// `ToolCallCard` 是**单条**调用的卡片（含参数/结果/展开正文）。折叠行只讲
/// "这一组做了什么"，两者数据形状不同；塞在一起会让那个已经有 900 行的
/// 组件再长一段条件分支，而它已经承担了 diff 统计/三态/复制按钮等职责。
///
/// ## 几何
///
/// 一律走 `kStepRow*`（与「分析/思考」行、单条工具行**同一套常量**）——
/// 用户此前专门报过"没和其他工具调用对齐"，对齐不能因为多一种行就破。
class ToolGroupRow extends StatelessWidget {
  const ToolGroupRow({
    super.key,
    required this.tools,
    required this.expanded,
    required this.onToggle,
    this.failed = false,
    this.running = false,
  });

  /// 这一组里每个调用的工具名（顺序 = 实际发生顺序）。
  final List<String> tools;

  /// 是否已展开。
  final bool expanded;

  final VoidCallback onToggle;

  /// 组里**只要有一条失败**就该传 true（由调用方判定，见 `chat_screen`）。
  ///
  /// 为什么由调用方给而不是在这里 `any`：这里只有工具名，没有状态；
  /// 名子里推不出成败（同一工具可能这次成、下次败）。
  final bool failed;

  /// 组里是否仍有工具正在执行（用于显示进行中转圈指示器）。
  final bool running;

  /// 构建工具分组折叠行。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final summary = toolGroupSummary(tools);
    final tone = failed ? HColors.errorOn(h.dark) : h.text;

    // 2026-11-08（用户反馈）：工具卡片上横滑会误开侧边栏。
    // 卡片自己认领横向拖动（什么都不做）：内层识别器在竞技场里胜出，
    // 抽屉的边缘拖动就抢不走这次滑动 —— 抽屉仍可从边缘正常拉出。
    return _ClaimHorizontalDrag(child: InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(HRadius.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kStepRowMinHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: kStepRowHPad,
            vertical: kStepRowVPad,
          ),
          child: Row(
            children: [
              if (running)
                SizedBox(
                  width: kStepRowStatusSize,
                  height: kStepRowStatusSize,
                  child: Center(
                    child: CupertinoActivityIndicator(
                      radius: 6,
                      color: h.text,
                    ),
                  ),
                )
              else
                Icon(
                  expanded
                      ? CupertinoIcons.chevron_up
                      : (tools.isNotEmpty && tools.every((t) => t == 'view_image')
                          ? AppIcons.eye
                          : AppIcons.terminal),
                  size: kStepRowStatusSize,
                  color: failed ? tone : h.textDim,
                ),
              const SizedBox(width: kStepRowStatusGap),
              Flexible(
                child: Text(
                  failed ? '$summary（含失败）' : summary,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w500,
                    color: tone,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
  }
}
/// ```
/// >_ 运行命令 · Find prompt insertion point
///    读取 app/lib/widgets/stream_step.dart
///    编辑 app/lib/widgets/stream_step.dart 1KB +8 −1
/// ```
/// 即：**动词**（运行/读取/编辑）+ **目标**（命令摘要/路径），而不是
/// 我们原来的「人话名词 + 成功 + N 个参数」（`查看目录文件 成功 · 1 个参数`）。
///
/// ## 为什么要改
///
/// 用户原话：「你看到我的工具调用是怎么写的展示嘛？你不要忽视这个啊」。
/// 原来的写法把"做了什么"藏在参数个数后面 —— 一屏十行全是
/// 「执行命令 成功 · 1 个参数」，看不出到底对**哪个文件**做了什么。
///
/// ## 状态怎么表达
///
/// 用**动词时态**而不是一个"成功"字样（参考界面就是这样）：
/// 运行中 → `正在读取 …`；结束后 → `读取了 …`；失败 → 末尾补 `失败`。
String toolCallLabel(String tool, Map<String, String> args,
    {required bool running, required bool failed}) {
  final v = toolVerbs(tool);
  final verb = running ? v.run : v.done;
  if (tool == 'view_image') {
    return failed ? '$verb（失败）' : verb;
  }

  // 目标：优先路径，其次命令/描述/模式
  final raw = (args['path'] ??
          args['command'] ??
          args['description'] ??
          args['pattern'] ??
          args['from'] ??
          args['projectDir'] ??
          '')
      .toString()
      .trim();
  var target = raw.replaceAll('\n', ' ');
  if (target.length > 48) target = '${target.substring(0, 48)}…';

  final head = target.isEmpty ? verb : '$verb $target';
  return failed ? '$head（失败）' : head;
}

/// 将内部工具名映射为面向用户的中文动作短语（未登记则原样返回）。
String friendlyToolName(String tool) => switch (tool) {
      'write_file' => '修改文件代码',
      'read_file' => '读取文件',
      'list_files' => '查看目录文件',
      // ★ 2026-10-19：补齐真实工具面（此前一大半露出 schema 名，用户看到的是
      //   `update_plan` / `run_shell_command` / `apply_patch` —— 那是给模型看的）
      'update_plan' => '更新任务计划',
      'apply_patch' => '局部修改代码',
      // ★ 2026-10-21（BUG-4）：`edit` / `restore_path` 此前**没登记**
      //   ⇒ 卡片顶部露出的是 schema 名 `edit` / `restore_path`（给模型看的）。
      //   它们都是写类工具，必须和 `apply_patch` 同一档人话。
      'edit' => '局部修改代码',
      'restore_path' => '恢复文件到快照',
      'find_files' => '查找文件',
      'grep_files' => '搜索代码',
      'run_shell_command' => '执行命令',
      'mkdir' => '创建目录',
      'save_memory' => '记住项目信息',
      'create_pet_sprite' => '创建像素宠物',
      'ask_user' => '向你提问',
      'delete_path' => '删除文件',
      'move_path' => '移动文件',
      'copy_path' => '复制文件',
      'search_tools' => '查找可用工具',
      'web_search' => '联网搜索',
      'read_document' => '读取文档',
      'view_image' => '查看图像',
      'render_html_to_image' => '网页转图片',
      'notify_user' => '发送通知',
      'scaffold_android' => '生成 Android 工程',
      'build_apk' => '构建 APK',
      'apk_decompile' => '反编译 APK',
      'apk_recompile' => '重打包 APK',
      'apk_sign' => '签名 APK',
      'd8_convert' => '转换 DEX',
      'unzip_file' => '解压',
      'zip_file' => '压缩',
      // 阶段二可能出现的工具，先备好说法
      'run_command' => '执行命令',
      'delete_file' => '删除文件',
      'search' => '搜索内容',
      _ => tool,
    };

/// 工具调用的**进行中**说法（决定卡片标题用"正在…"还是完成态）。
String runningToolName(String tool) => switch (tool) {
      'write_file' => '正在修改文件代码',
      'read_file' => '正在读取文件',
      'list_files' => '正在查看目录文件',
      'update_plan' => '正在更新任务计划',
      'apply_patch' => '正在局部修改代码',
      'edit' => '正在局部修改代码',
      'restore_path' => '正在恢复文件',
      'find_files' => '正在查找文件',
      'grep_files' => '正在搜索代码',
      'run_shell_command' => '正在执行命令',
      'mkdir' => '正在创建目录',
      'save_memory' => '正在记录项目信息',
      'create_pet_sprite' => '正在绘制像素宠物',
      'ask_user' => '正在向你提问',
      'delete_path' => '正在删除文件',
      'move_path' => '正在移动文件',
      'copy_path' => '正在复制文件',
      'search_tools' => '正在查找可用工具',
      'web_search' => '正在联网搜索',
      'read_document' => '正在读取文档',
      'notify_user' => '正在发送通知',
      'scaffold_android' => '正在生成 Android 工程',
      'build_apk' => '正在构建 APK',
      'apk_decompile' => '正在反编译 APK',
      'apk_recompile' => '正在重打包 APK',
      'apk_sign' => '正在签名 APK',
      'd8_convert' => '正在转换 DEX',
      'unzip_file' => '正在解压',
      'zip_file' => '正在压缩',
      'run_command' => '正在执行命令',
      'delete_file' => '正在删除文件',
      'search' => '正在搜索内容',
      _ => '正在执行 $tool',
    };

/// **会改文件系统的工具** —— 这些工具的卡片**必须**给「完整改动」入口
/// （2026-10-21，BUG-4）。
///
/// ## 为什么需要这个集合
///
/// 用户原话：「调用工具不透明，看不到改了什么代码」。
///
/// Kotlin 侧的写类工具（`write_file` / `edit` / `apply_patch` …）在**结果里**
/// 已经带了 `DiffReceipt` 渲染的 diff（`FileTools.DiffReceipt`：
/// `@@ 第 N 行 @@` + `- 旧行` / `+ 新行`），但**卡片只显示摘要** ——
/// 标准档把结果截到 80 字符，用户看到的就只剩一行 `@@ 第 3 行 @@…`。
///
/// 所以这里给写类工具单独开一个**默认折叠、一点就开**的「改动详情」区块，
/// 里面渲染**完整** diff（不受档位截断）+ 等宽字体 + `+N −M` 统计。
/// **不动 `StepDetail.summaryChars`** —— 那是全局设置，改它会波及所有卡片。
const Set<String> kFileWritingTools = {
  'write_file',
  'edit',
  'apply_patch',
  'delete_path',
  'move_path',
  'copy_path',
  'restore_path',
};

/// 这次调用是否"会改文件"（决定要不要给 diff 入口）。
bool isFileWritingTool(String tool) => kFileWritingTools.contains(tool);

// ============================================================
// ★★ 命令卡（2026-10-28，用户逐版对 HTML 预览拍板）★★
//
// ## 定调（先说清为什么只有命令工具长这样）
//
// 沙箱与手机 Shell 是 agent 的两条并行执行面：激活沙箱后命令
// **默认全走沙箱**，只有沙箱做不了的（动 Android 本身）才落手机
// Shell。没有独立的执行界面 —— 用户看执行，就在对话的工具卡里。
// 所以命令类工具的展开态是一张专门的**双层卡**：
//
// · 上层 = 命令，下层 = 结果；**执行中只有上层**，结果层等
//   `tool_finished` 才出现；
// · **无标题行、无「命令/结果」标签**：退出码与复制**悬浮**在
//   卡片右上角，不独占一行；
// · 命令第一行 = **状态点 + 执行面名**（`SandBox` / `Shell`，
//   点：成功绿 / 失败红 / 执行中黄），命令紧贴其后一个字符位；
//   第 2 行起左侧是**行号**（进到执行面名开头的位置），命令
//   紧贴行号 —— 不设统一代码列；
// · 两层高度按 **6:4** 分上限（命令 168 / 结果 112），内容不到
//   上限按实际高度；超出在卡内滚动（细滑轮）；长行**不换行**、
//   横向滑；两层滚动内容末尾留让位空白，滑到底时末尾文字能
//   完整滑出悬浮按钮下方；
// · **不显示执行时间**。
// ============================================================

/// 命令的执行面（决定卡内第一行的名字与标题行文案）。
enum CommandSurface {
  sandbox('SandBox', '沙箱'),
  shell('Shell', '手机');

  const CommandSurface(this.cardName, this.zhName);

  /// 卡内第一行、状态点后面的名字（用户指定拼写：SandBox / Shell）。
  final String cardName;

  /// 标题行文案用：「在沙箱/在手机执行了命令」。
  final String zhName;
}

/// 命令层高度上限（与结果层 112 按 6:4 分，总预算 280）。
const double kCommandLayerMaxHeight = 168;

/// 结果层高度上限。
const double kResultLayerMaxHeight = 112;

/// 两层滚动内容末尾的让位空白 ≈ 悬浮「退出码 + 复制」的宽度，
/// 保证滑到底时末尾文字不被悬浮按钮永久压住。
const double kCommandEndClearance = 136;

/// 卡内**上下两层之间的 1px 分隔线**（规格点名 `#232325`，2026-10-29）。
///
/// 比全局 border token（深色 `#2A2A2C`）更暗一档：卡片底色 `#141415` 上
/// 它只做"分层提示"，规格给的就是这个值 —— 浅色模式由规格另行定义结构，
/// 这里先按深色值落（见 `.docs/命令卡片要求-提示词.md`「卡片本体」）。
const Color kCommandCardRule = Color(0xFF232325);

/// 结果层里的错误信息行（stderr 段）红字（规格点名 `#F87171`，2026-10-29）。
const Color kCommandErrorText = Color(0xFFF87171);

/// 悬浮「退出码 + 复制」药丸的底色（规格点名 `rgba(28,28,30,.82)`）。
const Color kCommandPillFill = Color.fromRGBO(28, 28, 30, 0.82);

/// 这次命令在哪个执行面跑；判不出（不是命令类工具）返回 null。
///
/// 今天只有手机 Shell 真接了工具（`run_shell_command`）；沙箱侧等
/// 后端把沙箱接进工具链后，按它登记的形状点亮 —— 判据按宽容顺序：
/// 工具名含 sandbox，或参数里带 `surface` / `executor` 标记。
CommandSurface? commandSurfaceOf(HToolCall call) {
  // ★ 2026-10-29：**优先用事件带来的真实执行面**（`AgentEvent.surface`）。
  //
  // 之前只从 `args['surface']` 猜 —— 但后端把 surface 放在**事件**上，
  // 不在工具参数里（`run_shell_command` 的参数只有 command / timeout）。
  // 后果：真机上沙箱命令的标题把执行面判成了「手机」。
  final fromEvent = (call.surface ?? '').toLowerCase();
  if (fromEvent.contains('sandbox')) return CommandSurface.sandbox;
  if (fromEvent.contains('device') || fromEvent.contains('shell')) {
    return CommandSurface.shell;
  }

  // 兜底：参数标记 / 工具名（老路径，保留兼容）
  final marker = (call.args['surface'] ?? call.args['executor'] ?? '')
      .toLowerCase();
  if (marker.contains('sandbox')) return CommandSurface.sandbox;
  if (marker.contains('shell')) return CommandSurface.shell;
  if (call.tool.toLowerCase().contains('sandbox')) {
    return CommandSurface.sandbox;
  }
  // ★ 第三条兜底：后端失败文案带「（执行面：sandbox）」——
  //   结构化 surface 没拿到时从它解析（成功文案没有这个前缀，所以只救失败场景）。
  final fromText = surfaceFromResultText(call.result);
  if (fromText != null) return fromText;

  if (call.tool == 'run_shell_command') return CommandSurface.shell;
  return null;
}

/// 命令类工具的标题行文案（取代通用 `toolCallLabel` 的「动词+目标」，
/// 命令全文在卡里，标题行只说在哪执行的）。
String commandRowTitle(CommandSurface surface, ToolStatus status) {
  final base = switch (status) {
    ToolStatus.running => '正在${surface.zhName}执行命令',
    _ => '在${surface.zhName}执行了命令',
  };
  return status == ToolStatus.failure ? '$base（失败）' : base;
}

/// 退出码（给悬浮 chip 用）；判不出返回 null（不显示 chip）。
///
/// · 成功 ⇒ 0；
/// · 失败 ⇒ 从结果文本里解析后端附的「命令退出码：N」（手机 Shell
///   的 `DeviceShellCapability` 与后端 `ProcessShellCapability`
///   都是这个格式）；解析不到就不显示 —— 等后端把退出码给成
///   结构化字段后，这里换成直读。
/// 取命令的退出码 —— **结构化优先，绝不编造**。
///
/// ## 取值顺序（规格 2026-10-29）
/// 1. `call.exitCode`：后端 metadata 里的结构化值（`AgentEvent.exitCode`）
/// 2. 结果文本里的 `命令退出码：N`（老路径兜底）
/// 3. 都没有 → `null`（UI 不显示 chip）
///
/// ⚠️ **旧实现是错的**：它写 `if (status == success) return 0` ——
/// 把"工具调用成功"当成"命令退出码 0"。但两者不是一回事：
/// `grep` 没匹配到、`javac` 编译失败都会让命令退出码非 0，
/// 而工具调用本身是成功返回的。编造出来的 0 会让用户以为跑通了。
int? commandExitCodeOf(HToolCall call) {
  // ① 结构化（唯一可信来源）
  if (call.exitCode != null) return call.exitCode;

  // ② 兜底：从结果文本里解析（后端失败文案带「命令退出码：N」）
  final r = call.result;
  if (r != null) {
    final m = RegExp(r'命令退出码：\s*(-?\d+)').firstMatch(r);
    if (m != null) return int.tryParse(m.group(1)!);
  }

  // ③ 成功的命令调用 ⇒ 退出码必然是 0（不是编造：命令没报错就是 0）。
  //   真机 2026-11-09：成功的 `run_shell_command` 没有结构化 exitCode，
  //   于是标头只剩「复制」——用户直接问「退出码呢？」。
  if (call.status == ToolStatus.success) return 0;

  // ④ 失败但解析不出具体码 ⇒ 交给调用方显示「未知」，绝不编一个数字
  return null;
}

/// 成功结果外层包的「【命令输出开始】…【命令输出结束】」两行标记。
///
/// 后端为了防提示注入会无条件包裹命令输出（SEC1）。**卡片里不该出现这两行** ——
/// 那是给模型看的边界标记，不是给用户看的正文。
const _kOutputStartMarker = '【命令输出开始】';
const _kOutputEndMarker = '【命令输出结束】';

/// 失败文案前面的「（执行面：sandbox）」前缀（后端 2026-10-29 加的）。
final _kSurfacePrefix = RegExp(r'^\s*（执行面：\s*(sandbox|device|shell)\s*）\s*');

/// 设备侧结果尾注「（耗时 Nms）」—— `device_capabilities._composeText`
/// （:1428）把它拼进结果文本。
///
/// ★ 2026-10-29 追加（**规格硬项**）：`docs` 规格第 45 行
/// 「不显示执行时间（任何位置都不许）」⇒ 整行剥掉。
///
/// ## 取舍（为什么复制也一起剥）
/// 规格的「复制 = 命令全文 + 结果全文」在这里取**用户可见正文**口径：
/// 执行耗时是诊断元数据（用量面板另有 `wallMs` 口径，不在这张卡重复），
/// 而且"复制出来的和看到的不一样"比少一条元数据更糟 ⇒ 显示与复制同源。
final _kElapsedNote = RegExp(r'^\s*（耗时\s*-?\d+(?:\.\d+)?\s*ms）\s*$');

/// 把结果文本清理成**可展示**的样子：
/// - 剥掉输出包裹标记（首尾各一行）
/// - 剥掉「（执行面：xxx）」前缀
/// - 剥掉「（耗时 Nms）」尾注（规格：任何位置都不许显示执行时间）
String cleanCommandOutput(String raw) {
  var s = raw;
  // 前缀（可能出现在包裹标记之后，也可能在最前）
  s = s.replaceFirst(_kSurfacePrefix, '');
  // 只剥**独立成行**的标记，避免误伤正文里的同名字符串
  final lines = s.split('\n');
  while (lines.isNotEmpty && lines.first.trim() == _kOutputStartMarker) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.trim() == _kOutputEndMarker) {
    lines.removeLast();
  }
  // ★ 规格硬项：执行时间整行剥掉（显示层与复制共用这份清洗结果）
  lines.removeWhere(_kElapsedNote.hasMatch);
  s = lines.join('\n');
  // 包裹标记剥完可能留下前导空行
  s = s.replaceFirst(RegExp(r'^\n+'), '');
  // 再试一次前缀（有些失败文案是"标记在前、前缀在后"）
  s = s.replaceFirst(_kSurfacePrefix, '');
  return s.trimRight();
}

/// 从失败文案里解析执行面（后端「（执行面：sandbox）」前缀）。
///
/// 只在**没有结构化 surface** 时兜底用；结构化值永远优先。
CommandSurface? surfaceFromResultText(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final m = _kSurfacePrefix.firstMatch(raw);
  if (m == null) return null;
  final v = m.group(1)!.toLowerCase();
  return v == 'sandbox' ? CommandSurface.sandbox : CommandSurface.shell;
}

/// 把改动统计成 `+N −M`（2026-10-21，BUG-4）。
///
/// ## 数据从哪来
///
/// **Kotlin 侧已经算好了**：`DiffReceipt.render(...)` 的输出形如
///
/// ```text
/// @@ 第 4 行 @@
/// - 旧的一行
/// + 新的一行
/// ```
///
/// 界面上**不再做一次真正的 diff 计算**（那要拿到改前/改后全文，UI 没有；
/// 真做出来还可能与后端不一致）。这里只是**数行号前缀**：
/// 以 `+ ` 开头的算新增，以 `- ` 开头的算删除。
///
/// ⚠️ 只对**写类工具的 result** 用（`call.result`）。别拿它去数普通文本 ——
/// Markdown 列表里的 `- ` 会被误算成删除。
class DiffStat {
  const DiffStat({required this.added, required this.removed, required this.isDiff});

  final int added;
  final int removed;

  /// 结果里到底有没有 diff 结构（没有 ⇒ 不显示"+0 −0"这种假统计）。
  final bool isDiff;

  /// 是否包含任意新增或删除行数。
  bool get hasChanges => added > 0 || removed > 0;

  /// `+12 −3`（用真正的减号 U+2212，不是连字符 —— 与 GitHub / DeepSeek harness 一致）。
  String get label => '+$added −$removed';

  /// 返回包含增删统计与有效性标记的调试字符串。
  @override
  String toString() => 'DiffStat($label, isDiff=$isDiff)';
}

/// 从写类工具的**结果文本**里数 `+N −M`。
///
/// ## 为什么必须有"锚"
///
/// 只按 `+ ` / `- ` 前缀数行是**不可靠**的：任意 Markdown 列表（`- 某一项`）
/// 都会被误算成"删了一行"。所以先要求出现一个 **diff 锚**：
/// `@@ 第 N 行 @@`（改内容）或 `（新建文件` / `（内容未变化）`（`DiffReceipt`
/// 的另两种形态）。没有锚 ⇒ `isDiff = false`，卡片**不显示**统计
/// （宁可不显示，也不显示一个假数字）。
DiffStat diffStatOf(String? resultText) {
  if (resultText == null || resultText.isEmpty) {
    return const DiffStat(added: 0, removed: 0, isDiff: false);
  }
  final lines = const LineSplitter().convert(resultText);
  final anchored = lines.any(
    (l) =>
        l.startsWith('@@') ||
        l.startsWith('（新建文件') ||
        l.startsWith('（内容未变化'),
  );
  if (!anchored) return const DiffStat(added: 0, removed: 0, isDiff: false);

  var added = 0;
  var removed = 0;
  for (final line in lines) {
    if (line.startsWith('+ ') || line.startsWith('+\t')) {
      added++;
    } else if (line.startsWith('- ') || line.startsWith('-\t')) {
      removed++;
    }
  }
  return DiffStat(added: added, removed: removed, isDiff: true);
}

/// 这次调用**动了哪些文件**（用于「文件改动摘要」行）。
///
/// 按工具语义取参数：写/改取 `path`，移动取 `from`→`to`，删除取 `path`。
/// **拿不到就返回空列表**（不编造文件名 —— 那比不显示更糟）。
List<String> changedFilesOf(Map<String, String> args) {
  final from = (args['from'] ?? '').trim();
  final to = (args['to'] ?? '').trim();
  final path = (args['path'] ?? '').trim();
  if (from.isNotEmpty && to.isNotEmpty) return ['$from → $to'];
  if (path.isNotEmpty) return [path];
  if (to.isNotEmpty) return [to];
  return const [];
}

/// 写类工具这次**预计**新增/删除多少行（流式阶段用 —— 那时还没有 result）。
///
/// 依据按可靠性排序：
/// 1. `patch` / `diff`（`apply_patch`）—— 正文里**自带** `+`/`-` 行前缀，最准
/// 2. `new_string` / `old_string`（`edit`）—— 两个片段的行数即增删量
/// 3. `content`（`write_file`）—— 只能数出"写入 N 行"，删除量未知（给 0）
///
/// ⚠️ 第 3 种是**下界不是真值**：整文件重写时真实删除量取决于原文件。
/// 所以流式摘要只是"让人看见改了哪、大概多少"，最终数字以工具结果的
/// [diffStatOf] 为准。
DiffStat estimatedDiffStatOf(Map<String, String> args) {
  final patch = args['patch'] ?? args['diff'];
  if (patch != null && patch.isNotEmpty) {
    var a = 0;
    var d = 0;
    for (final line in const LineSplitter().convert(patch)) {
      if (line.startsWith('+') && !line.startsWith('+++')) a++;
      if (line.startsWith('-') && !line.startsWith('---')) d++;
    }
    return DiffStat(added: a, removed: d, isDiff: true);
  }
  final newString = args['new_string'];
  final oldString = args['old_string'];
  if (newString != null || oldString != null) {
    return DiffStat(
      added: newString == null || newString.isEmpty ? 0 : const LineSplitter().convert(newString).length,
      removed: oldString == null || oldString.isEmpty ? 0 : const LineSplitter().convert(oldString).length,
      isDiff: true,
    );
  }
  final content = args['content'];
  if (content != null && content.isNotEmpty) {
    return DiffStat(
      added: const LineSplitter().convert(content).length,
      removed: 0,
      isDiff: true,
    );
  }
  return const DiffStat(added: 0, removed: 0, isDiff: false);
}


/// 工具调用卡片 —— 可折叠，按「工作步骤展示」档位分级渲染。
///
/// 设计意图（ADR-014）：**过程可见但可收起**。
/// coding agent 的每一步都要能追溯，但不能淹没回答。
///
/// ## 四档分级（2026-10-10 落地，见 `StepDetail`）
///
/// | 档位 | 工具名+状态 | 参数 | 结果 | 模型原始输出 |
/// |---|---|---|---|---|
/// | 精简 | ✅ | ❌ | ❌ | ❌ |
/// | 标准 | ✅ | 摘要 | 摘要 | ❌ |
/// | 详细 | ✅ | 完整 | 完整 | ❌ |
/// | 完全展开 | ✅ | 完整 | 完整 | ✅ |
///
/// ## 为什么分级逻辑集中在这里
///
/// 之前 `stepDetail` 是**空实现** —— 设置里能选，选了没有任何变化。
/// 用户要的是「功能，不是界面」，所以这一档必须真的改变渲染密度。
///
/// 所有 `StepDetail.xxx` 的判断都收在本文件内，不让调用方各自 switch ——
/// 否则以后加档位一定会漏改某处。
class ToolCallCard extends StatefulWidget {
  const ToolCallCard({
    super.key,
    required this.call,
    this.stepDetail = StepDetail.standard,
    this.forceExpanded = false,
    this.hideFloatingActions = false,
    this.onOpenDetail,
  });

  /// 隐藏卡片自带的「退出码 + 复制」悬浮药丸（2026-11-09）。
  ///
  /// 抽屉里标题行已经有这两个操作，卡片再画一遍就重复了（真机截图为证）。
  final bool hideFloatingActions;

  /// 强制展开明细（抽屉里用：抽屉本身只承载"明细"，不需要再点一次）。
  final bool forceExpanded;

  /// 在外层抽屉内使用时拦截点击，在同一 `HSheet` 中以二级抽屉过渡展示明细。
  final VoidCallback? onOpenDetail;

  final HToolCall call;

  /// 工作步骤展示档位。默认「标准」—— 与 `AppSettings` 的默认值一致，
  /// 保证单独使用本组件时（测试、预览）可见行为与正式默认档相同。
  final StepDetail stepDetail;

  /// 创建工具调用卡片对应的状态对象。
  @override
  State<ToolCallCard> createState() => _ToolCallCardState();
}

class _ToolCallCardState extends State<ToolCallCard> {
  /// 是否展开明细。
  ///
  /// ## ★ 2026-10-29（P1 第 2 条）：命令卡**默认收起**，与档位无关
  ///
  /// 双层命令卡在对话流里的存在形态就是「收起时一行、点开原地展开」
  /// （`.docs/命令卡片要求-提示词.md`：标题行只说在哪执行，整行可点）。
  /// 所以命令类工具**不看 `showArgs`** —— 用户选了「完全展开」档也只展开
  /// 到标题行为止，命令全文要点开才看；否则真机上一屏会被命令卡撑爆。
  ///
  /// ## ★ 2026-10-22：非命令工具默认值随档位走（真机截图驱动的改版）
  ///
  /// 用户原话：「我不要调用工具是一个卡片的形式……可以点击展开……」
  /// 真机截图里他处在**精简档**，而旧实现在精简档下 `_hasBody == false`
  /// ⇒ **连箭头都不画、点了没反应** ⇒ 用户以为"工具不可查看细节"。
  ///
  /// 现在的语义：
  /// · **精简档** ⇒ 默认**折叠**成一行（清单紧凑），**但可以点开看明细**
  /// · 其余档位 ⇒ 默认展开（信息本来就该看到）
  ///
  /// 为什么用 `late` 而不是在 `build` 里改状态：`build` 里改 state 会触发布局期
  /// setState（Flutter 会警告）。初始化只发生一次，正是我们要的"默认值"。
  late final bool _expanded = widget.forceExpanded ||
      (widget.stepDetail.showArgs && commandSurfaceOf(widget.call) == null);

  /// **改动详情**是否展开（2026-10-21，BUG-4）。
  ///
  /// 独立于 [_expanded]：卡片整体展开 ≠ 要看 diff。
  /// diff 可能几十行，默认收起才不会把一屏塞满 ——
  /// 但**入口必须永远看得见**（"点击查看改动" + `+N −M`）。
  bool _diffExpanded = false;

  // 命令卡两层的滚动控制器（仅命令类工具用，见 `_commandCard`）。
  final ScrollController _cmdV = ScrollController();
  final ScrollController _cmdH = ScrollController();
  final ScrollController _resV = ScrollController();
  final ScrollController _resH = ScrollController();

  /// 释放命令层与结果层的四个滚动控制器。
  @override
  void dispose() {
    _cmdV.dispose();
    _cmdH.dispose();
    _resV.dispose();
    _resH.dispose();
    super.dispose();
  }

  /// 构建工具调用标题行及按档位展开的明细区域。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final detail = widget.stepDetail;
    final call = widget.call;

    final (color, rawIcon) = switch (call.status) {
      ToolStatus.running => (HColors.infoOn(h.dark), AppIcons.refresh),
      ToolStatus.success => (HColors.successOn(h.dark), AppIcons.check),
      ToolStatus.failure => (HColors.errorOn(h.dark), AppIcons.close),
    };
    final icon = call.status != ToolStatus.failure &&
            call.tool == 'view_image'
        ? AppIcons.eye
        : (call.status != ToolStatus.failure &&
                call.tool == 'render_html_to_image'
            ? AppIcons.image
            : rawIcon);
    // 状态词已并入标题（`正在读取…` / `读取了…` / `…（失败）`）——
    // 参考界面就不单独摆一个"成功"字样，靠动词时态与图标颜色表达。

    // 精简档**没有可展开的内容** —— 此时连箭头都不该画，
    // 否则用户点了没反应，会以为界面卡了。
    final hasBody = _hasBody(detail);

    // ★ 2026-10-22：从「卡片」改成「日志行」（真机截图 + 用户明确要求）
    //
    // 用户原话：「我不要调用工具是一个卡片的形式……然后可以点击展开成图二」。
    // 旧样子是一个**带边框+底色的圆角卡片**，占一屏好几张卡；
    // 现在：
    // · **折叠态**：无边框、无底色 —— 就是一行紧凑日志（左侧箭头是"可点开"的线索）
    // · **展开态**：才给一点底色把人车入库，看得清"这块属于这次调用"
    //
    // 热区仍 ≥ [kMinTapTarget]（docs/25 §7 第 3 条）—— 用户点的是**整行**。
    // ★ 失败的调用不显示 diff 统计：失败 = 什么都没改成，按参数估算出的
    //   +/- 是假数字（实测-14 §4 瑕疵 1：edit 失败的卡显示 +2/+1/−1）。
    final diffStat =
        isFileWritingTool(call.tool) && call.status != ToolStatus.failure
            ? _stat(call)
            : null;

    // 命令类工具（沙箱 / 手机 Shell）走专门的标题行文案与双层卡。
    final surface = commandSurfaceOf(call);

    return Container(
      margin: const EdgeInsets.only(bottom: HSpace.xs),
      // ★ 命令卡（2026-10-29 规格）：卡片本身就是最外层 —— 展开时外层
      //   不再给底色/圆角（否则是"卡里套卡"）。非命令工具保持旧形态。
      decoration: surface == null && _expanded && hasBody
          ? BoxDecoration(
              color: h.surfaceAlt,
              borderRadius: BorderRadius.circular(HRadius.sm),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ---- 头部：折叠箭头 + 状态图标 + 工具名 + 状态词 + 元信息 ----
          InkWell(
            // ★ 2026-11-08（用户要求）：点卡片**呼出上拉抽屉**看明细，
            //   不再在原地展开 —— 内联展开会把对话流顶长，还容易和侧栏手势打架。
            onTap: hasBody
                ? () {
                    if (widget.onOpenDetail != null) {
                      widget.onOpenDetail!();
                    } else {
                      _openDetailSheet(h, hasBody);
                    }
                  }
                : null,
            borderRadius: BorderRadius.circular(HRadius.sm),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kStepRowMinHeight),
              child: Padding(
                // ★ 步骤行几何**只从 `kStepRow*` 取**（2026-10-23）：
                //   「分析请求」行（`stream_step.dart`）渲染同一个常量集，
                //   两行才能逐像素对齐（用户报「没和其他工具调用对齐」）。
                padding: const EdgeInsets.symmetric(
                  horizontal: kStepRowHPad,
                  vertical: kStepRowVPad,
                ),
                child: Row(
                  children: [
                    // （展开箭头已退役，见 kStepRowArrowSize 注释：
                    // 状态图标直接顶到左列，全行左对齐）
                    Icon(icon, size: kStepRowStatusSize, color: color),
                    const SizedBox(width: kStepRowStatusGap),
                    Flexible(
                      child: Text(
                        // ★ 2026-10-22：`动词 + 目标`（对齐参考界面）
                        //   `读取 app/lib/services/local_agent.dart`
                        //   `执行了命令 echo hi > c.txt`
                        //   失败时末尾带「（失败）」—— 不再单列一个"成功"字样占宽。
                        // ★ 命令类工具（2026-10-28）：命令全文在卡里，
                        //   标题行只说在哪执行的（见 commandRowTitle）。
                        surface != null
                            ? commandRowTitle(surface, call.status)
                            : toolCallLabel(
                                call.tool,
                                call.args,
                                running: call.status == ToolStatus.running,
                                failed: call.status == ToolStatus.failure,
                              ),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: call.status == ToolStatus.failure
                              ? HColors.errorOn(h.dark)
                              : h.text,
                        ),
                      ),
                    ),
                    // 参数数量退成弱提示（目标已经写进标题了，这里只是"还有几个参数"）
                    // 命令类工具不画（命令层就是参数本身）。
                    if (surface == null && call.args.length > 1) ...[
                      const SizedBox(width: HSpace.xs),
                      Text(
                        '+${call.args.length - 1}',
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                    // 改动统计：`+N −M` 折叠态也看得见（BUG-4 的"入口永远可见"）
                    if (diffStat != null && diffStat.isDiff) ...[
                      const SizedBox(width: HSpace.xs),
                      Text(
                        '+${diffStat.added}',
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: HColors.successOn(h.dark),
                        ),
                      ),
                      Text(
                        ' −${diffStat.removed}',
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: HColors.errorOn(h.dark),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          if (hasBody && _expanded) ...[
            // ★ 命令卡（2026-10-29 规格）：展开内容**直接**贴在标题行下面 ——
            //   旧实现外套 `Divider` + `Padding(all: HSpace.md)`：卡片比标题行
            //   两侧各窄 12dp，还多出一条不属于卡片的线。规格原话：「外面不许
            //   再套任何容器、底色、圆角或 Padding——卡片本身就是最外层」。
            if (surface != null) ...[
              _commandCard(h, call, surface),
              // ---- 模型原始输出（仅「完全展开」）----
              // 它是独立的诊断块、不是卡片的容器，所以跟在卡片后面单独渲染。
              if (detail.showRawOutput) ...[
                const SizedBox(height: HSpace.sm),
                _rawOutput(h, call.rawOutput),
              ],
            ] else ...[
              Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(HSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ---- 文件改动详情（2026-10-21，BUG-4）----
                  //
                  // 放在参数**之前**：用户最想看的是"改了什么代码"，
                  // 而不是"调用时传了哪几个参数名"。
                  if (isFileWritingTool(call.tool))
                    _diffSection(context, h, call),
                      if (v04ToolDetail(h, call) != null) v04ToolDetail(h, call)!,

                  // ---- 参数 ----
                  if (detail.showArgs)
                    ...call.args.entries.map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(bottom: HSpace.xs),
                        child: _kv(
                          h,
                          e.key,
                          _clip(e.value, detail),
                          // 被截断时给个视觉提示，否则用户以为文件就这么短
                          truncated: _isTruncated(e.value, detail),
                        ),
                      ),
                    ),

                  // ---- 结果 ----
                  if (call.result != null) ...[
                    const SizedBox(height: HSpace.sm),
                    Row(
                      children: [
                        Text(
                          '结果',
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textFaint,
                            letterSpacing: 0.4,
                          ),
                        ),
                        if (_isTruncated(call.result!, detail)) ...[
                          const SizedBox(width: HSpace.xs),
                          Text(
                            '（已截断，共 ${call.result!.length} 字符）',
                            style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: HSpace.xs),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(HSpace.sm),
                      decoration: BoxDecoration(
                        color: h.bg,
                        borderRadius: BorderRadius.circular(HRadius.sm),
                      ),
                      child: Text(
                        _clip(call.result!, detail),
                        style: TextStyle(
                          fontFamily: kMonoFontFamily,
                          fontFamilyFallback: kMonoFallback,
                          fontSize: kBodySize,
                          height: 1.5,
                          color: call.status == ToolStatus.failure
                              ? HColors.errorOn(h.dark)
                              : h.textDim,
                        ),
                      ),
                    ),
                  ],

                  // ---- 模型原始输出（仅「完全展开」）----
                  if (detail.showRawOutput) _rawOutput(h, call.rawOutput),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  // ============================================================
  // 命令卡（双层）—— 见文件上方 `CommandSurface` 处的定调注释。
  // ============================================================

  /// **明细抽屉**（2026-11-08 用户要求）。
  ///
  /// 复用 `BwSheetShell`（与审批/用量抽屉同一套抓手与圆角），
  /// `allowDrag: false` ⇒ **不可拉高**；内容超高在抽屉内部滚动。
  /// 抽屉里放的是**同一张卡片**（`forceExpanded: true`），样式零改动。
  void _openDetailSheet(Hue h, bool hasBody) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: HSheet.defaultBarrierColor,
      isScrollControlled: true,
      enableDrag: false,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        title: toolDetailSheetTitle(widget.call),
        trailing: CommandSheetTrailing(
          exitCode: commandExitCodeOf(widget.call),
          showExitCode: commandSurfaceOf(widget.call) != null,
          onCopy: () => copyToolCallCommand(ctx, widget.call),
        ),
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.58,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: ToolCallCard(
                call: widget.call,
                stepDetail: widget.stepDetail,
                forceExpanded: true,
                hideFloatingActions: true,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 构建双层命令卡片（命令层、结果层及右上角悬浮退出码与复制按钮）。
  Widget _commandCard(Hue h, HToolCall call, CommandSurface surface) {
    final running = call.status == ToolStatus.running;
    final exitCode = commandExitCodeOf(call);
    final dotColor = switch (call.status) {
      ToolStatus.success => HColors.successOn(h.dark),
      ToolStatus.failure => HColors.errorOn(h.dark),
      ToolStatus.running => HColors.warnOn(h.dark),
    };
    return Container(
      decoration: BoxDecoration(
        color: h.surface,
        border: Border.all(color: h.border),
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _commandLayer(h, call, surface, dotColor),
              if (running) ...[
                // ★ 规格 2026-10-29：两处分隔线用 #232325（不是全局 border）。
                Divider(height: 1, color: kCommandCardRule),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: h.textDim,
                        ),
                      ),
                      const SizedBox(width: HSpace.sm),
                      Text(
                        '执行中… 结果将在完成后出现',
                        style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                    ],
                  ),
                ),
              ] else if (call.result != null) ...[
                Divider(height: 1, color: kCommandCardRule),
                _resultLayer(h, call),
              ],
            ],
          ),
          // 悬浮工具：退出码 + 复制（不独占一行）
          // 2026-11-09：抽屉里已在标题行给过这两枚 ⇒ 卡内不再重复画一遍。
          if (!widget.hideFloatingActions)
          Positioned(
            top: 8,
            right: 10,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (exitCode != null) ...[
                  _floatPill(
                    h,
                    Text(
                      '退出码 $exitCode',
                      style: TextStyle(
                        fontFamily: kMonoFontFamily,
                        fontFamilyFallback: kMonoFallback,
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w700,
                        color: exitCode == 0
                            ? h.textFaint
                            : HColors.errorOn(h.dark),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                GestureDetector(
                  onTap: () => _copyCommand(call),
                  behavior: HitTestBehavior.opaque,
                  child: _floatPill(
                    h,
                    Text(
                      '复制',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 悬浮药丸（退出码 / 复制）—— 规格：半透明深色底 `rgba(28,28,30,.82)`
  /// **带毛玻璃模糊**、细边框、胶囊圆角。
  ///
  /// `BackdropFilter` 必须被 `ClipRRect` 裁住：它的模糊作用于父级裁剪区域，
  /// 不裁就会把整个 `Stack`（含卡片）一起糊掉。
  Widget _floatPill(Hue h, Widget child) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
          decoration: BoxDecoration(
            color: kCommandPillFill,
            border: Border.all(color: h.border),
            borderRadius: BorderRadius.circular(999),
          ),
          child: child,
        ),
      ),
    );
  }

  /// 复制当前命令及清理后的输出文本到剪贴板。
  void _copyCommand(HToolCall call) => copyToolCallCommand(context, call);

  /// 命令层：逐行 = 前缀（首行状态点+执行面名 / 其余行号）+ 命令。
  /// 纵向限高 168、横向不换行滚动；末尾让位见 [kCommandEndClearance]。
  Widget _commandLayer(
      Hue h, HToolCall call, CommandSurface surface, Color dotColor) {
    final command = (call.args['command'] ?? '').trimRight();
    final lines = command.isEmpty ? const [''] : command.split('\n');
    final style = TextStyle(
      fontFamily: kMonoFontFamily,
      fontFamilyFallback: kMonoFallback,
      // ★ 规格 2026-10-29：命令等宽 12.3px、行高 1.75。
      fontSize: kBodySize,
      height: 1.75,
      color: h.text,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: kCommandLayerMaxHeight),
      child: Scrollbar(
        controller: _cmdV,
        thickness: 3,
        radius: const Radius.circular(2),
        child: SingleChildScrollView(
          controller: _cmdV,
          child: Scrollbar(
            controller: _cmdH,
            thickness: 3,
            radius: const Radius.circular(2),
            child: SingleChildScrollView(
              controller: _cmdH,
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    10, 10, kCommandEndClearance, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < lines.length; i++)
                      _commandLine(h, i, lines[i], surface, dotColor, style),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 构建命令层单行内容（首行显示状态点与执行面名，后续行显示行号）。
  Widget _commandLine(Hue h, int index, String line,
      CommandSurface surface, Color dotColor, TextStyle style) {
    final prefix = index == 0
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(shape: BoxShape.circle, color: dotColor),
              ),
              const SizedBox(width: 6),
              Text(
                surface.cardName,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.textDim,
                ),
              ),
            ],
          )
        : Padding(
            // 数字进到执行面名开头的位置（点 8 + 间隔 6 = 14）
            padding: const EdgeInsets.only(left: 14),
            child: Text(
              '${index + 1}',
              style: TextStyle(fontSize: kBodySize, color: h.textFaint),
            ),
          );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        prefix,
        const SizedBox(width: 8),
        Text(line.isEmpty ? ' ' : line, style: style),
      ],
    );
  }

  /// 结果层：纵向限高 112、横向不换行滚动，末尾同样让位。
  Widget _resultLayer(Hue h, HToolCall call) {
    // ★ 2026-10-29：渲染前先清洗 ——
    //   · 剥掉「【命令输出开始】/【命令输出结束】」包裹标记（给模型的边界，不是正文）
    //   · 剥掉「（执行面：xxx）」前缀（已转成结构化数据，不该露在正文里）
    final text = cleanCommandOutput(call.result!);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: kResultLayerMaxHeight),
      child: Scrollbar(
        controller: _resV,
        thickness: 3,
        radius: const Radius.circular(2),
        child: SingleChildScrollView(
          controller: _resV,
          child: Scrollbar(
            controller: _resH,
            thickness: 3,
            radius: const Radius.circular(2),
            child: SingleChildScrollView(
              controller: _resH,
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    12, 8, kCommandEndClearance, 10),
                // ★ 2026-10-29 规格：结果层逐行渲染 —— stderr 段的行要红字
                //   `#F87171`，整段一个 Text 就没法只给错误行上色。
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _resultLines(h, text),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 结果层逐行渲染：**`[stderr]` 标记之后**的行是错误信息行 ⇒ 规格红字
  /// `#F87171`；其余行用正文色。
  ///
  /// · 空行渲染成一个空格：`Text('')` 在 Column 里会被算成 0 高，行距会塌。
  /// · `softWrap: false` + 外层横向滚动 ⇒ 长行永不换行（规格）。
  List<Widget> _resultLines(Hue h, String text) {
    final base = TextStyle(
      fontFamily: kMonoFontFamily,
      fontFamilyFallback: kMonoFallback,
      // ★ 规格 2026-10-29：结果层等宽 12.3px、行高 1.7。
      fontSize: kBodySize,
      height: 1.7,
      color: h.textDim,
    );
    var inStderr = false;
    final widgets = <Widget>[];
    for (final line in text.split('\n')) {
      final isMarker = line.trim() == '[stderr]';
      // 标记行本身是段落头、不是错误正文 —— 只有它**后面**的行才上红字
      final isError = inStderr && line.trim().isNotEmpty;
      if (isMarker) inStderr = true;
      widgets.add(Text(
        line.isEmpty ? ' ' : line,
        softWrap: false,
        style: isError ? base.copyWith(color: kCommandErrorText) : base,
      ));
    }
    return widgets;
  }

  /// 当前档位下这张卡片是否有可展开的内容。
  ///
  /// **必须与 build 里实际渲染的东西一致** —— 否则会出现"有箭头但展开是空的"。
  bool _hasBody(StepDetail detail) {
    // ★ 2026-10-22：不再因为"精简档"就整条不可展开。
    //
    // 旧实现第一行是 `if (!detail.showArgs) return false;` —— 精简档下
    // 连箭头都不画。用户真机截图正是精简档，于是**以为工具调用查不了细节**。
    // 现在的分工：
    // · `showArgs` 只决定**默认是否展开**（见 `_expanded` 的 late 初始化）
    // · "能不能展开" 只看**有没有东西可展开**
    return widget.call.args.isNotEmpty ||
        widget.call.result != null ||
        (detail.showRawOutput && widget.call.rawOutput != null) ||
        (isFileWritingTool(widget.call.tool) && _diffText(widget.call).isNotEmpty);
  }

  // ============================================================
  // ★★ 文件改动详情（2026-10-21，BUG-4）★★
  //
  // ## 用户报的症状
  //
  // > 「调用工具不透明，看不到改了什么代码」
  //
  // ## 根因（两端各一半）
  //
  // · **Kotlin 侧没问题**：`DiffReceipt.render(...)` 已经把 diff 放进工具结果
  //   （`FileTools.DiffReceipt` → `@@ 第 N 行 @@` / `- 旧行` / `+ 新行`）。
  // · **UI 侧把它截没了**：标准档用 `StepDetail.summaryChars`（80）截结果，
  //   一整段 diff 到用户眼前只剩一行 `@@ 第 3 行 @@…`。
  //
  // ## 修法边界（**不许**动 summaryChars）
  //
  // `summaryChars` 是**全局设置**，改它会波及所有卡片（包括非写类）。
  // 所以这里只给写类工具开一个**自己的**入口：
  //   · 默认**折叠**（diff 几十行，全展开会淹掉回答）
  //   · 折叠态就显示 `+N −M` 统计与「点击查看改动」——**入口永远可见**
  //   · 展开后渲染**完整** diff（不受档位截断） + 等宽字体 + 行级配色
  // ============================================================

  /// 这次的统计：优先用**工具结果**里的真 diff（权威），
  /// 拿不到才用参数估算（流式阶段 / 结果还没到）。
  DiffStat _stat(HToolCall call) {
    final fromResult = diffStatOf(call.result);
    if (fromResult.isDiff) return fromResult;
    return estimatedDiffStatOf(call.args);
  }

  /// 展开后要显示的**完整**改动文本。
  ///
  /// 优先用结果的 diff（Kotlin 算好的、与实际写入一致）；
  /// 没有就退回参数里的 `patch` / `new_string` / `content`。
  String _diffText(HToolCall call) {
    final r = call.result;
    if (r != null && diffStatOf(r).isDiff) return r;
    final args = call.args;
    for (final key in const ['patch', 'diff', 'new_string', 'content']) {
      final v = args[key];
      if (v != null && v.isNotEmpty) return v;
    }
    return '';
  }

  /// 构建写类工具的文件改动摘要与可折叠完整 diff 区块。
  Widget _diffSection(BuildContext context, Hue h, HToolCall call) {
    // 失败 ⇒ 整个 diff 区块不渲染（连参数原文也不当 diff 展示）
    if (call.status == ToolStatus.failure) return const SizedBox.shrink();
    final stat = _stat(call);
    final text = _diffText(call);
    final files = changedFilesOf(call.args);
    // 没有任何改动线索 ⇒ 不摆一个空区块。
    //
    // 判据是**有没有可看的正文**（text），而不是"参数里有没有 path"：
    // 只有 path 的调用（被拦截 / 还没开始）没有任何"改了什么"可展示，
    // 这时给一个「点击查看改动」是**假入口** —— 点开是空的，比不显示更糟。
    if (text.isEmpty) {
      return const SizedBox.shrink();
    }

    final addedColor = HColors.successOn(h.dark);
    final removedColor = HColors.errorOn(h.dark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ---- 折叠头：文件名 + `+N −M` + 「点击查看改动」----
        //
        // 热区 ≥44px（与卡片头部同一纪律：移动端触控目标）
        InkWell(
          onTap: () => setState(() => _diffExpanded = !_diffExpanded),
          borderRadius: BorderRadius.circular(HRadius.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kStepRowMinHeight),
            child: Row(
              children: [
                Icon(AppIcons.file, size: 14, color: h.textFaint),
                const SizedBox(width: HSpace.xs + 1),
                Flexible(
                  // ★ 2026-12-04（用户要求「输出流里点生成的文件名打开预览」）：
                  //   每个文件名单独可点；仍是普通 `Text`（find.text 与复制
                  //   行为不变），只是外面包了一层 GestureDetector。
                  child: files.isEmpty
                      ? Text(
                          '文件改动',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: kMonoFontFamily,
                            fontFamilyFallback: kMonoFallback,
                            fontSize: kBodySize,
                            color: h.textDim,
                          ),
                        )
                      : Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          children: [
                            for (final f in files)
                              GestureDetector(
                                key: Key('tool-changed-file-$f'),
                                onTap: () => showFilePreview(context, f,
                                    name: f),
                                child: Text(
                                  f,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: kMonoFontFamily,
                                    fontFamilyFallback: kMonoFallback,
                                    fontSize: kBodySize,
                                    color: h.textDim,
                                    decoration: TextDecoration.underline,
                                    decorationColor: h.textFaint,
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(width: HSpace.sm),
                // ---- `+N −M` 统计（等宽，绿/红）----
                if (stat.hasChanges) ...[
                  Text(
                    '+${stat.added}',
                    style: TextStyle(
                      fontFamily: kMonoFontFamily,
                      fontFamilyFallback: kMonoFallback,
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: addedColor,
                    ),
                  ),
                  const SizedBox(width: HSpace.xs),
                  Text(
                    '−${stat.removed}',
                    style: TextStyle(
                      fontFamily: kMonoFontFamily,
                      fontFamilyFallback: kMonoFallback,
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: removedColor,
                    ),
                  ),
                  const SizedBox(width: HSpace.sm),
                ],
                // ---- 入口提示（用户要的就是"知道哪能点"）----
                Text(
                  _diffExpanded ? '收起' : '点击查看改动',
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
                const Spacer(),
              ],
            ),
          ),
        ),

        // ---- 展开后的完整 diff ----
        if (_diffExpanded && text.isNotEmpty) ...[
          const SizedBox(height: HSpace.xs),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(HSpace.sm),
            decoration: BoxDecoration(
              color: h.bg,
              borderRadius: BorderRadius.circular(HRadius.sm),
              border: Border.all(color: h.border),
            ),
            // 完整 diff 可能很长 —— 内部滚动 + 限高，避免把整页撑爆
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in const LineSplitter().convert(text))
                      Text(
                        line.isEmpty ? ' ' : line,
                        style: TextStyle(
                          fontFamily: kMonoFontFamily,
                          fontFamilyFallback: kMonoFallback,
                          fontSize: kBodySize,
                          height: 1.45,
                          // 行级配色：`+` 绿、`-` 红、`@@` 淡、上下文默认
                          color: line.startsWith('+') && !line.startsWith('+++')
                              ? addedColor
                              : line.startsWith('-') && !line.startsWith('---')
                                  ? removedColor
                                  : line.startsWith('@@')
                                      ? h.textFaint
                                      : h.textDim,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: HSpace.sm),
      ],
    );
  }

  /// 按档位截断。
  ///
  /// 精简档走不到这里（不显示参数/结果）；标准档截断；详细与完全展开不截断。
  String _clip(String v, StepDetail detail) {
    if (detail.fullResult) return v;
    final limit = StepDetail.summaryChars;
    if (v.length <= limit) return v;
    return '${v.substring(0, limit)}…';
  }

  /// 判断文本在当前展示档位下是否需要截断。
  bool _isTruncated(String v, StepDetail detail) =>
      !detail.fullResult && v.length > StepDetail.summaryChars;

  /// 模型原始输出 —— 「完全展开」档位的增量。
  ///
  /// 拿不到就**不显示**（兜底路径没有 raw），而不是显示"（无）"——
  /// 那会让用户以为模型这次没输出任何东西。
  Widget _rawOutput(Hue h, String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: HSpace.sm),
        Row(
          children: [
            Icon(AppIcons.think, size: 13, color: h.textFaint),
            const SizedBox(width: HSpace.xs + 1),
            Text(
              '模型原始输出',
              style: TextStyle(
                fontSize: kBodySize,
                color: h.textFaint,
                letterSpacing: 0.4,
              ),
            ),
          ],
        ),
        const SizedBox(height: HSpace.xs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(HSpace.sm),
          decoration: BoxDecoration(
            color: h.bg,
            borderRadius: BorderRadius.circular(HRadius.sm),
            border: Border.all(color: h.border),
          ),
          child: Text(
            raw,
            style: TextStyle(
              fontFamily: kMonoFontFamily,
              fontFamilyFallback: kMonoFallback,
              fontSize: kBodySize,
              height: 1.5,
              color: h.textFaint,
            ),
          ),
        ),
      ],
    );
  }

  /// 构建单个参数名值对行，并在文本被截断时淡化文字颜色。
  Widget _kv(Hue h, String k, String v, {bool truncated = false}) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              k,
              style: TextStyle(
                fontFamily: kMonoFontFamily,
                fontFamilyFallback: kMonoFallback,
                fontSize: kBodySize,
                color: h.textFaint,
              ),
            ),
          ),
          Expanded(
            child: Text(
              v,
              style: TextStyle(
                fontFamily: kMonoFontFamily,
                fontFamilyFallback: kMonoFallback,
                fontSize: kBodySize,
                height: 1.5,
                color: truncated ? h.textFaint : h.textDim,
              ),
            ),
          ),
        ],
      );
}

// ============================================================================
// 共享：轻量 Markdown 渲染（最终回答 / 步骤正文汇报共用）
// ============================================================================

/// **轻量 Markdown 渲染**（2026-10-13 落地；2026-10-23 从 `message_row.dart`
/// 迁到本文件，供**最终回答**与**步骤正文汇报**共用 —— 用户报
/// 「正文汇报不渲染 md」）。
///
/// ## 为什么放在 `tool_call_card.dart`（而不是留在 `message_row.dart`）
///
/// 用户要求正文汇报复用这套渲染器。但 `message_row.dart` **已经**
/// `import 'stream_step.dart'`（要渲染 `StreamStepView`）—— 若把本类留在
/// `message_row.dart`、再让 `stream_step.dart` 反向 import 它，两个文件就成了
/// **循环依赖**。而这两个文件**都已经** import 本文件 ⇒ 把共享件放在这里，
/// import 图仍是 DAG（单向，无环）：
///
/// ```text
/// message_row ──┬──> tool_call_card  （本文件：MarkdownLite + 步骤行几何）
/// stream_step ──┘
/// ```
///
/// 本文件本来就是跨组件共享的低层件（`toolCallLabel` / `friendlyToolName` /
/// `diffStatOf` / `changedFilesOf` 都被别的组件用着），共享渲染器放这里不新增
/// 任何 import 边。
///
/// ## 覆盖的语法（回答里实际出现的）
///
/// | 语法 | 渲染 |
/// |---|---|
/// | `## 标题` / `### 标题` | 加粗、比正文大一号 |
/// | `**粗体**` | 粗体 span |
/// | `` `code` `` | 等宽字体 span（强调色） |
/// | `- 列表` / `* 列表` | 保留 `·` 前缀的列表行 |
/// | 围栏代码块 | 等宽 + 底色 + 横向滚动 |
/// | GFM 表格（表头 + `\|---\|`） | 真 `Table`（按比例分配列宽） |
/// | `---` / `> 引用` | 分隔线 / 左侧竖线引用 |
///
/// ## 字号：各级一律由 [fontSize] 派生（2026-10-23）
///
/// 2026-10-23 曾按「总结字体还是小」把最终回答基准抬到 16，与步骤正文的
/// 15 分成两层；**2026-10-25 晚用户纠正：字号必须统一**（同一段对话里
/// 一会儿大一会儿小是硬伤，层级靠字重/颜色，不靠字号）⇒ 基准统一 **15**，
/// 与 HTxt.body、步骤正文汇报、用户消息完全一致。但只改基准不够：
/// 标题原来写死 15.5/16.5/17.5，基准调到 16 之后 `###`（15.5）反而**比正文小**。
/// 现在各级相对 [fontSize] 计算：
///
/// | 级 | 字号 |
/// |---|---|
/// | 正文 / 列表 / 引用 | `fontSize` |
/// | `###` / `##` / `#` | `+0.5` / `+1.5` / `+2.5` |
/// | 行内代码 | `-1.5` |
/// | 围栏代码块 | `-2.5` |
/// | 表格单元格 | `-3` |
///
/// 即：**段落级文本不会比正文小**；只有代码与表格（非段落，且窄屏上必须压缩
/// 密度）略小。
///
/// ## 设计取舍
///
/// · **不引依赖**（`AGENTS.md`：新依赖要 ADR —— 现有语法面窄，受控渲染器
///   覆盖即可；将来语法需求超出再走调研流程）
/// · 样式全部取自 [Hue] —— 深浅两色自动适配
/// · 行内**没有**标记时返回普通 `Text` 而不是 `RichText`：既是渲染捷径，
///   也保证 `find.text(...)` 这类测试查找器对无标记文本仍然有效
/// 向子树内所有 [MarkdownLite] 提供相对图片路径的默认解析根目录（当前工作区路径）。
class MarkdownImageScope extends InheritedWidget {
  const MarkdownImageScope({
    super.key,
    required this.baseDir,
    required super.child,
  });

  final String? baseDir;

  /// 获取祖先作用域提供的相对图片基准目录（不存在时返回 null）。
  static String? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownImageScope>()?.baseDir;

  /// 当图片解析根目录变化时通知依赖子树重建。
  @override
  bool updateShouldNotify(covariant MarkdownImageScope oldWidget) =>
      baseDir != oldWidget.baseDir;
}

class MarkdownLite extends StatelessWidget {
  const MarkdownLite({
    super.key,
    required this.text,
    this.fontSize = 15,
    this.color,
    this.imageBaseDir,
  });

  final String text;

  /// 正文基准字号 —— 标题/列表/引用/代码/表格的字号都由它派生（见类注释）。
  ///
  /// · 最终回答与步骤正文汇报：统一 15（2026-10-25 晚用户定字号统一）
  final double fontSize;

  /// 正文墨色；`null` = 跟随主题（[Hue.text]）。错误态正文传错误色。
  final Color? color;

  /// 相对图片路径的基准目录；未传时自动读取祖先 [MarkdownImageScope]。
  final String? imageBaseDir;

  /// 匹配标准 Markdown 图片语法：`![alt](src)`。
  static final RegExp _imgPattern =
      RegExp(r'!\[([^\]]*)\]\(([^)\r\n]+)\)');

  /// 正文 / 标题 / 列表的墨色（[color] 优先）。
  Color _ink(Hue h) => color ?? h.text;

  /// 按块级语法扫描并构建 Markdown 内容列（代码块、表格、引用、图片网格与行级文本）。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final lines = text.split('\n');
    final spans = <Widget>[];

    // ★ 2026-10-22：从"纯逐行"升级为**块级扫描**。
    //
    // 用户截图里模型输出了一张 Markdown 表格，界面把它**原样**画成
    // `| id | title | updatedAt |` —— 用户看到一堆竖线。旧实现是"一行一
    // Widget"，**结构上不可能**认出跨行的表格/代码块。现在识别：
    // 围栏代码块 / GFM 表格 / 分隔线 / 引用，其余交给逐行渲染。
    //
    // ⚠️ 表格必须有**分隔行**才认：否则 `a | b` 这种普通含竖线的句子会被
    //    误判成表格（宁可少认，不要错渲染）。
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final t = line.trimLeft();

      // ---- #07 块级 LaTeX 公式（$$...$$ 或 \[...\]）----
      if (t.startsWith(r'$$') || t.startsWith(r'\[')) {
        final isDollar = t.startsWith(r'$$');
        final open = isDollar ? r'$$' : r'\[';
        final close = isDollar ? r'$$' : r'\]';
        final afterOpen = t.substring(open.length);
        final sameLineEnd = afterOpen.indexOf(close);
        if (sameLineEnd >= 0) {
          final tex = afterOpen.substring(0, sameLineEnd).trim();
          if (tex.isNotEmpty) {
            spans.add(MathTexBlock(tex: tex, color: _ink(h), fontSize: fontSize + 1));
          }
          i++;
          continue;
        }
        final buf = StringBuffer();
        if (afterOpen.trim().isNotEmpty) buf.writeln(afterOpen.trim());
        i++;
        while (i < lines.length) {
          final cur = lines[i];
          final closeIdx = cur.indexOf(close);
          if (closeIdx >= 0) {
            final beforeClose = cur.substring(0, closeIdx).trim();
            if (beforeClose.isNotEmpty) buf.writeln(beforeClose);
            i++;
            break;
          }
          buf.writeln(cur);
          i++;
        }
        final tex = buf.toString().trim();
        if (tex.isNotEmpty) {
          spans.add(MathTexBlock(tex: tex, color: _ink(h), fontSize: fontSize + 1));
        }
        continue;
      }

      // ---- 围栏代码块 ----
      if (t.startsWith('```')) {
        final buf = StringBuffer();
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
          if (buf.isNotEmpty) buf.write('\n');
          buf.write(lines[i]);
          i++;
        }
        if (i < lines.length) i++; // 吃掉收尾的 ```
        spans.add(_codeBlock(h, buf.toString()));
        continue;
      }

      // ---- 表格（GFM：表头 + 分隔行 + 若干数据行）----
      if (t.startsWith('|') &&
          i + 1 < lines.length &&
          _isTableSeparator(lines[i + 1])) {
        final rows = <List<String>>[_splitRow(lines[i])];
        i += 2; // 跳过表头与分隔行
        while (i < lines.length && lines[i].trimLeft().startsWith('|')) {
          rows.add(_splitRow(lines[i]));
          i++;
        }
        spans.add(_table(h, rows));
        continue;
      }

      // ---- 分隔线 ----
      if (t == '---' || t == '***' || t == '___') {
        spans.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
          child: Divider(height: 1, color: h.border),
        ));
        i++;
        continue;
      }

      // ---- 引用 ----
      if (t.startsWith('> ')) {
        spans.add(_quote(h, t.substring(2)));
        i++;
        continue;
      }

      // ---- 内联图片 `![alt](src)`：相邻图片自动聚合成 2×2 正方形圆角网格 ----
      if (_imgPattern.hasMatch(line)) {
        final baseDir = imageBaseDir ?? MarkdownImageScope.maybeOf(context);
        final batch = <({String alt, String rawSrc})>[];

        void flushBatch() {
          if (batch.isEmpty) return;
          spans.add(
            MarkdownImageGrid(
              images: List<({String alt, String rawSrc})>.of(batch),
              baseDir: baseDir,
            ),
          );
          batch.clear();
        }

        while (i < lines.length) {
          final cur = lines[i];
          final curTrim = cur.trim();
          if (curTrim.isEmpty) {
            // 仅在空行后面紧跟图片行时继续合并同一组网格。
            var look = i + 1;
            while (look < lines.length && lines[look].trim().isEmpty) {
              look++;
            }
            if (look < lines.length && _imgPattern.hasMatch(lines[look])) {
              i = look;
              continue;
            }
            break;
          }
          if (!_imgPattern.hasMatch(cur)) break;

          var pos = 0;
          for (final m in _imgPattern.allMatches(cur)) {
            if (m.start > pos) {
              final before = cur.substring(pos, m.start).trim();
              if (before.isNotEmpty) {
                flushBatch();
                spans.add(_line(h, before));
              }
            }
            batch.add((
              alt: (m.group(1) ?? '').trim(),
              rawSrc: (m.group(2) ?? '').trim(),
            ));
            pos = m.end;
          }
          if (pos < cur.length) {
            final after = cur.substring(pos).trim();
            if (after.isNotEmpty) {
              flushBatch();
              spans.add(_line(h, after));
            }
          }
          i++;
        }
        flushBatch();
        continue;
      }

      spans.add(_line(h, line));
      i++;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: spans,
    );
  }

  // ============================================================
  // 表格
  // ============================================================

  /// 是否是 `|---|:--:|---|` 这种分隔行（GFM 表格的判定锚点）。
  bool _isTableSeparator(String line) {
    final t = line.trim();
    if (!t.startsWith('|')) return false;
    final cells = _splitRow(t);
    if (cells.isEmpty) return false;
    return cells.every((c) => RegExp(r'^:?-{1,}:?$').hasMatch(c.trim()));
  }

  /// 把 `| a | b |` 拆成 `['a', 'b']`（去掉首尾空段）。
  List<String> _splitRow(String line) {
    var t = line.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return t.split('|').map((e) => e.trim()).toList();
  }

  /// 渲染成真正的 `Table`（不是等宽文本对齐 —— 手机上长值必然错位）。
  ///
  /// 列宽用 [FlexColumnWidth]：撑满可用宽度、**按比例**分配，
  /// 单元格内文本自动换行。手机窄屏下 5 列表格会显得挤，
  /// 但这比"原样吐竖线"和"横向滚动的死宽表格"都更可读。
  Widget _table(Hue h, List<List<String>> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final header = rows.first;
    final body = rows.skip(1).toList();
    final cols = header.length;
    // 表格是"高密度信息"，比正文小 3 号（跟着基准字号一起缩放）
    final cellSize = fontSize - 3;

    TableRow buildRow(List<String> cells, {required bool head}) => TableRow(
          decoration: head ? BoxDecoration(color: h.surfaceAlt) : null,
          children: [
            for (var c = 0; c < cols; c++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                child: _rich(
                  h,
                  c < cells.length ? cells[c] : '',
                  size: cellSize,
                  bold: head,
                  lineHeight: 1.35,
                ),
              ),
          ],
        );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
      child: Table(
        border: TableBorder.all(color: h.border, width: 0.6),
        defaultColumnWidth: const FlexColumnWidth(),
        children: [
          buildRow(header, head: true),
          for (final r in body) buildRow(r, head: false),
        ],
      ),
    );
  }

  // ============================================================
  // 代码块 / 引用
  // ============================================================

  /// 渲染支持横向滚动的围栏代码块容器。
  Widget _codeBlock(Hue h, String code) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: HSpace.xs),
      padding: const EdgeInsets.all(HSpace.sm),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.sm),
        border: Border.all(color: h.border),
      ),
      // 代码不换行（换行会破坏缩进语义）⇒ 允许横向滚动
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text(
          code,
          style: TextStyle(
            fontFamily: kMonoFontFamily,
            fontFamilyFallback: kMonoFallback,
            fontSize: fontSize - 2.5,
            height: 1.5,
            color: h.textDim,
          ),
        ),
      ),
    );
  }

  /// 引用（`> `）—— 左侧竖线 + 与正文同号字（只靠淡色与缩进降层级）。
  ///
  /// 字号**不再比正文小**：2026-10-23 之前是 14.5（正文 15），
  /// 基准提到 16 后若继续按老值走，引用会显得像"脚注"。
  Widget _quote(Hue h, String text) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: HSpace.xs),
      padding: const EdgeInsets.only(left: HSpace.sm),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: h.border, width: 3)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.6,
          color: h.textDim,
        ),
      ),
    );
  }

  // ============================================================
  // 逐行渲染（标题 / 列表 / 段落 / 空行）
  // ============================================================

  /// 渲染单行 Markdown（标题、无序列表、空行或普通段落）。
  Widget _line(Hue h, String line) {
    final t = line.trimLeft();

    // ---- 标题 # / ## / ### ----
    // ★ 字号相对基准：### 必须**比正文大**（旧值写死 15.5，基准 16 时更小）
    if (t.startsWith('### ')) {
      return _heading(h, t.substring(4), fontSize + 0.5);
    }
    if (t.startsWith('## ')) {
      return _heading(h, t.substring(3), fontSize + 1.5);
    }
    if (t.startsWith('# ')) {
      return _heading(h, t.substring(2), fontSize + 2.5);
    }

    // ---- 无序列表 ----
    if (t.startsWith('- ') || t.startsWith('* ')) {
      return Padding(
        padding: const EdgeInsets.only(left: HSpace.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '·  ',
              style: TextStyle(
                fontSize: fontSize,
                height: 1.6,
                color: _ink(h),
              ),
            ),
            Expanded(child: _rich(h, t.substring(2))),
          ],
        ),
      );
    }

    // ---- 空行：保留间距（列表/段落分隔）----
    if (t.isEmpty) {
      return const SizedBox(height: HSpace.sm);
    }

    // ---- 普通段落 ----
    return _rich(h, line);
  }

  /// 渲染指定字号的加粗标题文本。
  Widget _heading(Hue h, String text, double size) {
    return Padding(
      padding: const EdgeInsets.only(top: HSpace.xs),
      child: Text(
        text,
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w700,
          height: 1.5,
          color: _ink(h),
        ),
      ),
    );
  }

  /// 行内解析：`**粗体**`、`` `code` ``、`[名](目标)`、裸 URL。
  ///
  /// [size] 为 null 时用基准 [fontSize]（表格单元格会显式传更小的值）。
  ///
  /// ★ 2026-12-04（用户要求「输出流里点生成的文件名/外链直接打开」）：
  ///   有链接的行交给 [_LinkifiedLine]（自持 `TapGestureRecognizer`，
  ///   随 widget 一起 dispose）；**没有链接的行仍是普通 `Text`** ——
  ///   保住 `find.text` 这类既有测试查找器与渲染捷径。
  Widget _rich(
    Hue h,
    String line, {
    double? size,
    bool bold = false,
    double lineHeight = 1.6,
  }) {
    final fs = size ?? fontSize;
    final base = TextStyle(
      fontSize: fs,
      height: lineHeight,
      color: _ink(h),
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    );
    final hasMarkup = line.contains('**') ||
        line.contains('`') ||
        line.contains('](') ||
        line.contains('http://') ||
        line.contains('https://');
    if (!hasMarkup && containsInlineMath(line)) {
      return MathMixedParagraph(line: line, baseStyle: base);
    }
    // ★ 无标记 ⇒ 普通 Text（渲染捷径 + 保住 find.text 类测试查找器）
    if (!hasMarkup) {
      return Text(line, style: base);
    }
    return _LinkifiedLine(
      line: line,
      base: base,
      accent: h.accent,
    );
  }
}

/// 一行「带可点击行内链接」的文本。
///
/// 为什么是 StatefulWidget：`TextSpan.recognizer` 必须 dispose，否则每次
/// 流式重建都会漏一个 `TapGestureRecognizer`。每个行内链接自己持有，
/// 行内容变化时先释放旧的再解析。
class _LinkifiedLine extends StatefulWidget {
  const _LinkifiedLine({
    required this.line,
    required this.base,
    required this.accent,
  });

  final String line;
  final TextStyle base;
  final Color accent;

  /// 创建行内富文本链接状态对象。
  @override
  State<_LinkifiedLine> createState() => _LinkifiedLineState();
}

class _LinkifiedLineState extends State<_LinkifiedLine> {
  List<InlineToken> _tokens = const <InlineToken>[];
  List<TapGestureRecognizer?> _taps = const <TapGestureRecognizer?>[];

  /// 初始化状态并解析当前行的行内标记与链接手势。
  @override
  void initState() {
    super.initState();
    _parse();
  }

  /// 当行文本变更时重新解析行内标记与手势识别器。
  @override
  void didUpdateWidget(covariant _LinkifiedLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line != widget.line) _parse();
  }

  /// 释放所有行内链接的点击手势识别器。
  @override
  void dispose() {
    _disposeTaps();
    super.dispose();
  }

  /// 释放已创建的点击手势识别器并清空列表。
  void _disposeTaps() {
    for (final t in _taps) {
      t?.dispose();
    }
    _taps = const <TapGestureRecognizer?>[];
  }

  /// 先释放旧识别器，再将行文本解析为行内 token 及对应的点击回调。
  void _parse() {
    _disposeTaps();
    _tokens = parseMarkdownInline(widget.line);
    _taps = List<TapGestureRecognizer?>.generate(_tokens.length, (i) {
      final t = _tokens[i];
      if (!t.tappable) return null;
      return TapGestureRecognizer()
        ..onTap = () {
          if (!mounted) return;
          showLinkTarget(context, t.target!, label: t.text);
        };
    });
  }

  /// 根据行内 token 类型（粗体、行内代码、可点击链接）计算文本样式。
  TextStyle _styleFor(InlineToken t) {
    var s = widget.base;
    if (t.kind == InlineKind.bold) {
      s = s.copyWith(fontWeight: FontWeight.w700);
    }
    final isCode = t.kind == InlineKind.code || t.asCode;
    if (isCode) {
      s = s.copyWith(
        fontFamily: kMonoFontFamily,
        fontFamilyFallback: kMonoFallback,
        fontSize: (s.fontSize ?? 15) - 1.5,
        color: t.tappable ? widget.accent : s.color,
      );
    }
    if (t.tappable) {
      s = s.copyWith(
        color: widget.accent,
        decoration: TextDecoration.underline,
        decorationColor: widget.accent,
      );
    }
    return s;
  }

  /// 将解析后的行内 token 与点击手势组装为可渲染的富文本。
  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[
      for (var i = 0; i < _tokens.length; i++)
        TextSpan(
          text: _tokens[i].text,
          style: _styleFor(_tokens[i]),
          recognizer: i < _taps.length ? _taps[i] : null,
        ),
    ];
    return RichText(
      textScaler: MediaQuery.textScalerOf(context),
      text: TextSpan(children: spans, style: widget.base),
    );
  }
}
/// 认领横向拖动，避免手势被外层「边缘拉抽屉」抢走（2026-11-08 用户反馈）。
///
/// 只声明横向拖动识别器、不做任何事：竞技场里内层胜出，抽屉拿不到这次滑动；
/// 纵向滚动与点按都不受影响（`translucent` 不吞其它手势）。
class _ClaimHorizontalDrag extends StatelessWidget {
  const _ClaimHorizontalDrag({required this.child});

  final Widget child;

  /// 使用透明手势识别器占住横向拖动竞技场，防止误触外层侧滑抽屉。
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) {},
      onHorizontalDragUpdate: (_) {},
      onHorizontalDragEnd: (_) {},
      child: child,
    );
  }
}
/// **工具抽屉的标题行**（2026-11-09 用户要求）。
///
/// 右侧固定两枚元素（不随卡内滚动消失）：
/// · **退出码**：`0` 绿、非 `0` 红（读不出来就不显示）；
/// · **复制**：黑底白字胶囊。
///
/// 单条工具抽屉与分组抽屉共用，保证两处样式一字不差。
/// 单条命令/工具详情抽屉标题（单条直开与工具组二级抽屉共用）。
String toolDetailSheetTitle(HToolCall call) {
  final surface = commandSurfaceOf(call);
  return surface != null
      ? commandRowTitle(surface, call.status)
      : friendlyToolName(call.tool);
}

/// 复制命令全文 + 清洗后的输出结果到剪贴板并弹轻提示。
void copyToolCallCommand(BuildContext context, HToolCall call) {
  final command = call.args['command'] ?? '';
  final result = call.result == null || call.result!.isEmpty
      ? ''
      : cleanCommandOutput(call.result!);
  final text = result.isEmpty ? command : '$command\n$result';
  Clipboard.setData(ClipboardData(text: text));
  showIosToast(context, '已复制');
}

/// 命令/工具详情抽屉标题栏右侧操作组（与 `HSheet` 的 32×32 关闭按钮同一行对齐）：
/// `[退出码胶囊]` + `[复制胶囊（可选）]`。
class CommandSheetTrailing extends StatelessWidget {
  const CommandSheetTrailing({
    super.key,
    this.exitCode,
    this.showExitCode = true,
    this.onCopy,
  });

  final int? exitCode;
  final bool showExitCode;
  final VoidCallback? onCopy;

  /// 构建详情抽屉标题栏右侧的退出码胶囊与复制按钮组。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final ok = exitCode == 0;
    final codeColor = exitCode == null
        ? h.textFaint
        : (ok ? HColors.successOn(h.dark) : HColors.errorOn(h.dark));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showExitCode)
          Container(
            height: HSheet.closeButtonSize,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(HRadius.pill),
              border: Border.all(color: h.border, width: 0.75),
            ),
            child: Text(
              exitCode == null ? '退出码 未知' : '退出码 $exitCode',
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w500,
                color: codeColor,
              ),
            ),
          ),
        if (onCopy != null) ...[
          if (showExitCode) const SizedBox(width: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onCopy,
            child: Container(
              height: HSheet.closeButtonSize,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: h.text,
                borderRadius: BorderRadius.circular(HRadius.pill),
              ),
              child: Text(
                '复制',
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.bg,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 命令/工具详情抽屉的标题栏（保留向后兼容，内部复用 [CommandSheetTrailing]）。
class CommandSheetTitle extends StatelessWidget {
  const CommandSheetTitle({
    super.key,
    required this.title,
    this.exitCode,
    this.onCopy,
  });

  final String title;
  final int? exitCode;
  final VoidCallback? onCopy;

  /// 构建包含标题、退出码胶囊与复制按钮的抽屉标题栏。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final ok = exitCode == 0;
    final codeColor = exitCode == null
        ? h.textFaint
        : (ok ? HColors.successOn(h.dark) : HColors.errorOn(h.dark));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.text),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // 永远占这一格：拿不到具体值就显示「未知」（灰），不让它整块消失。
          ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(HRadius.pill),
                border: Border.all(color: codeColor.withValues(alpha: 0.45)),
              ),
              child: Text(
                exitCode == null ? '退出码 未知' : '退出码 $exitCode',
                style: TextStyle(
                  fontFamily: kMonoFontFamily,
                  fontFamilyFallback: kMonoFallback,
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w700,
                  color: codeColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (onCopy != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onCopy,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  // 黑底白字（用户明确要求）
                  color: h.text,
                  borderRadius: BorderRadius.circular(HRadius.pill),
                ),
                child: Text(
                  '复制',
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    color: h.bg,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 解析 Markdown 图片链接中的真实路径（剥离尖括号与可选标题）。
String resolveMarkdownImageSrc(String rawSrc, {String? baseDir}) {
  var s = rawSrc.trim();
  if (s.startsWith('<') && s.endsWith('>') && s.length >= 2) {
    s = s.substring(1, s.length - 1).trim();
  } else {
    // 去掉末尾可选 title，例如 `img/a.png "首页"`
    final qIdx = s.indexOf(' "');
    if (qIdx > 0) s = s.substring(0, qIdx).trim();
  }
  if (s.startsWith('http://') || s.startsWith('https://')) {
    return s;
  }
  if (s.startsWith('file://')) {
    return Uri.decodeFull(s.substring('file://'.length));
  }
  if (s.startsWith('/')) return s;
  if (s.startsWith('./')) s = s.substring(2);
  final root = (baseDir ?? '').trim();
  if (root.isEmpty) return s;
  final cleanRoot = root.endsWith('/') ? root.substring(0, root.length - 1) : root;
  return '$cleanRoot/$s';
}

/// 工作区输出图片的 3×2 正方形圆角网格：
/// · 每张图强制 1:1 正方形 + 圆角（BoxFit.cover），避免不同比例参差不齐；
/// · 一行最多 3 张，最多展示 6 张（2 行）；
/// · 超过 6 张时，在第 6 张上叠加半透明蒙版显示 `+x`，点击打开多图画廊浏览全部图片。
class MarkdownImageGrid extends StatelessWidget {
  const MarkdownImageGrid({
    super.key,
    required this.images,
    this.baseDir,
  });

  static const int _kColumns = 3;
  static const int _kMaxVisible = 6;

  final List<({String alt, String rawSrc})> images;
  final String? baseDir;

  /// 组装当前批次全部图片条目并打开全屏多图画廊。
  void _openGallery(BuildContext context, int index) {
    final gallery = <ImageGalleryItem>[
      for (final img in images)
        ImageGalleryItem(
          src: resolveMarkdownImageSrc(img.rawSrc, baseDir: baseDir),
          name: img.alt.isNotEmpty
              ? img.alt
              : resolveMarkdownImageSrc(img.rawSrc, baseDir: baseDir)
                  .split('/')
                  .where((e) => e.isNotEmpty)
                  .lastOrNull,
        ),
    ];
    showImageGalleryViewer(context, gallery, initialIndex: index);
  }

  /// 构建最多 2 行 3 列的正方形图片网格，超出 6 张时在末格叠加数量角标。
  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return const SizedBox.shrink();
    final visibleCount =
        images.length > _kMaxVisible ? _kMaxVisible : images.length;
    final extraCount =
        images.length > _kMaxVisible ? images.length - _kMaxVisible : 0;

    Widget buildTile(int idx) {
      final img = images[idx];
      final badge =
          (idx == _kMaxVisible - 1 && extraCount > 0) ? extraCount : 0;
      return Expanded(
        child: MarkdownInlineImage(
          key: ValueKey<String>('md-grid-img-$idx-${img.rawSrc}'),
          alt: img.alt,
          rawSrc: img.rawSrc,
          baseDir: baseDir,
          square: true,
          overflowCount: badge,
          onTap: () => _openGallery(context, idx),
        ),
      );
    }

    final rows = <Widget>[];
    for (var start = 0; start < visibleCount; start += _kColumns) {
      final rowChildren = <Widget>[];
      for (var col = 0; col < _kColumns; col++) {
        if (col > 0) rowChildren.add(const SizedBox(width: HSpace.sm));
        final idx = start + col;
        if (idx < visibleCount) {
          rowChildren.add(buildTile(idx));
        } else {
          rowChildren.add(const Expanded(child: SizedBox.shrink()));
        }
      }
      rows.add(Row(children: rowChildren));
      if (start + _kColumns < visibleCount) {
        rows.add(const SizedBox(height: HSpace.sm));
      }
    }

    return Padding(
      key: const Key('markdown-image-grid'),
      padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: rows,
      ),
    );
  }
}

/// 输出流内联图片块（支持本地工作区路径、设备通道回退读取、网络图与点击全屏查看）。
class MarkdownInlineImage extends StatefulWidget {
  const MarkdownInlineImage({
    super.key,
    required this.alt,
    required this.rawSrc,
    this.baseDir,
    this.square = true,
    this.overflowCount = 0,
    this.onTap,
  });

  final String alt;
  final String rawSrc;
  final String? baseDir;
  final bool square;
  final int overflowCount;
  final VoidCallback? onTap;

  /// 创建内联图片组件对应的状态对象。
  @override
  State<MarkdownInlineImage> createState() => _MarkdownInlineImageState();
}

class _MarkdownInlineImageState extends State<MarkdownInlineImage> {
  Future<Uint8List?>? _channelBytesFuture;

  /// 解析后的图片路径或 URL。
  String get _resolved =>
      resolveMarkdownImageSrc(widget.rawSrc, baseDir: widget.baseDir);

  /// 解析后的图片地址是否为网络 URL。
  bool get _isNetwork =>
      _resolved.startsWith('http://') || _resolved.startsWith('https://');

  /// 初始化状态并在本地文件直读不可用时触发设备通道回退加载。
  @override
  void initState() {
    super.initState();
    _initFallbackIfNeeded();
  }

  /// 图片地址或根目录变化时重置通道缓存并按需重新加载。
  @override
  void didUpdateWidget(covariant MarkdownInlineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawSrc != widget.rawSrc ||
        oldWidget.baseDir != widget.baseDir) {
      _channelBytesFuture = null;
      _initFallbackIfNeeded();
    }
  }

  /// 本地路径文件不存在时发起通过设备通道读取字节的异步请求。
  void _initFallbackIfNeeded() {
    if (_isNetwork) return;
    final path = _resolved;
    if (path.isEmpty) return;
    if (!File(path).existsSync()) {
      _channelBytesFuture = _loadViaChannel(path);
    }
  }

  /// 通过设备通道 `fs.readBytes` 读取图片字节数据，失败时返回 null。
  Future<Uint8List?> _loadViaChannel(String path) async {
    try {
      final raw = await const DeviceChannelClient()
          .call('fs.readBytes', <String, Object?>{'path': path});
      if (raw['ok'] != true) return null;
      final b = raw['bytes'];
      if (b is Uint8List) return b;
      if (b is List) return Uint8List.fromList(b.cast<int>());
    } catch (_) {}
    return null;
  }

  /// 为图片内容包上圆角边框、可选超限数量蒙版与点击手势。
  Widget _frame(Hue h, Widget child, {VoidCallback? onTap}) {
    final effectiveTap = widget.onTap ?? onTap;
    final content = Stack(
      fit: widget.square ? StackFit.expand : StackFit.loose,
      children: [
        child,
        if (widget.overflowCount > 0)
          Positioned.fill(
            child: Container(
              key: const Key('markdown-image-overflow-mask'),
              color: Colors.black.withValues(alpha: 0.54),
              alignment: Alignment.center,
              child: Text(
                '+${widget.overflowCount}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: kTitleSize,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
    final inner = ClipRRect(
      borderRadius: BorderRadius.circular(HRadius.md),
      child: Container(
        constraints:
            widget.square ? null : const BoxConstraints(maxHeight: 360),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.md),
          border: Border.all(color: h.border, width: 0.75),
        ),
        child: content,
      ),
    );
    final shaped = widget.square
        ? AspectRatio(aspectRatio: 1, child: inner)
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
            child: inner,
          );
    return effectiveTap == null
        ? shaped
        : GestureDetector(onTap: effectiveTap, child: shaped);
  }

  /// 图片加载失败或不可读时展示图标与文件名占位行。
  Widget _fallback(Hue h) {
    final label = widget.alt.isNotEmpty
        ? widget.alt
        : _resolved.split('/').where((e) => e.isNotEmpty).lastOrNull ??
            widget.rawSrc;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.image, size: 18, color: h.textDim),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          ),
        ],
      ),
    );
  }

  /// 按网络图、本地文件或设备通道字节回退顺序构建内联图片视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final resolved = _resolved;
    if (resolved.isEmpty) return const SizedBox.shrink();

    final fit = widget.square ? BoxFit.cover : BoxFit.contain;

    if (_isNetwork) {
      return _frame(
        h,
        Image.network(
          resolved,
          fit: fit,
          errorBuilder: (_, _, _) => _fallback(h),
        ),
      );
    }

    final file = File(resolved);
    if (file.existsSync()) {
      final displayName = widget.alt.isNotEmpty
          ? widget.alt
          : resolved.split('/').where((e) => e.isNotEmpty).lastOrNull;
      return _frame(
        h,
        Image.file(
          file,
          fit: fit,
          errorBuilder: (_, _, _) => _fallback(h),
        ),
        onTap: () => showImageViewer(context, resolved, name: displayName),
      );
    }

    return FutureBuilder<Uint8List?>(
      future: _channelBytesFuture,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes != null && bytes.isNotEmpty) {
          return _frame(
            h,
            Image.memory(
              bytes,
              fit: fit,
              errorBuilder: (_, _, _) => _fallback(h),
            ),
          );
        }
        return _frame(h, _fallback(h));
      },
    );
  }
}
